import QtQuick
import QtQuick.Layouts
import "../../../"
import "../../../reusables"

// Стартовый экран мини-игр: «Змейка» приоритетнее и стоит первой.
Item {
    id: chooser

    signal picked(string id)
    signal closeRequested()

    function s(v) {
        if (typeof Scaler !== "undefined" && typeof Scaler.s === "function") return Math.round(Scaler.s(v));
        return v;
    }

    Rectangle {
        id: card
        anchors.fill: parent
        radius: Math.max(s(12), ThemeBackend.clampedBorderRadius)
        color: Qt.alpha(ThemeBackend.surface0, 0.96)
        border.width: 1
        border.color: Qt.alpha(ThemeBackend.text, 0.12)
        clip: true

        WallpaperBlur {
            anchors.fill: parent
            radius: card.radius
            z: -1
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.topMargin: s(10)
            width: parent.width - s(28)
            height: s(1)
            radius: height / 2
            color: Qt.alpha(ThemeBackend.green, 0.55)
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: s(14)
        spacing: s(8)

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: s(34)
            spacing: s(8)

            Item {
                Layout.preferredWidth: s(24)
                Layout.preferredHeight: s(26)

                Rectangle { x: s(1); y: s(3); width: s(6); height: s(6); radius: s(2); color: ThemeBackend.green }
                Rectangle { x: s(8); y: s(8); width: s(6); height: s(6); radius: s(2); color: ThemeBackend.green }
                Rectangle { x: s(15); y: s(13); width: s(6); height: s(6); radius: s(2); color: ThemeBackend.green }
                Rectangle { x: s(8); y: s(17); width: s(6); height: s(6); radius: s(2); color: ThemeBackend.mauve }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: s(0)
                Text {
                    Layout.fillWidth: true
                    text: "МИНИ-ИГРЫ"
                    color: ThemeBackend.text
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: s(9)
                    font.letterSpacing: 1.5
                    font.weight: Font.Bold
                }
                Text {
                    Layout.fillWidth: true
                    text: "выбери, чем занять паузу"
                    color: ThemeBackend.overlay1
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: s(6.8)
                    elide: Text.ElideRight
                }
            }

            Text {
                text: "×"
                color: closeArea.containsMouse ? ThemeBackend.text : ThemeBackend.overlay1
                font.family: ThemeBackend.fontFamily
                font.pixelSize: s(17)
                MouseArea {
                    id: closeArea
                    anchors.fill: parent
                    anchors.margins: -s(6)
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: chooser.closeRequested()
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: s(132)
            radius: s(12)
            color: snakeArea.containsMouse ? Qt.alpha(ThemeBackend.green, 0.11) : Qt.alpha(ThemeBackend.surface1, 0.34)
            border.width: 1
            border.color: snakeArea.containsMouse ? Qt.alpha(ThemeBackend.green, 0.45) : Qt.alpha(ThemeBackend.text, 0.09)
            scale: snakeArea.containsMouse ? 1.012 : 1.0
            Behavior on color { ColorAnimation { duration: 150 } }
            Behavior on border.color { ColorAnimation { duration: 150 } }
            Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

            RowLayout {
                anchors.fill: parent
                anchors.margins: s(12)
                spacing: s(12)

                Item {
                    Layout.preferredWidth: s(62)
                    Layout.preferredHeight: s(62)

                    Rectangle { x: s(2); y: s(8); width: s(18); height: s(18); radius: s(5); color: ThemeBackend.green }
                    Rectangle { x: s(18); y: s(8); width: s(18); height: s(18); radius: s(5); color: ThemeBackend.green }
                    Rectangle { x: s(30); y: s(22); width: s(18); height: s(18); radius: s(5); color: ThemeBackend.green }
                    Rectangle { x: s(14); y: s(34); width: s(18); height: s(18); radius: s(5); color: ThemeBackend.green }
                    Rectangle { x: s(46); y: s(40); width: s(9); height: s(9); radius: s(5); color: ThemeBackend.peach }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: s(2)

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: s(6)
                        Text {
                            text: "ЗМЕЙКА"
                            color: ThemeBackend.green
                            font.family: ThemeBackend.fontFamily
                            font.pixelSize: s(14)
                            font.weight: Font.Bold
                        }
                        Rectangle {
                            Layout.preferredWidth: s(58)
                            Layout.preferredHeight: s(15)
                            radius: s(7)
                            color: Qt.alpha(ThemeBackend.green, 0.14)
                            border.width: 1
                            border.color: Qt.alpha(ThemeBackend.green, 0.32)
                            Text {
                                anchors.centerIn: parent
                                text: "ПРИОРИТЕТ"
                                color: ThemeBackend.green
                                font.family: ThemeBackend.fontFamily
                                font.pixelSize: s(4.8)
                                font.letterSpacing: 0.8
                                font.weight: Font.Bold
                            }
                        }
                        Item { Layout.fillWidth: true }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: "классика · стрелки, WASD или свайп"
                        color: ThemeBackend.subtext0
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: s(7)
                    }
                    Text {
                        Layout.fillWidth: true
                        text: "расти, собирай еду и не врезайся"
                        color: ThemeBackend.overlay1
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: s(6.4)
                        elide: Text.ElideRight
                    }
                }

                Text {
                    text: "›"
                    color: ThemeBackend.green
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: s(20)
                }
            }

            MouseArea {
                id: snakeArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: chooser.picked("snake")
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: s(112)
            radius: s(12)
            color: towerArea.containsMouse ? Qt.alpha(ThemeBackend.peach, 0.10) : Qt.alpha(ThemeBackend.surface1, 0.28)
            border.width: 1
            border.color: towerArea.containsMouse ? Qt.alpha(ThemeBackend.peach, 0.42) : Qt.alpha(ThemeBackend.text, 0.08)
            scale: towerArea.containsMouse ? 1.012 : 1.0
            Behavior on color { ColorAnimation { duration: 150 } }
            Behavior on border.color { ColorAnimation { duration: 150 } }
            Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

            RowLayout {
                anchors.fill: parent
                anchors.margins: s(12)
                spacing: s(12)

                Item {
                    Layout.preferredWidth: s(62)
                    Layout.preferredHeight: s(62)

                    Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: s(8); width: s(46); height: s(10); radius: s(3); color: ThemeBackend.peach }
                    Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: s(21); width: s(34); height: s(10); radius: s(3); color: ThemeBackend.mauve }
                    Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: s(34); width: s(22); height: s(10); radius: s(3); color: ThemeBackend.green }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: s(2)
                    Text {
                        text: "БАШНЯ"
                        color: ThemeBackend.peach
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: s(14)
                        font.weight: Font.Bold
                    }
                    Text {
                        Layout.fillWidth: true
                        text: "точность · клик или кнопка"
                        color: ThemeBackend.subtext0
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: s(7)
                    }
                    Text {
                        Layout.fillWidth: true
                        text: "ставь блоки ровно и строй выше"
                        color: ThemeBackend.overlay1
                        font.family: ThemeBackend.fontFamily
                        font.pixelSize: s(6.4)
                        elide: Text.ElideRight
                    }
                }

                Text {
                    text: "›"
                    color: ThemeBackend.peach
                    font.family: ThemeBackend.fontFamily
                    font.pixelSize: s(20)
                }
            }

            MouseArea {
                id: towerArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: chooser.picked("tower")
            }
        }

        Item { Layout.fillHeight: true }

        Text {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: "займи паузу, пока агент думает"
            color: ThemeBackend.overlay1
            font.family: ThemeBackend.fontFamily
            font.pixelSize: s(6)
            font.letterSpacing: 0.5
        }
    }
}
