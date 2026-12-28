import QtQuick
import QtQuick.Layouts
import Quickshell
import ".."
import "../reusables"

Item {
    id: root

    property string state: "off"
    property string endpoint: ""
    property bool hovered: false
    property bool pressed: false
    property real holdFill: 0.0
    property real flash: 0.0
    property bool triggered: false
    property int chargeHandle: -1

    readonly property bool connected: state === "on"
    readonly property bool busy: state === "connecting" || state === "disconnecting"
    readonly property color inkBase: connected ? ThemeBackend.base : ThemeBackend.text
    readonly property color ink: {
        if (!connected) return holdFill > 0.5 ? ThemeBackend.base : ThemeBackend.text;
        return holdFill > 0.5 ? ThemeBackend.text : ThemeBackend.base;
    }
    readonly property string label: {
        if (state === "on") return "PROTECTED";
        if (state === "connecting") return "CONNECTING";
        if (state === "disconnecting") return "DISCONNECTING";
        if (state === "error") return "ERROR";
        return "STANDBY";
    }

    implicitWidth: 174
    implicitHeight: 174

    signal activated()

    Rectangle {
        id: disc
        anchors.fill: parent
        radius: width / 2
        color: root.connected ? ThemeBackend.text : ThemeBackend.surface0
        border.width: 1
        border.color: root.connected ? ThemeBackend.text : Qt.rgba(ThemeBackend.text.r, ThemeBackend.text.g, ThemeBackend.text.b, 0.14)
        clip: true

        Behavior on color { ColorAnimation { duration: 320 } }
        Behavior on border.color { ColorAnimation { duration: 320 } }

        FluidWave {
            id: wave
            anchors.fill: parent
            radius: parent.width / 2
            fillLevel: root.holdFill
            waveAmp: root.holdFill > 0.001 && root.holdFill < 0.999
                ? Math.sin(root.holdFill * Math.PI) * 7
                : 0
            phase: wavePhase
            vertical: 1.0
            color1: root.connected ? ThemeBackend.base : ThemeBackend.text
            color2: color1
            visible: root.holdFill > 0.001

            property real wavePhase: 0.0
            NumberAnimation on wavePhase {
                running: wave.visible
                loops: Animation.Infinite
                from: 0
                to: Math.PI * 2
                duration: 900
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            color: root.connected ? ThemeBackend.base : ThemeBackend.text
            opacity: root.flash * 0.25
        }

        Column {
            anchors.centerIn: parent
            spacing: 5

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.state === "error" ? "󰅚" : "󰒃"
                color: root.ink
                font.family: ThemeBackend.iconFont
                font.pixelSize: 40
                Behavior on color { ColorAnimation { duration: 180 } }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.label
                color: root.ink
                font.family: ThemeBackend.fontFamily
                font.pixelSize: 10
                font.letterSpacing: 3
                font.weight: Font.Bold
                Behavior on color { ColorAnimation { duration: 180 } }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.endpoint
                color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.55)
                font.family: ThemeBackend.fontFamily
                font.pixelSize: 7
                font.letterSpacing: 0.6
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        enabled: !root.busy

        onEntered: root.hovered = true
        onExited: root.hovered = false
        onPressed: {
            root.pressed = true;
            if (root.chargeHandle !== -1 && typeof Sounds !== "undefined") {
                Sounds.stopSfx(root.chargeHandle);
                root.chargeHandle = -1;
            }
            if (typeof Sounds !== "undefined") {
                root.chargeHandle = Sounds.playUntilStopped("reusables/fillbutton/charge_loop.wav", 0.6, false);
            }
            drainAnim.stop();
            fillAnim.start();
        }
        onReleased: {
            root.pressed = false;
            if (!root.triggered && root.holdFill < 1.0) {
                if (root.chargeHandle !== -1 && typeof Sounds !== "undefined") {
                    Sounds.stopSfx(root.chargeHandle);
                    root.chargeHandle = -1;
                }
                fillAnim.stop();
                drainAnim.start();
            }
        }
        onCanceled: {
            root.pressed = false;
            if (!root.triggered) {
                if (root.chargeHandle !== -1 && typeof Sounds !== "undefined") {
                    Sounds.stopSfx(root.chargeHandle);
                    root.chargeHandle = -1;
                }
                fillAnim.stop();
                drainAnim.start();
            }
        }
    }

    scale: root.pressed ? 0.97 : (root.hovered ? 1.02 : 1.0)
    Behavior on scale { NumberAnimation { duration: 350; easing.type: Easing.OutQuart } }

    NumberAnimation {
        id: fillAnim
        target: root
        property: "holdFill"
        to: 1.0
        duration: 900 * (1.0 - root.holdFill)
        easing.type: Easing.InSine
        onFinished: {
            root.triggered = true;
            root.flash = 0.6;
            if (root.chargeHandle !== -1 && typeof Sounds !== "undefined") {
                Sounds.stopSfx(root.chargeHandle);
                root.chargeHandle = -1;
            }
            if (typeof Sounds !== "undefined")
                Sounds.playSfx("reusables/fillbutton/button.wav");
            flashAnim.start();
            root.activated();
            drainAnim.start();
        }
    }

    NumberAnimation {
        id: drainAnim
        target: root
        property: "holdFill"
        to: 0.0
        duration: 1200 * root.holdFill
        easing.type: Easing.OutQuad
        onFinished: root.triggered = false
    }

    PropertyAnimation {
        id: flashAnim
        target: root
        property: "flash"
        to: 0.0
        duration: 500
        easing.type: Easing.OutExpo
    }
}
