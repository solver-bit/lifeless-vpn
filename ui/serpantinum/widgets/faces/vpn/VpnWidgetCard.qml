import QtQuick
import QtQuick.Layouts
import "../../../"
import "../../../reusables"
import "../../../vpn"
import "."

// Полная карточка: статус, endpoint, ping/down/up, sparkline, сессия.
VpnWidgetBase {
    id: root

    minWidth: s(260)
    minHeight: s(175)
    maxWidth: s(560)
    maxHeight: s(340)
    minAspect: 1.4
    maxAspect: 2.2

    readonly property real ui: Math.max(0.82, Math.min(1.18, Math.min(width / 320, height / 190)))
    function fs(v) { return Math.max(7, Math.round(s(v * ui))); }

    Rectangle {
        id: card
        anchors.fill: parent
        radius: ThemeBackend.clampedBorderRadius
        color: Qt.alpha(ThemeBackend.surface0, ThemeBackend.elementOpacity)
        border.width: 1
        border.color: Qt.alpha(ThemeBackend.text, root.connected ? 0.16 : 0.08)
        clip: true
        Behavior on border.color { ColorAnimation { duration: 240 } }

        WallpaperBlur {
            anchors.fill: parent
            radius: card.radius
            z: -1
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: root.s(10)
            width: parent.width - root.s(28)
            height: root.s(1)
            radius: height / 2
            color: Qt.alpha(root.accent, root.connected ? 0.65 : 0.18)
            Behavior on color { ColorAnimation { duration: 240 } }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.s(13)
        spacing: root.s(6)

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: root.s(24)
            spacing: root.s(8)

            Rectangle {
                Layout.preferredWidth: root.s(26)
                Layout.preferredHeight: root.s(26)
                radius: Math.max(0, ThemeBackend.clampedBorderRadius - root.s(8))
                color: root.connected
                    ? Qt.alpha(ThemeBackend.text, 0.09)
                    : Qt.alpha(ThemeBackend.text, 0.035)
                border.width: 1
                border.color: Qt.alpha(ThemeBackend.text, root.connected ? 0.16 : 0.07)

                Text {
                    anchors.centerIn: parent
                    text: "󰒃"
                    color: root.ink
                    font.family: ThemeBackend.iconFont
                    font.pixelSize: root.fs(14)
                }
            }

            Column {
                Layout.fillWidth: true
                spacing: root.s(1)

                Text {
                    text: "LIFELESS"
                    color: ThemeBackend.text
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(9)
                    font.letterSpacing: 2.0
                    font.weight: Font.Bold
                }

                Text {
                    text: "PRIVATE TUNNEL"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(6)
                    font.letterSpacing: 1.1
                }
            }

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: statusRow.implicitWidth + root.s(14)
                implicitHeight: root.s(19)
                radius: height / 2
                color: Qt.alpha(root.accent, root.connected ? 0.12 : 0.07)
                border.width: 1
                border.color: Qt.alpha(root.accent, root.connected ? 0.38 : 0.18)
                Behavior on border.color { ColorAnimation { duration: 240 } }

                Row {
                    id: statusRow
                    anchors.centerIn: parent
                    spacing: root.s(5)

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: root.s(5)
                        height: width
                        radius: width / 2
                        color: root.accent

                        SequentialAnimation on opacity {
                            running: root.busy
                            loops: Animation.Infinite
                            NumberAnimation { to: 0.2; duration: 420; easing.type: Easing.InOutSine }
                            NumberAnimation { to: 1.0; duration: 420; easing.type: Easing.InOutSine }
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.stateLabel
                        color: root.ink
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: root.fs(6)
                        font.letterSpacing: 0.9
                        font.weight: Font.Bold
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: root.s(38)
            spacing: root.s(10)

            ColumnLayout {
                Layout.fillWidth: true
                spacing: root.s(1)

                Text {
                    Layout.fillWidth: true
                    text: root.stateLabel
                    color: ThemeBackend.text
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(20)
                    font.letterSpacing: 0.8
                    font.weight: Font.Bold
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    text: VpnState.node
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(8)
                    elide: Text.ElideRight
                }

                Text {
                    visible: root.showPing && root.connected
                    text: VpnState.ping > 0 ? VpnState.ping + " ms latency" : "—"
                    color: ThemeBackend.subtext0
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(7)
                    font.letterSpacing: 0.3
                }
            }

            ClickButton {
                enabled: !root.previewMode
                Layout.preferredWidth: root.s(34)
                Layout.preferredHeight: root.s(34)
                cornerRadius: Math.max(0, ThemeBackend.clampedBorderRadius - root.s(8))
                buttonIcon: root.connected ? "󰐥" : "󰐦"
                iconFontSize: root.fs(15)
                accentColor: ThemeBackend.surface1
                textColor: root.ink
                onClicked: root.toggleVpn()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: root.s(26)
            spacing: root.s(12)

            Column {
                spacing: root.s(1)
                Text {
                    text: "DOWN"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(6)
                    font.letterSpacing: 1.1
                }
                Text {
                    text: root.connected && root.showSpeed ? VpnState.down.toFixed(1) + " Mbps" : "—"
                    color: ThemeBackend.text
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(11)
                    font.weight: Font.Medium
                }
            }

            Rectangle {
                width: 1
                height: root.s(22)
                color: ThemeBackend.line
            }

            Column {
                spacing: root.s(1)
                Text {
                    text: "UP"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(6)
                    font.letterSpacing: 1.1
                }
                Text {
                    text: root.connected && root.showSpeed ? VpnState.up.toFixed(1) + " Mbps" : "—"
                    color: ThemeBackend.text
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(11)
                    font.weight: Font.Medium
                }
            }

            Item { Layout.fillWidth: true }

            Text {
                text: VpnState.formatSession()
                color: ThemeBackend.overlay1
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.fs(7)
                font.letterSpacing: 0.7
            }
        }

        Sparkline {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: root.s(26)
            values: root.connected ? VpnState.history : []
            stroke: ThemeBackend.text
        }
    }
}
