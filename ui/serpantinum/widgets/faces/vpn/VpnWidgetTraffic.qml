import QtQuick
import QtQuick.Layouts
import "../../../"
import "../../../reusables"
import "../../../vpn"
import "."

// Трафик: крупные down/up, sparkline и состояние.
VpnWidgetBase {
    id: root

    minWidth: s(240)
    minHeight: s(155)
    maxWidth: s(560)
    maxHeight: s(320)
    minAspect: 1.3
    maxAspect: 2.4

    readonly property real ui: Math.max(0.84, Math.min(1.18, Math.min(width / 320, height / 190)))
    function fs(v) { return Math.max(7, Math.round(s(v * ui))); }

    Rectangle {
        id: card
        anchors.fill: parent
        // Радиус и рамка совпадают с OpenCode-карточкой: колонка читается
        // как один набор панелей, а не как два разных виджета.
        radius: Math.max(s(10), ThemeBackend.clampedBorderRadius)
        color: Qt.alpha(ThemeBackend.surface0, ThemeBackend.elementOpacity)
        border.width: 1
        border.color: Qt.alpha(ThemeBackend.text, root.connected ? 0.16 : 0.10)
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
            color: Qt.alpha(root.accent, root.connected ? 0.65 : 0.28)
            Behavior on color { ColorAnimation { duration: 240 } }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.s(12)
        spacing: root.s(6)

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: root.s(22)
            spacing: root.s(8)

            Text {
                text: "TRAFFIC"
                color: ThemeBackend.overlay1
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.fs(7)
                font.letterSpacing: 1.5
                font.weight: Font.Bold
            }

            Item { Layout.fillWidth: true }

            Rectangle {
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
                text: root.stateLabel
                color: root.ink
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.fs(7)
                font.letterSpacing: 1.0
                font.weight: Font.Bold
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: root.s(54)
            spacing: root.s(16)

            Column {
                Layout.fillWidth: true
                spacing: root.s(1)

                Text {
                    text: "DOWN"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(6)
                    font.letterSpacing: 1.1
                }

                Text {
                    text: root.connected && root.showSpeed ? VpnState.down.toFixed(1) : "—"
                    color: root.connected ? ThemeBackend.text : ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(24)
                    font.weight: Font.Medium
                }

                Text {
                    text: "Mbps"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(7)
                }
            }

            Rectangle {
                width: 1
                height: root.s(46)
                color: ThemeBackend.line
            }

            Column {
                Layout.fillWidth: true
                spacing: root.s(1)

                Text {
                    text: "UP"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(6)
                    font.letterSpacing: 1.1
                }

                Text {
                    text: root.connected && root.showSpeed ? VpnState.up.toFixed(1) : "—"
                    color: root.connected ? ThemeBackend.text : ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(24)
                    font.weight: Font.Medium
                }

                Text {
                    text: "Mbps"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(7)
                }
            }

            Item { Layout.fillWidth: true }

            ClickButton {
                enabled: !root.previewMode
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: root.s(32)
                Layout.preferredHeight: root.s(32)
                cornerRadius: Math.max(0, ThemeBackend.clampedBorderRadius - root.s(8))
                buttonIcon: root.connected ? "󰐥" : "󰐦"
                iconFontSize: root.fs(14)
                accentColor: ThemeBackend.surface1
                textColor: root.ink
                onClicked: root.toggleVpn()
            }
        }

        Sparkline {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: root.s(26)
            values: root.connected ? VpnState.history : []
            stroke: ThemeBackend.text
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: root.s(16)
            spacing: root.s(8)

            Text {
                text: VpnState.node
                color: ThemeBackend.overlay1
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.fs(7)
                elide: Text.ElideRight
                Layout.fillWidth: true
            }

            Text {
                text: root.showPing && root.connected
                    ? (VpnState.ping > 0 ? VpnState.ping + " ms" : "—")
                    : ""
                color: ThemeBackend.overlay1
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.fs(7)
            }

            Text {
                text: VpnState.formatSession()
                color: ThemeBackend.overlay1
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.fs(7)
            }
        }
    }
}
