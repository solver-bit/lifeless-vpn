import QtQuick
import QtQuick.Layouts
import "../../../"
import "../../../reusables"
import "."

// Вариант Card: полная карточка OpenCode.
OpenCodeWidgetBase {
    id: root

    Rectangle {
        id: card
        anchors.fill: parent
        radius: Math.max(s(10), ThemeBackend.clampedBorderRadius)
        color: Qt.alpha(ThemeBackend.surface0, ThemeBackend.elementOpacity)
        border.width: 1
        border.color: root.hovered ? Qt.alpha(root.accent, 0.48) : Qt.alpha(ThemeBackend.text, 0.10)
        clip: true
        Behavior on border.color { ColorAnimation { duration: 180 } }

        WallpaperBlur {
            anchors.fill: parent
            radius: card.radius
            z: -1
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: root.s(10)
            width: parent.width - root.s(28)
            height: root.s(1)
            radius: height / 2
            color: Qt.alpha(root.accent, root.busy ? 0.72 : 0.28)
            Behavior on color { ColorAnimation { duration: 240 } }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.s(12)
        spacing: root.s(7)

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: root.s(28)
            spacing: root.s(8)

            Rectangle {
                Layout.preferredWidth: root.s(28)
                Layout.preferredHeight: root.s(28)
                radius: Math.max(0, card.radius - root.s(7))
                color: Qt.alpha(root.accent, 0.10)
                border.width: 1
                border.color: Qt.alpha(root.accent, 0.30)
                scale: root.hovered ? 1.04 : 1.0
                Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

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
                spacing: root.s(1)

                Text {
                    Layout.fillWidth: true
                    text: "OPENCODE"
                    color: ThemeBackend.text
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(8.5)
                    font.letterSpacing: 1.6
                    font.weight: Font.Bold
                    elide: Text.ElideRight
                }

                Text {
                    Layout.fillWidth: true
                    text: root.available ? "ЛОКАЛЬНЫЙ АГЕНТ" : "НЕТ СВЯЗИ"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(5.8)
                    font.letterSpacing: 1.0
                    elide: Text.ElideRight
                }
            }

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: statusRow.implicitWidth + root.s(14)
                implicitHeight: root.s(18)
                radius: height / 2
                color: Qt.alpha(root.accent, root.busy ? 0.14 : 0.08)
                border.width: 1
                border.color: Qt.alpha(root.accent, root.busy ? 0.42 : 0.22)
                Behavior on border.color { ColorAnimation { duration: 200 } }

                Row {
                    id: statusRow
                    anchors.centerIn: parent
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
                            NumberAnimation { to: 0.25; duration: 460; easing.type: Easing.InOutSine }
                            NumberAnimation { to: 1.0; duration: 460; easing.type: Easing.InOutSine }
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.statusText
                        color: root.accent
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: root.fs(5.8)
                        font.letterSpacing: 0.7
                        font.weight: Font.Bold
                    }
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: root.s(2)

            Text {
                Layout.fillWidth: true
                text: root.titleText
                textFormat: Text.PlainText
                color: root.available ? ThemeBackend.text : ThemeBackend.subtext0
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.fs(12)
                font.weight: Font.Bold
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }

            Text {
                Layout.fillWidth: true
                text: root.metaText
                textFormat: Text.PlainText
                color: ThemeBackend.overlay1
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.fs(7)
                elide: Text.ElideRight
            }
        }

        Item { Layout.fillHeight: true }

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: root.s(27)
            spacing: root.s(10)

            ColumnLayout {
                Layout.fillWidth: true
                spacing: root.s(1)
                Text {
                    text: "ЧАТЫ"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(5.6)
                    font.letterSpacing: 1.1
                }
                Text {
                    text: root.available ? String(root.payload.sessions || 0) : "—"
                    color: ThemeBackend.text
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(11)
                    font.weight: Font.Medium
                }
            }

            Rectangle { width: 1; height: root.s(20); color: ThemeBackend.line }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: root.s(1)
                Text {
                    text: "АГЕНТЫ"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(5.6)
                    font.letterSpacing: 1.1
                }
                Text {
                    text: root.available ? String(root.payload.agents || 0) : "—"
                    color: ThemeBackend.text
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(11)
                    font.weight: Font.Medium
                }
            }

            Rectangle { width: 1; height: root.s(20); color: ThemeBackend.line }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: root.s(1)
                Text {
                    text: "OUT"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(5.6)
                    font.letterSpacing: 1.1
                }
                Text {
                    text: root.available ? String(root.payload.outTokens || "0") : "—"
                    color: ThemeBackend.text
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: root.fs(11)
                    font.weight: Font.Medium
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: root.s(11)
            spacing: root.s(6)

            Text {
                Layout.fillWidth: true
                text: root.ageText
                color: ThemeBackend.overlay1
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.fs(6.2)
                elide: Text.ElideRight
            }

            Text {
                text: root.openText
                color: root.hovered ? root.accent : ThemeBackend.subtext0
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.fs(6.2)
                font.letterSpacing: 0.6
                font.weight: Font.Bold
                Behavior on color { ColorAnimation { duration: 160 } }
            }
        }
    }
}
