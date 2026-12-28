import QtQuick
import QtQuick.Layouts
import "../../../"
import "../../../reusables"
import "."

// Вариант Compact: узкая строка со статусом, сессией и парой метрик.
OpenCodeWidgetBase {
    id: root

    minWidth: s(220)
    minHeight: s(74)
    maxWidth: s(560)
    maxHeight: s(140)
    minAspect: 1.8
    maxAspect: 6.0

    readonly property real vui: Math.max(0.82, Math.min(1.16, Math.min(width / 320, height / 92)))
    function vfs(v) { return Math.max(6, Math.round(s(v * vui))) }

    Rectangle {
        id: card
        anchors.fill: parent
        radius: Math.max(s(9), ThemeBackend.clampedBorderRadius)
        color: Qt.alpha(ThemeBackend.surface0, ThemeBackend.elementOpacity)
        border.width: 1
        border.color: root.hovered ? Qt.alpha(root.accent, 0.50) : Qt.alpha(ThemeBackend.text, 0.10)
        clip: true
        Behavior on border.color { ColorAnimation { duration: 180 } }

        WallpaperBlur {
            anchors.fill: parent
            radius: card.radius
            z: -1
        }

        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: root.s(2)
            color: Qt.alpha(root.accent, root.busy ? 0.85 : 0.35)
            Behavior on color { ColorAnimation { duration: 220 } }
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: root.s(13)
        anchors.rightMargin: root.s(13)
        anchors.topMargin: root.s(10)
        anchors.bottomMargin: root.s(10)
        spacing: root.s(10)

        Rectangle {
            Layout.preferredWidth: root.s(32)
            Layout.preferredHeight: root.s(32)
            Layout.alignment: Qt.AlignVCenter
            radius: Math.max(0, card.radius - root.s(6))
            color: Qt.alpha(root.accent, 0.10)
            border.width: 1
            border.color: Qt.alpha(root.accent, 0.30)

            Image {
                anchors.fill: parent
                anchors.margins: root.s(4)
                source: Qt.resolvedUrl("opencode.png")
                sourceSize.width: root.s(64)
                sourceSize.height: root.s(64)
                fillMode: Image.PreserveAspectFit
                smooth: true
                asynchronous: true
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: root.s(1)

            RowLayout {
                Layout.fillWidth: true
                spacing: root.s(5)

                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    width: root.s(5)
                    height: width
                    radius: width / 2
                    color: root.accent

                    SequentialAnimation on opacity {
                        running: root.busy
                        loops: Animation.Infinite
                        NumberAnimation { to: 0.25; duration: 460; easing.type: Easing.InOutSine }
                        NumberAnimation { to: 1.0; duration: 460; easing.type: Easing.InOutSine }
                    }
                }

                Text {
                    text: "OPENCODE"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(6.2)
                    font.letterSpacing: 1.2
                    font.weight: Font.Bold
                }

                Text {
                    text: "· " + root.statusText
                    color: root.accent
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(6.2)
                    font.letterSpacing: 0.6
                    font.weight: Font.Bold
                }

                Item { Layout.fillWidth: true }
            }

            Text {
                Layout.fillWidth: true
                text: root.titleText
                textFormat: Text.PlainText
                color: root.available ? ThemeBackend.text : ThemeBackend.subtext0
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.vfs(12)
                font.weight: Font.Bold
                elide: Text.ElideRight
                maximumLineCount: 1
            }

            Text {
                Layout.fillWidth: true
                text: root.metaText
                textFormat: Text.PlainText
                color: ThemeBackend.overlay1
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.vfs(6.4)
                elide: Text.ElideRight
                maximumLineCount: 1
            }
        }

        Rectangle {
            Layout.preferredWidth: 1
            Layout.preferredHeight: root.s(38)
            Layout.alignment: Qt.AlignVCenter
            visible: root.width >= root.s(300)
            color: ThemeBackend.line
        }

        ColumnLayout {
            Layout.alignment: Qt.AlignVCenter
            visible: root.width >= root.s(300)
            spacing: root.s(2)

            RowLayout {
                spacing: root.s(6)
                Text {
                    text: "АГЕНТЫ"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(5.4)
                    font.letterSpacing: 0.9
                }
                Text {
                    text: root.available ? String(root.payload.agents || 0) : "—"
                    color: ThemeBackend.text
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(9)
                    font.weight: Font.Medium
                }
            }

            RowLayout {
                spacing: root.s(6)
                Text {
                    text: "OUT"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(5.4)
                    font.letterSpacing: 0.9
                }
                Text {
                    text: root.available ? String(root.payload.outTokens || "0") : "—"
                    color: ThemeBackend.text
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(9)
                    font.weight: Font.Medium
                }
            }
        }
    }
}
