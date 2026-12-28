import QtQuick
import QtQuick.Layouts
import "../../../"
import "../../../reusables"
import "."

// Вариант Console: моноширинный терминал с сессией и метриками.
OpenCodeWidgetBase {
    id: root

    minWidth: s(220)
    minHeight: s(140)
    maxWidth: s(600)
    maxHeight: s(340)
    minAspect: 1.25
    maxAspect: 3.4

    readonly property real vui: Math.max(0.80, Math.min(1.16, Math.min(width / 340, height / 180)))
    function vfs(v) { return Math.max(6, Math.round(s(v * vui))) }

    Rectangle {
        id: screen
        anchors.fill: parent
        radius: Math.max(s(6), ThemeBackend.clampedBorderRadius - s(4))
        color: Qt.alpha(ThemeBackend.mantle, 0.94)
        border.width: 1
        border.color: root.hovered ? Qt.alpha(root.accent, 0.62) : Qt.alpha(root.accent, 0.26)
        clip: true
        Behavior on border.color { ColorAnimation { duration: 180 } }

        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: root.s(23)
            color: Qt.alpha(ThemeBackend.surface0, 0.72)
            border.width: 0

            Row {
                anchors.left: parent.left
                anchors.leftMargin: root.s(10)
                anchors.verticalCenter: parent.verticalCenter
                spacing: root.s(5)

                Repeater {
                    model: 3
                    Rectangle {
                        width: root.s(6)
                        height: width
                        radius: width / 2
                        color: index === 0 ? ThemeBackend.red : (index === 1 ? ThemeBackend.yellow : ThemeBackend.green)
                        opacity: 0.75
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    leftPadding: root.s(4)
                    visible: root.width >= root.s(280)
                    text: "opencode://local"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(6.2)
                    font.letterSpacing: 0.3
                }
            }

            Row {
                anchors.right: parent.right
                anchors.rightMargin: root.s(10)
                anchors.verticalCenter: parent.verticalCenter
                spacing: root.s(5)

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: root.s(5)
                    height: width
                    radius: width / 2
                    color: root.accent

                    SequentialAnimation on opacity {
                        running: root.busy
                        loops: Animation.Infinite
                        NumberAnimation { to: 0.2; duration: 460; easing.type: Easing.InOutSine }
                        NumberAnimation { to: 1.0; duration: 460; easing.type: Easing.InOutSine }
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.statusText
                    color: root.accent
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(6)
                    font.letterSpacing: 0.7
                    font.weight: Font.Bold
                }
            }

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 1
                color: ThemeBackend.line
            }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: root.s(13)
            anchors.rightMargin: root.s(13)
            anchors.topMargin: root.s(31)
            anchors.bottomMargin: root.s(10)
            spacing: root.s(3)

            RowLayout {
                Layout.fillWidth: true
                spacing: root.s(6)

                Text {
                    text: "> session"
                    color: root.accent
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(6.4)
                    font.letterSpacing: 0.4
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: root.available ? String(root.payload.version || "") : ""
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(6)
                }
            }

            Text {
                Layout.fillWidth: true
                text: root.titleText
                textFormat: Text.PlainText
                color: root.available ? ThemeBackend.text : ThemeBackend.subtext0
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.vfs(12.5)
                font.weight: Font.Bold
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }

            Text {
                Layout.fillWidth: true
                text: {
                    if (!root.available) return root.metaText;
                    let p = root.payload.project ? ("project/" + String(root.payload.project)) : "project/—";
                    let a = root.payload.agent ? ("agent/" + String(root.payload.agent)) : "agent/—";
                    let m = root.payload.model ? ("model/" + String(root.payload.model)) : "model/—";
                    return p + "   " + a + "   " + m;
                }
                textFormat: Text.PlainText
                color: ThemeBackend.overlay1
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.vfs(6.6)
                elide: Text.ElideRight
                maximumLineCount: 1
            }

            Item { Layout.fillHeight: true }

            RowLayout {
                Layout.fillWidth: true
                spacing: root.s(8)

                Text {
                    text: "[ chats " + (root.available ? String(root.payload.sessions || 0) : "—") + " ]"
                    color: ThemeBackend.subtext0
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(6.4)
                }

                Text {
                    text: "[ agents " + (root.available ? String(root.payload.agents || 0) : "—") + " ]"
                    color: ThemeBackend.subtext0
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(6.4)
                }

                Text {
                    text: "[ out " + (root.available ? String(root.payload.outTokens || "0") : "—") + " ]"
                    color: ThemeBackend.subtext0
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(6.4)
                }

                Item { Layout.fillWidth: true }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: root.s(5)

                Text {
                    text: "updated: " + root.ageText
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(6)
                    elide: Text.ElideRight
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: "↵ " + root.openText
                    color: root.hovered ? root.accent : ThemeBackend.subtext0
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(6)
                    font.letterSpacing: 0.3
                    font.weight: Font.Bold
                    Behavior on color { ColorAnimation { duration: 160 } }
                }

                Text {
                    id: cursor
                    text: "█"
                    color: root.accent
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.vfs(6)

                    SequentialAnimation on opacity {
                        running: root.busy
                        loops: Animation.Infinite
                        NumberAnimation { to: 0.15; duration: 420 }
                        NumberAnimation { to: 1.0; duration: 420 }
                    }
                }
            }
        }
    }
}
