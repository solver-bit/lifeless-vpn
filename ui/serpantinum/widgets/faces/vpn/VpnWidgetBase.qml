import QtQuick
import Quickshell
import "../../../"
import "../../../reusables"

// База для desktop-виджетов VPN. Клик по фону открывает поповер,
// кнопки внутри вариантов могут переключать туннель.
Item {
    id: base
    anchors.fill: parent
    clip: true

    property bool previewMode: false
    property string widgetColor: ""
    property real minWidth: 200
    property real minHeight: 110
    property real maxWidth: 620
    property real maxHeight: 380
    property real minAspect: 0.75
    property real maxAspect: 3.2

    property int configRevision: 0
    Connections {
        target: (typeof Config !== "undefined") ? Config : null
        function onSettingsLoaded() { base.configRevision++; }
        function onRawSettingsChanged() { base.configRevision++; }
    }

    readonly property var barCfg: {
        let dummy = base.configRevision;
        return (typeof Config !== "undefined" && Config.rawSettings && Config.rawSettings.bar)
            ? Config.rawSettings.bar : ({})
    }
    readonly property bool showLabel: { let d = base.configRevision; return base.barCfg.vpnShowLabel !== false; }
    readonly property bool showSpeed: { let d = base.configRevision; return base.barCfg.vpnShowSpeed !== false; }
    readonly property bool showPing: { let d = base.configRevision; return base.barCfg.vpnShowPing !== false; }

    readonly property bool connected: VpnState.connected
    readonly property bool busy: VpnState.busy
    readonly property bool failed: VpnState.state === "error"
    readonly property color accent: widgetColor !== "" ? widgetColor
        : (failed ? ThemeBackend.red : (busy ? ThemeBackend.peach : (connected ? ThemeBackend.green : ThemeBackend.overlay0)))
    readonly property color ink: connected ? ThemeBackend.text : ThemeBackend.subtext0
    readonly property string stateLabel: {
        if (VpnState.state === "on") return "PROTECTED";
        if (VpnState.state === "connecting") return "CONNECTING";
        if (VpnState.state === "disconnecting") return "DISCONNECTING";
        if (VpnState.state === "error") return "ERROR";
        return "STANDBY";
    }

    function s(val) {
        if (typeof Scaler !== "undefined" && typeof Scaler.s === "function") return Math.round(Scaler.s(val));
        return val;
    }

    function openPopup() {
        if (previewMode) return;
        Quickshell.execDetached(["bash", "-c",
            Caching.serpantinumDir + "/scripts/qs_manager.sh toggle vpn"]);
    }

    function toggleVpn() {
        if (previewMode) return;
        VpnState.toggle();
    }

    MouseArea {
        anchors.fill: parent
        enabled: !base.previewMode
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: base.openPopup()
    }
}
