pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Item {
    id: root

    // "off" | "connecting" | "on" | "disconnecting" | "error"
    property string phase: "off"
    readonly property bool connected: phase === "on"
    readonly property bool busy: phase === "connecting" || phase === "disconnecting"
    readonly property string state: phase

    property string transport: "quic"
    property string node: "5.42.199.236:24443"
    property int ping: 0
    property real down: 0.0
    property real up: 0.0
    property int sessionSec: 0
    property int streams: 0
    property int errors: 0
    property int udpAssoc: 0
    property int udpDatagrams: 0
    property int selected: 0
    property bool killSwitch: true
    property bool autoConnect: false
    property bool tunEnabled: false
    property bool tunBusy: false
    property int tunFailures: 0
    property string tunError: ""
    property string lastError: ""

    property real lastDownBytes: 0
    property real lastUpBytes: 0
    property real lastSampleMs: 0
    property var history: [0.12, 0.18, 0.15, 0.22, 0.20, 0.28, 0.24, 0.30,
                           0.26, 0.34, 0.30, 0.38, 0.33, 0.31, 0.36, 0.34,
                           0.40, 0.36, 0.38, 0.42, 0.39, 0.41, 0.37, 0.43]

    property var profiles: [
        {
            name: "QUIC / FAST",
            detail: "BBR + X25519MLKEM768",
            endpoint: "5.42.199.236:24443",
            transport: "quic",
            unit: "lifeless-vpn.service"
        },
        {
            name: "TCP / FALLBACK",
            detail: "Reality-like fallback",
            endpoint: "5.42.199.236:24443",
            transport: "tcp",
            unit: "lifeless-vpn-tcp.service"
        }
    ]

    readonly property string activeUnit: profiles[Math.max(0, Math.min(selected, profiles.length - 1))].unit

    function selectProfile(index) {
        let i = Math.max(0, Math.min(Number(index), profiles.length - 1));
        setTransport(profiles[i].transport);
    }

    function setTransport(v) {
        let i = v === "tcp" ? 1 : 0;
        if (i === selected) return;
        let wasActive = connected || phase === "connecting";
        selected = i;
        transport = v;
        node = profiles[i].endpoint;
        if (wasActive) {
            stopService();
        }
    }

    function pollTun() {
        if (tunPoll.running) return;
        tunPoll.command = ["bash", "-c",
            "ip link show lifeless0 >/dev/null 2>&1 && echo on || echo off"];
        tunPoll.running = true;
    }

    function setTun(v) {
        if (tunBusy) return;
        if (v && !connected) {
            tunError = "сначала включи VPN";
            return;
        }
        tunBusy = true;
        tunError = "";
        tunCtl.command = ["sudo", "-n", "/usr/local/sbin/lifeless-tun-ctl", v ? "start" : "stop"];
        tunCtl.running = true;
    }

    function setAutoConnect(v) {
        autoConnect = v;
        autoProc.command = ["systemctl", "--user", v ? "enable" : "disable", activeUnit];
        autoProc.running = true;
    }

    function toggle() {
        if (busy) return;
        if (connected || phase === "connecting") stopService();
        else startService();
    }

    function startService() {
        if (busy || connected) return;
        phase = "connecting";
        lastError = "";
        lastDownBytes = 0;
        lastUpBytes = 0;
        lastSampleMs = 0;
        sessionSec = 0;
        startProc.command = ["systemctl", "--user", "start", activeUnit];
        startProc.running = true;
    }

    function stopService() {
        if (phase === "disconnecting") return;
        // Сначала снимаем TUN: без живого клиента он заворачивает весь трафик
        // в мёртвый SOCKS-порт и сеть полностью пропадает.
        if (tunEnabled && !tunBusy) setTun(false);
        phase = "disconnecting";
        stopProc.command = ["systemctl", "--user", "stop",
                            "lifeless-vpn.service", "lifeless-vpn-tcp.service"];
        stopProc.running = true;
    }

    function poll() {
        if (statusProc.running) return;
        statusProc.command = ["bash", "-c",
            "q=$(systemctl --user is-active lifeless-vpn.service 2>/dev/null); " +
            "t=$(systemctl --user is-active lifeless-vpn-tcp.service 2>/dev/null); " +
            "echo \"$q|$t\"; " +
            "curl -s --max-time 1 http://127.0.0.1:9999/ 2>/dev/null || true"];
        statusProc.running = true;
    }

    function applyStatus(text) {
        let lines = String(text || "").trim().split("\n");
        let states = lines.length > 0 ? lines[0].trim().split("|") : [];
        let quicActive = states.length > 0 && states[0] === "active";
        let tcpActive = states.length > 1 && states[1] === "active";
        if (quicActive && !tcpActive && root.selected !== 0) {
            root.selected = 0;
            root.transport = "quic";
            root.node = root.profiles[0].endpoint;
        } else if (tcpActive && !quicActive && root.selected !== 1) {
            root.selected = 1;
            root.transport = "tcp";
            root.node = root.profiles[1].endpoint;
        }
        let active = root.selected === 0 ? quicActive : tcpActive;
        let json = null;
        for (let i = 0; i < lines.length; i++) {
            let l = lines[i].trim();
            if (l.startsWith("{")) {
                try { json = JSON.parse(l); } catch (e) {}
            }
        }
        if (json) {
            streams = json.streams || 0;
            errors = json.errors || 0;
            udpAssoc = json.udp_assoc || 0;
            udpDatagrams = json.udp_datagrams || 0;
            ping = json.rtt_ms || 0;
            let now = Date.now();
            let downBytes = Number(json.down || 0);
            let upBytes = Number(json.up || 0);
            if (root.lastSampleMs > 0 && now > root.lastSampleMs) {
                let dt = (now - root.lastSampleMs) / 1000.0;
                let rate = Math.max(0, downBytes - root.lastDownBytes) / Math.max(0.2, dt);
                root.down = Math.round(rate * 8 / 1e5) / 10; // Mbps
                let rateUp = Math.max(0, upBytes - root.lastUpBytes) / Math.max(0.2, dt);
                root.up = Math.round(rateUp * 8 / 1e5) / 10;
                if (root.down > 0) {
                    let h = root.history.slice(1);
                    h.push(Math.min(1.0, Math.max(0.05, root.down / 150.0)));
                    root.history = h;
                }
            }
            root.lastDownBytes = downBytes;
            root.lastUpBytes = upBytes;
            root.lastSampleMs = now;
            if (active && (json.channels || 0) > 0) {
                if (root.phase !== "on") {
                    root.sessionSec = 0;
                }
                root.phase = "on";
            } else if (active) {
                root.phase = "connecting";
            } else if (root.phase !== "disconnecting") {
                root.phase = "off";
            }
        } else if (active) {
            root.phase = "connecting";
        } else if (root.phase !== "disconnecting") {
            root.phase = "off";
        }

        // Страховка: сервис упал/остановлен, а TUN остался — снимаем TUN,
        // иначе весь трафик уходит в несуществующий SOCKS-порт. Два
        // подряд неудачных опроса, чтобы случайный сбой systemctl не рвал TUN.
        if (active) {
            root.tunFailures = 0;
        } else if (root.tunEnabled && !root.tunBusy) {
            root.tunFailures += 1;
            if (root.tunFailures >= 2) {
                root.tunFailures = 0;
                root.setTun(false);
            }
        } else {
            root.tunFailures = 0;
        }
    }

    function formatSession() {
        let s = Math.max(0, sessionSec);
        let h = Math.floor(s / 3600);
        let m = Math.floor((s % 3600) / 60);
        let sec = s % 60;
        return (h < 10 ? "0" : "") + h + ":" +
               (m < 10 ? "0" : "") + m + ":" +
               (sec < 10 ? "0" : "") + sec;
    }

    Process {
        id: startProc
        running: false
        stderr: StdioCollector { id: startErr }
        onExited: (code, status) => {
            if (code !== 0) {
                root.lastError = startErr.text || "systemctl start failed";
                root.phase = "error";
            }
            root.poll();
        }
    }

    Process {
        id: stopProc
        running: false
        onExited: (code, status) => {
            root.phase = "off";
            root.poll();
        }
    }

    Process {
        id: tunCtl
        running: false
        onExited: (code, status) => {
            root.tunBusy = false;
            if (code !== 0) root.tunError = "TUN: нет root-helper (install-root.sh)";
            root.pollTun();
        }
    }

    Process {
        id: tunPoll
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.tunEnabled = this.text.trim() === "on"
        }
    }

    Process {
        id: autoProc
        running: false
    }

    Process {
        id: statusProc
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.applyStatus(this.text)
        }
    }

    Timer {
        interval: 1200
        repeat: true
        running: true
        onTriggered: root.poll()
    }

    Timer {
        interval: 2500
        repeat: true
        running: true
        onTriggered: root.pollTun()
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.connected
        onTriggered: root.sessionSec += 1
    }

    Component.onCompleted: { poll(); pollTun(); }
}
