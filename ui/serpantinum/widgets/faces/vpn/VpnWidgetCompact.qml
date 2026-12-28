import QtQuick
import QtQuick.Layouts
import "../../../"
import "../../../reusables"
import "."

// Компактная карточка: щит, состояние, endpoint, ping.
VpnWidgetBase {
    id: root

    minWidth: s(200)
    minHeight: s(70)
    maxWidth: s(460)
    maxHeight: s(150)
    minAspect: 1.6
    maxAspect: 5.0

    readonly property real ui: Math.max(0.85, Math.min(1.15, Math.min(width / 300, height / 90)))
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
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: root.s(2)
            radius: width / 2
            color: Qt.alpha(root.accent, root.connected ? 0.7 : 0.2)
            Behavior on color { ColorAnimation { duration: 240 } }
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.margins: root.s(12)
        spacing: root.s(10)

        Rectangle {
            Layout.preferredWidth: root.s(38)
            Layout.preferredHeight: root.s(38)
            radius: Math.max(0, ThemeBackend.clampedBorderRadius - root.s(7))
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
                font.pixelSize: root.fs(20)
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: root.s(1)

            RowLayout {
                Layout.fillWidth: true
                spacing: root.s(6)

                Text {
                    text: root.stateLabel
                    color: ThemeBackend.text
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(11)
                    font.letterSpacing: 1.0
                    font.weight: Font.Bold
                }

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
                text: VpnState.ping > 0 ? VpnState.ping + " ms" : "—"
                color: ThemeBackend.subtext0
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.fs(7)
            }
        }

        ClickButton {
            enabled: !root.previewMode
            Layout.preferredWidth: root.s(28)
            Layout.preferredHeight: root.s(28)
            cornerRadius: Math.max(0, ThemeBackend.clampedBorderRadius - root.s(7))
            buttonIcon: root.connected ? "󰐥" : "󰐦"
            iconFontSize: root.fs(13)
            accentColor: ThemeBackend.surface1
            textColor: root.ink
            onClicked: root.toggleVpn()
        }
    }
}
