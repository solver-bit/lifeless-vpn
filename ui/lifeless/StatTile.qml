import QtQuick
import "."

Item {
    id: root

    property string label: ""
    property string value: ""
    property string unit: ""
    property color valueColor: Theme.text

    implicitWidth: 112
    implicitHeight: 50

    Column {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        spacing: 3

        Text {
            text: root.label
            color: Theme.overlay1
            font.family: Theme.fontFamily
            font.pixelSize: Theme.labelSize
            font.letterSpacing: 1.6
            font.weight: Font.Medium
        }

        Row {
            spacing: 4

            Text {
                id: valueText
                text: root.value
                color: root.valueColor
                font.family: Theme.fontFamily
                font.pixelSize: 20
                font.weight: Font.Medium
            }

            Text {
                text: root.unit
                color: Theme.overlay1
                font.family: Theme.fontFamily
                font.pixelSize: 9
                anchors.baseline: valueText.baseline
            }
        }
    }
}
