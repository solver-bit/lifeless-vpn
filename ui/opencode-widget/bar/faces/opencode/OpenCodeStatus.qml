import QtQuick
import "../../../"
import "."

// Капсула: логотип, имя, статус и число агентов.
OpenCodeBarBase {
    id: face

    readonly property real pad: s(isCompact || isVertical ? 7 : 9)
    readonly property bool showLabel: !isCompact && !isVertical

    targetLength: Math.max(s(34), (showLabel ? row.implicitWidth : s(24)) + pad * 2)
    implicitWidth: targetLength
    implicitHeight: s(26)

    Rectangle {
        anchors.fill: parent
        radius: height / 2
        color: face.hovered
            ? Qt.alpha(ThemeBackend.surface1, 0.90)
            : Qt.alpha(ThemeBackend.surface0, 0.72)
        border.width: 1
        border.color: face.hovered
            ? Qt.alpha(face.accent, 0.55)
            : Qt.alpha(ThemeBackend.text, 0.10)
        Behavior on color { ColorAnimation { duration: 180 } }
        Behavior on border.color { ColorAnimation { duration: 180 } }
    }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: face.s(5)

        Image {
            anchors.verticalCenter: parent.verticalCenter
            width: face.s(14)
            height: width
            source: Qt.resolvedUrl("opencode.png")
            sourceSize.width: face.s(32)
            sourceSize.height: face.s(32)
            fillMode: Image.PreserveAspectFit
            smooth: true
            asynchronous: true
            opacity: face.available ? 1.0 : 0.62
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: face.showLabel
            text: "OPENCODE"
            color: ThemeBackend.text
            font.family: ThemeBackend.fontFamily
            font.pixelSize: face.s(6.4)
            font.letterSpacing: 0.8
            font.weight: Font.Bold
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

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: face.showLabel
            text: face.statusText
            color: face.accent
            font.family: ThemeBackend.fontFamily
            font.pixelSize: face.s(6.2)
            font.letterSpacing: 0.5
            font.weight: Font.Bold
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: face.showLabel
            text: face.agentText
            color: ThemeBackend.text
            font.family: ThemeBackend.fontFamily
            font.pixelSize: face.s(8)
            font.weight: Font.Bold
        }
    }
}
