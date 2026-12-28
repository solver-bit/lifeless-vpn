import QtQuick
import "."

Rectangle {
    id: root

    property var profile: ({})
    property bool selected: false
    signal clicked()

    implicitHeight: 58
    radius: Theme.smallRadius
    color: selected
        ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.06)
        : (hover.hovered ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.04) : "transparent")
    border.width: 1
    border.color: selected ? Theme.lineStrong : "transparent"

    Behavior on color { ColorAnimation { duration: 150 } }
    Behavior on border.color { ColorAnimation { duration: 150 } }

    Row {
        anchors.fill: parent
        anchors.leftMargin: 12
        anchors.rightMargin: 12
        spacing: 11

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: 30
            height: 30
            radius: 8
            color: root.selected
                ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.11)
                : Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.05)
            border.width: 1
            border.color: Theme.line

            Text {
                anchors.centerIn: parent
                text: root.profile.transport === "quic" ? "󰓅" : "󰖟"
                color: root.selected ? Theme.text : Theme.overlay1
                font.family: Theme.iconFont
                font.pixelSize: 14
            }
        }

        Column {
            anchors.verticalCenter: parent.verticalCenter
            spacing: 3

            Text {
                text: root.profile.name || ""
                color: root.selected ? Theme.text : Theme.subtext1
                font.family: Theme.fontFamily
                font.pixelSize: 11
                font.letterSpacing: 1.1
                font.weight: Font.Medium
            }

            Text {
                text: root.profile.detail || ""
                color: Theme.overlay1
                font.family: Theme.fontFamily
                font.pixelSize: 9
            }
        }
    }

    Rectangle {
        anchors.right: parent.right
        anchors.rightMargin: 14
        anchors.verticalCenter: parent.verticalCenter
        width: 14
        height: 14
        radius: 7
        color: "transparent"
        border.width: 1
        border.color: root.selected ? Theme.text : Theme.overlay0

        Rectangle {
            anchors.centerIn: parent
            width: 6
            height: 6
            radius: 3
            color: Theme.text
            visible: root.selected
        }
    }

    HoverHandler {
        id: hover
        cursorShape: Qt.PointingHandCursor
    }

    TapHandler {
        onTapped: root.clicked()
    }
}
