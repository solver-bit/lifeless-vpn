import QtQuick
import Quickshell
import "../../../"
import "../../../reusables"

// Общая база для всех bar-вариантов VPN. Варианты задают только
// targetLength и рисуют содержимое; клик всегда открывает поповер.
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
    readonly property color ink: connected ? ThemeBackend.text : ThemeBackend.subtext0
    readonly property color accent: failed ? ThemeBackend.red
        : (busy ? ThemeBackend.peach : (connected ? ThemeBackend.green : ThemeBackend.overlay0))
    readonly property string stateLabel: {
        if (VpnState.state === "on") return "PROTECTED";
        if (VpnState.state === "connecting") return "CONNECTING";
        if (VpnState.state === "disconnecting") return "DISCONNECTING";
        if (VpnState.state === "error") return "ERROR";
        return "STANDBY";
    }

    property real targetLength: s(36)
    implicitWidth: isVertical ? s(28) : targetLength
    implicitHeight: isVertical ? targetLength : s(28)

    function s(val) {
        if (barWindow && typeof barWindow.cs === "function") return barWindow.cs(val);
        if (barWindow && typeof barWindow.s === "function") return barWindow.s(val);
        if (activeTarget && typeof activeTarget.s === "function") return activeTarget.s(val);
        if (typeof Scaler !== "undefined" && typeof Scaler.s === "function") return Math.round(Scaler.s(val));
        return val;
    }

    function openPopup() {
        if (isPreview) return;
        Quickshell.execDetached(["bash", "-c",
            Caching.serpantinumDir + "/scripts/qs_manager.sh toggle vpn"]);
    }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: base.openPopup()
    }
}
