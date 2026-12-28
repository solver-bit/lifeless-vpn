import QtQuick
import "../../../"
import "."

// Круглый орб: большая кнопка-щит, клик переключает VPN.
VpnWidgetBase {
    id: root

    minWidth: s(160)
    minHeight: s(160)
    maxWidth: s(380)
    maxHeight: s(380)
    minAspect: 1.0
    maxAspect: 1.0

    readonly property real orbSize: Math.max(s(120), Math.min(width, height) - s(24))

    Rectangle {
        id: pulse
        anchors.centerIn: orb
        width: orb.width
        height: width
        radius: width / 2
        color: "transparent"
        border.width: 1
        border.color: Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.45)
        visible: root.connected
        opacity: 0
        scale: 1

        SequentialAnimation on scale {
            running: root.connected
            loops: Animation.Infinite
            NumberAnimation { from: 1.0; to: 1.35; duration: 1800; easing.type: Easing.OutCubic }
        }
        SequentialAnimation on opacity {
            running: root.connected
            loops: Animation.Infinite
            NumberAnimation { from: 0.45; to: 0.0; duration: 1800; easing.type: Easing.OutCubic }
        }
    }

    Rectangle {
        id: orb
        anchors.centerIn: parent
        width: root.orbSize
        height: width
        radius: width / 2
        color: root.connected
            ? Qt.alpha(ThemeBackend.text, 0.10)
            : Qt.alpha(ThemeBackend.surface0, Math.max(0.55, ThemeBackend.elementOpacity))
        border.width: root.busy ? 2 : 1
        border.color: root.busy
            ? ThemeBackend.peach
            : Qt.alpha(ThemeBackend.text, root.connected ? 0.24 : 0.12)
        Behavior on color { ColorAnimation { duration: 260 } }
        Behavior on border.color { ColorAnimation { duration: 260 } }

        Column {
            anchors.centerIn: parent
            spacing: root.s(4)

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "󰒃"
                color: root.ink
                font.family: ThemeBackend.iconFont
                font.pixelSize: Math.min(root.s(46), root.orbSize * 0.34)
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.stateLabel
                color: root.ink
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.s(9)
                font.letterSpacing: 1.8
                font.weight: Font.Bold
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: root.connected
                text: VpnState.ping > 0 ? VpnState.ping + " ms" : ""
                color: ThemeBackend.overlay1
                font.family: ThemeBackend.fontFamily
                font.pixelSize: root.s(7)
            }
        }

        MouseArea {
            anchors.fill: parent
            enabled: !root.previewMode
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.toggleVpn()
        }
    }

    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: root.s(2)
        text: VpnState.node
        color: ThemeBackend.overlay1
        font.family: ThemeBackend.fontFamily
        font.pixelSize: root.s(7)
    }
}
