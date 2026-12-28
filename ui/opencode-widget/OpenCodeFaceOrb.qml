import QtQuick
import QtQuick.Layouts
import "../../../"
import "../../../reusables"
import "."

// Вариант Orb: круглый статус-орб с логотипом, сессией и пульсацией.
OpenCodeWidgetBase {
    id: root

    minWidth: s(160)
    minHeight: s(160)
    maxWidth: s(320)
    maxHeight: s(320)
    minAspect: 0.90
    maxAspect: 1.12
    isRound: true

    readonly property real orbSize: Math.max(s(130), Math.min(width, height) - s(18))
    readonly property real vui: Math.max(0.80, Math.min(1.18, orbSize / 210))
    function vfs(v) { return Math.max(6, Math.round(s(v * vui))) }

    Rectangle {
        id: pulse
        anchors.centerIn: orb
        width: orb.width
        height: width
        radius: width / 2
        color: "transparent"
        border.width: 1
        border.color: Qt.alpha(root.accent, 0.45)
        visible: root.busy
        opacity: 0
        scale: 1

        SequentialAnimation on scale {
            running: root.busy
            loops: Animation.Infinite
            NumberAnimation { from: 1.0; to: 1.24; duration: 1600; easing.type: Easing.OutCubic }
        }
        SequentialAnimation on opacity {
            running: root.busy
            loops: Animation.Infinite
            NumberAnimation { from: 0.42; to: 0.0; duration: 1600; easing.type: Easing.OutCubic }
        }
    }

    Rectangle {
        id: orb
        anchors.centerIn: parent
        width: root.orbSize
        height: width
        radius: width / 2
        color: Qt.alpha(ThemeBackend.surface0, Math.max(0.62, ThemeBackend.elementOpacity))
        border.width: root.busy ? 2 : 1
        border.color: root.hovered ? Qt.alpha(root.accent, 0.62) : Qt.alpha(root.accent, root.busy ? 0.42 : 0.20)
        Behavior on border.color { ColorAnimation { duration: 220 } }

        WallpaperBlur {
            anchors.fill: parent
            radius: orb.radius
            z: -1
        }

        Column {
            anchors.centerIn: parent
            width: orb.width * 0.74
            spacing: root.s(4)

            Image {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.max(root.s(30), Math.min(root.s(58), orb.width * 0.29))
                height: width
                source: Qt.resolvedUrl("opencode.png")
                sourceSize.width: width * 2
                sourceSize.height: width * 2
                fillMode: Image.PreserveAspectFit
                smooth: true
                asynchronous: true
            }

            Text {
                width: parent.width
                text: root.titleText
                textFormat: Text.PlainText
                color: root.available ? ThemeBackend.text : ThemeBackend.subtext0
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.vfs(9.5)
                font.weight: Font.Bold
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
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
                    font.pixelSize: root.vfs(5.8)
                    font.letterSpacing: 0.8
                    font.weight: Font.Bold
                }
            }

            Text {
                width: parent.width
                visible: root.available
                text: {
                    let p = root.payload.project ? String(root.payload.project) : "";
                    let a = root.payload.agents ? String(root.payload.agents) + " агентов" : "";
                    let parts = [p, a].filter(function(v) { return v !== ""; });
                    return parts.join("  ·  ");
                }
                color: ThemeBackend.overlay1
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.vfs(5.4)
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                maximumLineCount: 1
            }

            Text {
                width: parent.width
                visible: root.available
                text: root.ageText
                color: ThemeBackend.overlay1
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.vfs(5.1)
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                maximumLineCount: 1
            }
        }
    }
}
