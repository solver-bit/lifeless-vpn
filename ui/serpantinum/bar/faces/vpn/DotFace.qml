import QtQuick
import "../../../"
import "."

// Минимальный вариант: только щит и точка.
VpnBarBase {
    id: face

    targetLength: s(22)
    implicitWidth: targetLength
    implicitHeight: s(22)

    Rectangle {
        id: hover
        anchors.centerIn: parent
        width: face.s(22)
        height: width
        radius: width / 2
        color: Qt.alpha(ThemeBackend.text, hoverArea.containsMouse ? 0.08 : 0.0)
        Behavior on color { ColorAnimation { duration: 160 } }
    }

    Text {
        anchors.centerIn: parent
        text: "󰒃"
        color: face.ink
        font.family: ThemeBackend.iconFont
        font.pixelSize: face.s(14)
        Behavior on color { ColorAnimation { duration: 180 } }
    }

    Rectangle {
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: face.s(1)
        anchors.bottomMargin: face.s(1)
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

    HoverHandler {
        id: hoverArea
    }
}
