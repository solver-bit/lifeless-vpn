import QtQuick
import "."

Item {
    id: root

    property string label: ""
    property string hint: ""
    property bool checked: false
    signal toggled()

    implicitHeight: 36

    Column {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2

        Text {
            text: root.label
            color: Theme.subtext1
            font.family: Theme.fontFamily
            font.pixelSize: 10
            font.letterSpacing: 0.6
        }

        Text {
            text: root.hint
            visible: root.hint !== ""
            color: Theme.overlay0
            font.family: Theme.fontFamily
            font.pixelSize: 8
        }
    }

    Rectangle {
        id: track
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: 36
        height: 20
        radius: 10
        color: root.checked
            ? Theme.text
            : Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.07)
        border.width: 1
        border.color: root.checked ? Theme.text : Theme.line
        Behavior on color { ColorAnimation { duration: 180 } }

        Rectangle {
            id: knob
            width: 14
            height: 14
            radius: 7
            y: 3
            x: root.checked ? parent.width - width - 3 : 3
            color: root.checked ? Theme.base : Theme.overlay1
            Behavior on x { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            Behavior on color { ColorAnimation { duration: 180 } }
        }
    }

    HoverHandler {
        cursorShape: Qt.PointingHandCursor
    }

    TapHandler {
        onTapped: root.toggled()
    }
}
