import QtQuick
import "../../../"
import "."

// Классическая пилюля: щит + точка статуса.
VpnBarBase {
    id: face

    targetLength: s(isCompact ? 30 : 36)
    implicitWidth: targetLength
    implicitHeight: s(isCompact ? 22 : 26)

    readonly property real pillSize: s(isCompact ? 22 : 26)

    Rectangle {
        id: pill
        anchors.centerIn: parent
        width: face.pillSize
        height: width
        radius: Math.max(0, ThemeBackend.borderRadius - face.s(8))
        color: face.connected ? ThemeBackend.surface1 : ThemeBackend.surface0
        border.width: 1
        border.color: face.connected
            ? Qt.alpha(ThemeBackend.text, 0.18)
            : Qt.alpha(ThemeBackend.text, 0.10)
        Behavior on color { ColorAnimation { duration: 220 } }

        Text {
            anchors.centerIn: parent
            text: "󰒃"
            color: face.ink
            font.family: ThemeBackend.iconFont
            font.pixelSize: face.s(face.isCompact ? 13 : 15)
            Behavior on color { ColorAnimation { duration: 180 } }
        }
    }

    Rectangle {
        anchors.right: pill.right
        anchors.top: pill.top
        width: face.s(5)
        height: width
        radius: width / 2
        color: face.accent
        border.width: 1
        border.color: ThemeBackend.base
        Behavior on color { ColorAnimation { duration: 220 } }

        SequentialAnimation on opacity {
            running: face.busy
            loops: Animation.Infinite
            NumberAnimation { to: 0.25; duration: 420; easing.type: Easing.InOutSine }
            NumberAnimation { to: 1.0; duration: 420; easing.type: Easing.InOutSine }
        }
    }
}
