import QtQuick
import Quickshell
import Quickshell.Io
import "../../../"
import "../../../reusables"

// Общая база desktop-виджетов OpenCode: опрос локального API, состояние,
// открытие активной сессии и клик по карточке. Варианты рисуют только вид.
Item {
    id: base
    anchors.fill: parent
    clip: true

    property bool previewMode: false
    property string widgetColor: ""

    property real minWidth: s(220)
    property real minHeight: s(150)
    property real maxWidth: s(480)
    property real maxHeight: s(340)
    property real minAspect: 1.05
    property real maxAspect: 2.7
    property bool isRound: false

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
        if (widgetColor !== "") return widgetColor;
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
    readonly property string titleText: {
        if (!available) return "OpenCode не запущен";
        if (statusKey === "empty") return "Пока нет сессий";
        return String(payload.title || "Без названия");
    }
    readonly property string metaText: {
        if (!available) return "Запусти сервис — виджет подключится сам";
        let parts = [];
        if (payload.project) parts.push(String(payload.project));
        if (payload.agent) parts.push(String(payload.agent));
        if (payload.model) parts.push(String(payload.model));
        return parts.length > 0 ? parts.join("  ·  ") : "локальный агент";
    }
    readonly property string ageText: {
        if (!available) return "нет соединения";
        return String(payload.age || "нет активности");
    }
    readonly property string openText: payload && payload.sessionId ? "ОТКРЫТЬ →" : "ФОКУС →"
    readonly property string helper: {
        let dir = (typeof Caching !== "undefined" && Caching.serpantinumDir)
            ? Caching.serpantinumDir
            : ((Quickshell.env("HOME") || "") + "/.local/share/serpantinum/src");
        return dir + "/scripts/opencode-widget-state.py";
    }

    readonly property real ui: Math.max(0.78, Math.min(1.16, Math.min(width / 300, height / 190)))

    function s(v) {
        if (typeof Scaler !== "undefined" && typeof Scaler.s === "function") return Math.round(Scaler.s(v));
        return v;
    }
    function fs(v) { return Math.max(6, Math.round(s(v * ui))); }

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
        if (base.previewMode) return;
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
        z: 100
        enabled: !base.previewMode
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: base.hovered = true
        onExited: base.hovered = false
        onClicked: base.openSession()
    }
}
