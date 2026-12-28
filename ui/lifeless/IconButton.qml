import QtQuick
import "."

Rectangle {
    id: root

    property string icon: ""
    property bool active: false
    signal clicked()

    implicitWidth: 32
    implicitHeight: 32
    radius: 9
    color: active ? Theme.surface1 : (hover.hovered ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.07) : "transparent")
    border.width: active ? 1 : 0
    border.color: Theme.line

    Behavior on color { ColorAnimation { duration: 140 } }

    Text {
        anchors.centerIn: parent
        text: root.icon
        color: root.active ? Theme.text : Theme.subtext0
        font.family: Theme.iconFont
        font.pixelSize: 15
    }

    HoverHandler {
        id: hover
        cursorShape: Qt.PointingHandCursor
    }

    TapHandler {
        onTapped: root.clicked()
    }
}
