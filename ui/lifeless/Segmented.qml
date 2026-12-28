import QtQuick
import "."

Rectangle {
    id: root

    property string value: "quic"
    signal selected(string v)

    implicitHeight: 30
    radius: 9
    color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.04)
    border.width: 1
    border.color: Theme.line

    Row {
        anchors.fill: parent
        anchors.margins: 3
        spacing: 3

        Repeater {
            model: [
                { key: "quic", label: "QUIC" },
                { key: "tcp", label: "TCP" }
            ]

            delegate: Rectangle {
                required property var modelData
                width: (root.width - 9) / 2
                height: parent.height
                radius: 7
                color: root.value === modelData.key ? Theme.text : "transparent"
                Behavior on color { ColorAnimation { duration: 160 } }

                Text {
                    anchors.centerIn: parent
                    text: modelData.label
                    color: root.value === modelData.key ? Theme.base : Theme.overlay1
                    font.family: Theme.fontFamily
                    font.pixelSize: 9
                    font.letterSpacing: 1.4
                    font.weight: Font.Bold
                }

                HoverHandler {
                    cursorShape: Qt.PointingHandCursor
                }

                TapHandler {
                    onTapped: root.selected(modelData.key)
                }
            }
        }
    }
}
