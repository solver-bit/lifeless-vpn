import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "."

ShellRoot {
    id: root

    IpcHandler {
        target: "lifeless"

        function toggle(): void {
            win.visible = !win.visible;
        }

        function open(): void {
            win.visible = true;
        }

        function close(): void {
            win.visible = false;
        }
    }

    PanelWindow {
        id: win

        visible: true
        focusable: true
        color: "transparent"
        implicitWidth: 430
        implicitHeight: 800

        anchors {
            top: true
            right: true
        }
        margins {
            top: 56
            right: 24
        }

        WlrLayershell.namespace: "lifeless-vpn"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
        exclusionMode: ExclusionMode.Ignore

        Shortcut {
            sequence: "Escape"
            onActivated: win.visible = false
        }

        Item {
            anchors.fill: parent
            anchors.margins: 10

            // Soft halo behind the panel; keeps the glass readable on busy wallpapers.
            Rectangle {
                anchors.fill: card
                anchors.margins: -18
                radius: Theme.radius + 18
                color: "#0bffffff"
                opacity: 0.9
            }

            GlassCard {
                id: card
                anchors.fill: parent

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 22
                    spacing: 10

                    // ---------------------------------------------------------
                    // Header
                    // ---------------------------------------------------------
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
                            onClicked: {}
                        }

                        IconButton {
                            icon: "󰅖"
                            onClicked: win.visible = false
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: Theme.line
                    }

                    // ---------------------------------------------------------
                    // Hero
                    // ---------------------------------------------------------
                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 188

                        PowerOrb {
                            anchors.centerIn: parent
                            on: VpnState.connected
                            busy: VpnState.busy
                            onClicked: VpnState.toggle()
                        }
                    }

                    Column {
                        Layout.fillWidth: true
                        Layout.topMargin: -2
                        spacing: 4

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: VpnState.busy ? "CONNECTING" : (VpnState.connected ? "PROTECTED" : "STANDBY")
                            color: Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: 15
                            font.letterSpacing: 4
                            font.weight: Font.Medium
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: VpnState.busy
                                ? "NEGOTIATING KEYS"
                                : (VpnState.connected
                                    ? (VpnState.transport === "quic" ? "QUIC  ·  BBR  ·  PQ" : "TCP  ·  KEY CONFIRM")
                                    : "TRAFFIC IS NOT TUNNELLED")
                            color: VpnState.connected ? Theme.overlay1 : Theme.overlay0
                            font.family: Theme.fontFamily
                            font.pixelSize: 8
                            font.letterSpacing: 1.3
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: VpnState.node
                            color: Theme.overlay0
                            font.family: Theme.fontFamily
                            font.pixelSize: 8
                            font.letterSpacing: 0.7
                        }
                    }

                    // ---------------------------------------------------------
                    // Transport
                    // ---------------------------------------------------------
                    Segmented {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 30
                        value: VpnState.transport
                        onSelected: function(v) {
                            VpnState.transport = v;
                            VpnState.selected = v === "quic" ? 0 : 1;
                        }
                    }

                    // ---------------------------------------------------------
                    // Stats
                    // ---------------------------------------------------------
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

                    // ---------------------------------------------------------
                    // Throughput
                    // ---------------------------------------------------------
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
                                color: VpnState.connected ? Theme.text : Theme.overlay0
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

                    // ---------------------------------------------------------
                    // Profiles
                    // ---------------------------------------------------------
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
                            onClicked: VpnState.selectProfile(index)
                        }
                    }

                    // ---------------------------------------------------------
                    // Toggles
                    // ---------------------------------------------------------
                    ToggleRow {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 34
                        label: "KILL SWITCH"
                        hint: "block traffic if the tunnel drops"
                        checked: VpnState.killSwitch
                        onToggled: VpnState.killSwitch = !VpnState.killSwitch
                    }

                    ToggleRow {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 34
                        label: "AUTO-CONNECT"
                        hint: "connect on login"
                        checked: VpnState.autoConnect
                        onToggled: VpnState.setAutoConnect(!VpnState.autoConnect)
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
                        onToggled: VpnState.setTun(!VpnState.tunEnabled)
                    }

                    Item { Layout.fillHeight: true }

                    // ---------------------------------------------------------
                    // Footer
                    // ---------------------------------------------------------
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
    }
}
