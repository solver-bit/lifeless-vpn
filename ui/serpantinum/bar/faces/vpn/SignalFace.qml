import QtQuick
import "../../../"
import "."

// Радиосигнал: щит с расходящимся кольцом при активном туннеле.
VpnBarBase {
    id: face

    targetLength: s(30)
    implicitWidth: targetLength
    implicitHeight: s(26)

    Rectangle {
        id: ring
        anchors.centerIn: parent
        width: face.s(18)
        height: width
        radius: width / 2
        color: "transparent"
        border.width: 1
        border.color: Qt.rgba(face.accent.r, face.accent.g, face.accent.b, 0.55)
        visible: face.connected
        opacity: 0
        scale: 1

        SequentialAnimation on scale {
            running: face.connected
            loops: Animation.Infinite
            NumberAnimation { from: 1.0; to: 1.85; duration: 1500; easing.type: Easing.OutCubic }
        }
        SequentialAnimation on opacity {
            running: face.connected
            loops: Animation.Infinite
            NumberAnimation { from: 0.5; to: 0.0; duration: 1500; easing.type: Easing.OutCubic }
        }
    }

    Text {
        anchors.centerIn: parent
        text: "󰒃"
        color: face.ink
        font.family: ThemeBackend.iconFont
        font.pixelSize: face.s(15)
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

        SequentialAnimation on opacity {
            running: face.busy
            loops: Animation.Infinite
            NumberAnimation { to: 0.25; duration: 420; easing.type: Easing.InOutSine }
            NumberAnimation { to: 1.0; duration: 420; easing.type: Easing.InOutSine }
        }
    }
}
