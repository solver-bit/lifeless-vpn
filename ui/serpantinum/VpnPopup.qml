import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import ".."
import "."

Item {
    id: popup

    visible: false
    focus: true

    property var exitCallback: null
    property Item content: cardItem

    function s(v) {
        if (typeof Scaler !== "undefined" && typeof Scaler.s === "function")
            return Math.round(Scaler.s(v));
        return v;
    }

    function clickSound() {
        if (typeof Sounds !== "undefined" && typeof Sounds.playSfx === "function")
            Sounds.playSfx("system/quick_click.wav");
    }

    function toggleVpn() {
        VpnState.toggle();
    }

    function openSettings() {
        clickSound();
        Quickshell.execDetached(["bash", "-c", Caching.serpantinumDir + "/scripts/qs_manager.sh toggle settings"]);
    }

    function closePopup() {
        clickSound();
        Quickshell.execDetached(["bash", "-c", Caching.serpantinumDir + "/scripts/qs_manager.sh close"]);
    }

    function startExit(onFinished) {
        popup.exitCallback = onFinished;
        exitAnim.restart();
    }

    ParallelAnimation {
        id: exitAnim
        NumberAnimation {
            target: popup.content
            property: "opacity"
            to: 0.0
            duration: 160
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: popup.content
            property: "scale"
            to: 0.96
            duration: 160
            easing.type: Easing.OutCubic
        }
        ScriptAction {
            script: {
                let cb = popup.exitCallback;
                popup.exitCallback = null;
                popup.content.opacity = 1.0;
                popup.content.scale = 1.0;
                if (cb) cb();
            }
        }
    }

    Component.onCompleted: forceActiveFocus()

    onVisibleChanged: {
        if (visible) {
            content.opacity = 1.0;
            content.scale = 1.0;
            forceActiveFocus();
        }
    }

    Item {
        id: cardItem
        anchors.fill: parent
        anchors.margins: 10
        opacity: 1.0
        scale: 1.0

        Rectangle {
            anchors.fill: card
            anchors.margins: -18
            radius: Theme.radius + 18
            color: Theme.alpha(Theme.text, 0.045)
            opacity: 0.9
        }

        GlassCard {
            id: card
            anchors.fill: parent

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 22
                spacing: 10

                // Header
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 34

                    Column {
                        spacing: 2

                        Text {
                            text: "LIFELESS"
                            color: Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: 14
                            font.letterSpacing: 3.4
                            font.weight: Font.Bold
                        }

                        Text {
                            text: "PRIVATE TUNNEL  /  v0.2"
                            color: Theme.overlay1
                            font.family: Theme.fontFamily
                            font.pixelSize: 8
                            font.letterSpacing: 1.4
                        }
                    }

                    Item { Layout.fillWidth: true }

                    IconButton {
                        icon: "󰒓"
                        onClicked: popup.openSettings()
                    }

                    IconButton {
                        icon: "󰅖"
                        onClicked: popup.closePopup()
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Theme.line
                }

                // Big power button with rising fill
                PowerButton {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: 174
                    Layout.preferredHeight: 174
                    state: VpnState.state
                    endpoint: VpnState.node
                    onActivated: popup.toggleVpn()
                }

                // Transport
                Segmented {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 30
                    value: VpnState.transport
                    onSelected: function(v) {
                        popup.clickSound();
                        VpnState.setTransport(v);
                    }
                }

                // Stats
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 50
                    spacing: 0

                    StatTile {
                        Layout.fillWidth: true
                        label: "PING"
                        value: String(VpnState.connected ? VpnState.ping : 0)
                        unit: "ms"
                    }

                    Rectangle {
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 28
                        color: Theme.line
                    }

                    StatTile {
                        Layout.fillWidth: true
                        Layout.leftMargin: 16
                        label: "DOWN"
                        value: VpnState.connected ? VpnState.down.toFixed(1) : "0.0"
                        unit: "Mbps"
                    }

                    Rectangle {
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 28
                        color: Theme.line
                    }

                    StatTile {
                        Layout.fillWidth: true
                        Layout.leftMargin: 16
                        label: "UP"
                        value: VpnState.connected ? VpnState.up.toFixed(1) : "0.0"
                        unit: "Mbps"
                    }
                }

                // Throughput
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 62

                    RowLayout {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        height: 12

                        Text {
                            text: "THROUGHPUT"
                            color: Theme.overlay1
                            font.family: Theme.fontFamily
                            font.pixelSize: 8
                            font.letterSpacing: 1.5
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            width: 5
                            height: 5
                            radius: 3
                            color: VpnState.connected ? Theme.success : Theme.overlay0
                        }

                        Text {
                            text: "LIVE"
                            color: VpnState.connected ? Theme.subtext1 : Theme.overlay0
                            font.family: Theme.fontFamily
                            font.pixelSize: 8
                            font.letterSpacing: 1.2
                        }
                    }

                    Sparkline {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 46
                        values: VpnState.connected ? VpnState.history : []
                    }
                }

                // Profiles
                Text {
                    Layout.topMargin: 2
                    text: "PROFILES"
                    color: Theme.overlay1
                    font.family: Theme.fontFamily
                    font.pixelSize: 8
                    font.letterSpacing: 1.8
                }

                Repeater {
                    model: VpnState.profiles

                    delegate: ProfileRow {
                        required property var modelData
                        required property int index

                        Layout.fillWidth: true
                        Layout.preferredHeight: 56
                        profile: modelData
                        selected: VpnState.selected === index
                        onClicked: {
                            popup.clickSound();
                            VpnState.selectProfile(index);
                        }
                    }
                }

                // Toggles
                ToggleRow {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 34
                    label: "KILL SWITCH"
                    hint: "block traffic if the tunnel drops"
                    checked: VpnState.killSwitch
                    onToggled: {
                        popup.clickSound();
                        VpnState.killSwitch = !VpnState.killSwitch;
                    }
                }

                ToggleRow {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 34
                    label: "AUTO-CONNECT"
                    hint: "connect on login"
                    checked: VpnState.autoConnect
                    onToggled: {
                        popup.clickSound();
                        VpnState.setAutoConnect(!VpnState.autoConnect);
                    }
                }

                ToggleRow {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 34
                    label: "SYSTEM TUN"
                    hint: VpnState.tunError !== ""
                        ? VpnState.tunError
                        : (VpnState.tunBusy
                            ? "waiting for root..."
                            : (VpnState.transport === "quic"
                                ? "all apps via TUN (QUIC: TCP+UDP)"
                                    + (VpnState.tunEnabled ? " · " + VpnState.udpDatagrams + " UDP" : "")
                                : "TCP only; UDP needs QUIC"))
                    checked: VpnState.tunEnabled
                    onToggled: {
                        popup.clickSound();
                        VpnState.setTun(!VpnState.tunEnabled);
                    }
                }

                Item { Layout.fillHeight: true }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: Theme.line
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 22

                    Text {
                        text: "SESSION  " + VpnState.formatSession()
                        color: Theme.overlay1
                        font.family: Theme.fontFamily
                        font.pixelSize: 8
                        font.letterSpacing: 1.3
                    }

                    Item { Layout.fillWidth: true }

                    Text {
                        text: "COPY PROFILE"
                        color: Theme.subtext1
                        font.family: Theme.fontFamily
                        font.pixelSize: 8
                        font.letterSpacing: 1.2
                    }

                    Text {
                        text: "  ·  "
                        color: Theme.overlay0
                        font.family: Theme.fontFamily
                        font.pixelSize: 8
                    }

                    Text {
                        text: "SETTINGS"
                        color: Theme.subtext1
                        font.family: Theme.fontFamily
                        font.pixelSize: 8
                        font.letterSpacing: 1.2
                    }
                }
            }
        }
    }

    Shortcut {
        sequence: "Escape"
        onActivated: popup.closePopup()
    }
}
