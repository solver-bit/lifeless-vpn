import QtQuick
import "../../../"
import "."

// Капсула со статусом: щит + PROTECTED/STANDBY + ping.
VpnBarBase {
    id: face

    readonly property real pad: s(isCompact ? 8 : 9)
    targetLength: Math.max(s(34), row.implicitWidth + pad * 2)
    implicitWidth: targetLength
    implicitHeight: s(26)

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: Qt.alpha(ThemeBackend.surface0, face.connected ? 0.72 : 0.46)
        border.width: 1
        border.color: Qt.alpha(ThemeBackend.text, face.connected ? 0.14 : 0.07)
        Behavior on color { ColorAnimation { duration: 220 } }
        Behavior on border.color { ColorAnimation { duration: 220 } }
    }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: face.s(6)

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: "󰒃"
            color: face.ink
            font.family: ThemeBackend.iconFont
            font.pixelSize: face.s(13)
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: face.showLabel
            text: face.stateLabel
            color: face.ink
            font.family: ThemeBackend.fontFamily
            font.pixelSize: face.s(8)
            font.letterSpacing: 1.2
            font.weight: Font.Bold
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: face.showPing && face.connected && VpnState.ping > 0
            text: VpnState.ping > 0 ? VpnState.ping + "ms" : ""
            color: ThemeBackend.overlay1
            font.family: ThemeBackend.fontFamily
            font.pixelSize: face.s(7)
            font.letterSpacing: 0.4
        }

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: face.s(5)
            height: width
            radius: width / 2
            color: face.accent

            SequentialAnimation on opacity {
                running: face.busy
                loops: Animation.Infinite
                NumberAnimation { to: 0.25; duration: 420; easing.type: Easing.InOutSine }
                NumberAnimation { to: 1.0; duration: 420; easing.type: Easing.InOutSine }
            }
        }
    }
}
