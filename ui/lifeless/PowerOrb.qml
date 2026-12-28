import QtQuick
import QtQuick.Effects
import "."

Item {
    id: root

    property bool on: true
    property bool busy: false
    property real spin: 0
    signal clicked()

    implicitWidth: 190
    implicitHeight: 190

    Rectangle {
        id: glow
        anchors.centerIn: parent
        width: parent.width * 0.88
        height: width
        radius: width / 2
        color: root.on
            ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.082)
            : Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.03)
        scale: root.on ? 1.0 : 0.86
        opacity: root.on ? 1.0 : 0.55
        layer.enabled: true
        layer.effect: MultiEffect {
            blurEnabled: true
            blur: 1.0
            blurMax: 96
            saturation: 0
        }
        Behavior on scale { NumberAnimation { duration: 420; easing.type: Easing.OutExpo } }
        Behavior on opacity { NumberAnimation { duration: 320 } }
    }

    Canvas {
        id: staticRing
        anchors.fill: parent
        onPaint: {
            let ctx = getContext("2d");
            ctx.reset();
            let c = width / 2;
            let r = width / 2 - 8;
            ctx.lineWidth = 1;
            ctx.strokeStyle = Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.10);
            ctx.beginPath();
            ctx.arc(c, c, r, 0, Math.PI * 2);
            ctx.stroke();
        }
    }

    Canvas {
        id: orbit
        anchors.fill: parent
        rotation: root.spin
        onPaint: {
            let ctx = getContext("2d");
            ctx.reset();
            let c = width / 2;
            let r = width / 2 - 8;
            ctx.lineWidth = 1.6;
            ctx.strokeStyle = root.on
                ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.82)
                : Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.22);
            ctx.beginPath();
            ctx.arc(c, c, r, -Math.PI / 2, -Math.PI / 2 + Math.PI * 0.42);
            ctx.stroke();
            ctx.fillStyle = root.on ? Theme.text : Theme.overlay0;
            ctx.beginPath();
            ctx.arc(c + r * Math.cos(-Math.PI / 2 + Math.PI * 0.42),
                    c + r * Math.sin(-Math.PI / 2 + Math.PI * 0.42), 2.2, 0, Math.PI * 2);
            ctx.fill();
        }
    }

    NumberAnimation on spin {
        from: 0
        to: 360
        duration: root.on ? 9000 : 18000
        loops: Animation.Infinite
        running: true
    }

    Rectangle {
        anchors.centerIn: parent
        width: 136
        height: 136
        radius: 68
        color: Theme.base
        border.width: 1
        border.color: root.on
            ? Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.14)
            : Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.07)
        Behavior on border.color { ColorAnimation { duration: 260 } }

        Rectangle {
            anchors.fill: parent
            anchors.margins: 1
            radius: parent.radius - 1
            color: "transparent"
            border.width: 1
            border.color: Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.04)
        }
    }

    Text {
        anchors.centerIn: parent
        anchors.verticalCenterOffset: -7
        text: "󰒃"
        color: root.on ? Theme.text : Theme.overlay0
        font.family: Theme.iconFont
        font.pixelSize: 46
        Behavior on color { ColorAnimation { duration: 260 } }
    }

    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: 34
        text: root.busy ? "···" : (root.on ? "ON" : "OFF")
        color: root.on ? Theme.subtext1 : Theme.overlay0
        font.family: Theme.fontFamily
        font.pixelSize: 9
        font.letterSpacing: 3
        font.weight: Font.Bold
    }

    HoverHandler {
        cursorShape: Qt.PointingHandCursor
    }

    TapHandler {
        onTapped: root.clicked()
    }
}
