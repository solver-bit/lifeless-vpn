import QtQuick
import "../../../"
import "."

// Мини-пилюля: логотип OpenCode, точка статуса и число агентов.
OpenCodeBarBase {
    id: face

    readonly property real pillSize: s(isCompact || isVertical ? 24 : 28)
    readonly property bool showCount: !isCompact && !isVertical

    targetLength: Math.max(s(34), row.implicitWidth + s(6))
    implicitWidth: targetLength
    implicitHeight: s(isCompact ? 22 : 26)

    Row {
        id: row
        anchors.centerIn: parent
        spacing: face.s(4)

        Rectangle {
            id: pill
            anchors.verticalCenter: parent.verticalCenter
            width: face.pillSize
            height: width
            radius: Math.max(0, ThemeBackend.borderRadius - face.s(8))
            color: face.hovered
                ? Qt.alpha(ThemeBackend.surface1, 0.92)
                : Qt.alpha(ThemeBackend.surface0, 0.78)
            border.width: 1
            border.color: face.hovered
                ? Qt.alpha(face.accent, 0.55)
                : Qt.alpha(ThemeBackend.text, 0.12)
            Behavior on color { ColorAnimation { duration: 180 } }
            Behavior on border.color { ColorAnimation { duration: 180 } }

            Image {
                anchors.fill: parent
                anchors.margins: face.s(face.isCompact ? 5 : 6)
                source: Qt.resolvedUrl("opencode.png")
                sourceSize.width: face.s(48)
                sourceSize.height: face.s(48)
                fillMode: Image.PreserveAspectFit
                smooth: true
                asynchronous: true
                opacity: face.available ? 1.0 : 0.62
            }

            Rectangle {
                anchors.top: parent.top
                anchors.right: parent.right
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

        Text {
            anchors.verticalCenter: parent.verticalCenter
            visible: face.showCount
            text: face.agentText
            color: face.busy ? face.accent : ThemeBackend.text
            font.family: ThemeBackend.fontFamily
            font.pixelSize: face.s(9)
            font.weight: Font.Bold
            Behavior on color { ColorAnimation { duration: 180 } }
        }
    }
}
