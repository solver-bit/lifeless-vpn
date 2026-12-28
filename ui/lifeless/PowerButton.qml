import QtQuick
import QtQuick.Layouts
import "."

Item {
    id: root

    property string state: "off"
    property string endpoint: ""
    property bool hovered: false
    property bool pressed: false
    property real pulse: 0.0
    signal clicked()

    readonly property bool on: state === "on"
    readonly property bool busy: state === "connecting" || state === "disconnecting"
    readonly property real fillLevel: on ? 1.0 : (busy ? (0.18 + pulse * 0.55) : 0.0)
    readonly property color ink: on || (busy && fillLevel > 0.55) ? Theme.base : Theme.text
    readonly property string label: {
        if (state === "on") return "PROTECTED";
        if (state === "connecting") return "CONNECTING";
        if (state === "disconnecting") return "DISCONNECTING";
        if (state === "error") return "ERROR";
        return "STANDBY";
    }

    implicitHeight: 178

    Rectangle {
        id: card
        anchors.fill: parent
        radius: Theme.radius
        color: Theme.surface0
        border.width: 1
        border.color: root.on ? Theme.lineStrong : Theme.line
        clip: true

        Behavior on border.color { ColorAnimation { duration: 260 } }

        // rising fill
        Rectangle {
            id: fill
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: card.height * root.fillLevel
            radius: 0
            color: Theme.text
            opacity: 0.96
            Behavior on height {
                NumberAnimation { duration: 580; easing.type: Easing.OutCubic }
            }

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                height: 1
                color: Theme.base
                opacity: 0.18
            }
        }

        // subtle static sheen
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 1
            color: Theme.lineStrong
            opacity: 0.9
        }

        Column {
            anchors.centerIn: parent
            spacing: 8

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.state === "error" ? "󰅚" : (root.on ? "󰒃" : "󰒃")
                color: root.ink
                font.family: Theme.iconFont
                font.pixelSize: 42
                Behavior on color { ColorAnimation { duration: 260 } }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.label
                color: root.ink
                font.family: Theme.fontFamily
                font.pixelSize: 14
                font.letterSpacing: 3.6
                font.weight: Font.Bold
                Behavior on color { ColorAnimation { duration: 260 } }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.endpoint
                color: root.on ? Qt.rgba(Theme.base.r, Theme.base.g, Theme.base.b, 0.56)
                               : Theme.overlay0
                font.family: Theme.fontFamily
                font.pixelSize: 8
                font.letterSpacing: 0.8
                Behavior on color { ColorAnimation { duration: 260 } }
            }
        }

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: root.hovered = true
            onExited: root.hovered = false
            onPressed: root.pressed = true
            onReleased: root.pressed = false
            onClicked: root.clicked()
        }

        scale: root.pressed ? 0.985 : (root.hovered ? 1.006 : 1.0)
        Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutQuart } }
    }

    SequentialAnimation {
        running: root.busy
        loops: Animation.Infinite
        NumberAnimation { target: root; property: "pulse"; to: 1.0; duration: 800; easing.type: Easing.InOutSine }
        NumberAnimation { target: root; property: "pulse"; to: 0.0; duration: 800; easing.type: Easing.InOutSine }
    }
}
