import QtQuick
import Quickshell
import Quickshell.Io
import "../../../"
import "../../../reusables"

// Общая база мини-виджета OpenCode в баре: опрос API, статус, клик.
Item {
    id: base

    property var module: null
    property var widget: null
    readonly property var activeTarget: widget || module

    property string orientation: (activeTarget && activeTarget.orientation !== undefined)
        ? activeTarget.orientation : "horizontal"
    readonly property bool isVertical: orientation === "vertical"
    readonly property bool isCompact: activeTarget ? activeTarget.isCompact : false
    readonly property var barWindow: activeTarget ? activeTarget.barWindow : null
    readonly property bool isPreview: activeTarget ? Boolean(activeTarget.isPreview) : false

    property int configRevision: 0
    property real targetLength: s(36)
    Connections {
        target: (typeof Config !== "undefined") ? Config : null
        function onSettingsLoaded() { base.configRevision++; }
        function onRawSettingsChanged() { base.configRevision++; }
    }

    property bool hovered: false
    property bool pollerWanted: true
    property var payload: ({})

    readonly property bool available: payload && payload.available === true
    readonly property int running: available ? Number(payload.running || 0) : 0
    readonly property bool busy: running > 0
    readonly property string statusKey: {
        if (!available) return "offline";
        if (busy) return "busy";
        if (Number(payload.sessions || 0) === 0) return "empty";
        return "idle";
    }
    readonly property color accent: {
        if (statusKey === "offline") return ThemeBackend.red;
        if (statusKey === "busy") return ThemeBackend.green;
        if (statusKey === "empty") return ThemeBackend.overlay1;
        return ThemeBackend.mauve;
    }
    readonly property string statusText: {
        if (statusKey === "offline") return "ОФФЛАЙН";
        if (statusKey === "busy") return "РАБОТАЕТ";
        if (statusKey === "empty") return "ПУСТО";
        return "ПРОСТОЙ";
    }
    readonly property string shortStatus: {
        if (statusKey === "offline") return "OFF";
        if (statusKey === "busy") return "WORK";
        if (statusKey === "empty") return "EMPTY";
        return "IDLE";
    }
    readonly property int agents: available ? Number(payload.agents || 0) : 0
    readonly property string agentText: available ? String(agents) : "—"
    readonly property string helper: {
        let dir = (typeof Caching !== "undefined" && Caching.serpantinumDir)
            ? Caching.serpantinumDir
            : ((Quickshell.env("HOME") || "") + "/.local/share/serpantinum/src");
        return dir + "/scripts/opencode-widget-state.py";
    }

    function s(val) {
        if (barWindow && typeof barWindow.cs === "function") return barWindow.cs(val);
        if (barWindow && typeof barWindow.s === "function") return barWindow.s(val);
        if (activeTarget && typeof activeTarget.s === "function") return activeTarget.s(val);
        if (typeof Scaler !== "undefined" && typeof Scaler.s === "function") return Math.round(Scaler.s(val));
        return val;
    }

    function applyPayload(line) {
        let data;
        try {
            data = JSON.parse(String(line || ""));
        } catch (e) {
            return;
        }
        if (!data || typeof data !== "object" || data.available === undefined) return;
        base.payload = data;
    }

    function focusOpenCode() {
        Quickshell.execDetached([
            "hyprctl", "repl",
            "local w=hl.get_window(\"class:ai.opencode.desktop\"); if w then hl.dispatch(hl.dsp.focus({window=w})) end; return \"ok\""
        ]);
    }

    function openSession() {
        if (base.isPreview) return;
        base.focusOpenCode();
        if (base.payload && base.payload.sessionId) {
            let key = base.payload.serverKey ? String(base.payload.serverKey) : "c2lkZWNhcg";
            Quickshell.execDetached([
                "xdg-open",
                "opencode://server/" + key + "/session/" + String(base.payload.sessionId)
            ]);
        }
    }

    Process {
        id: poller
        running: base.pollerWanted
        command: ["python3", base.helper]
        stdout: SplitParser {
            onRead: data => base.applyPayload(data)
        }
        onExited: {
            base.pollerWanted = false;
            pollerRetry.restart();
        }
    }

    Timer {
        id: pollerRetry
        interval: 3000
        repeat: false
        onTriggered: base.pollerWanted = true
    }

    MouseArea {
        anchors.fill: parent
        z: 50
        enabled: !base.isPreview
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: base.hovered = true
        onExited: base.hovered = false
        onClicked: base.openSession()
    }
}
