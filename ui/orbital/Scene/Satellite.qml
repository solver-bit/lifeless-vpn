import QtQuick
import QtQuick.Shapes
import Quickshell
import "../Services/OrbitalMath.js" as OrbitalMath

Item {
    id: sat

    property var entry: null
    property var orbit: ({ radius: 1.5, eccentricity: 0.0, inclination: 0, node: 0, speed: 0.07, phase: 0.0 })
    property real clock: 0
    // Дополнительный угол от анимации смены страницы: старые медальоны
    // раскручиваются и плавно замедляются, новые появляются после оборота.
    property real spin: 0
    property real planetWorldRadius: 50
    property real camZ: 900
    property real focal: 1483
    property real centerX: 280
    property real centerY: 558
    property real systemYaw: 0
    property real focusBlend: 0
    property real baseSize: 40
    property real iconSize: 21

    property bool hovered: false

    signal activated()

    readonly property var worldOrbit: ({
        radius: orbit.radius * planetWorldRadius,
        eccentricity: orbit.eccentricity,
        inclination: orbit.inclination,
        node: orbit.node
    })

    readonly property real angle: orbit.phase + spin
        + clock * orbit.speed * (1.0 - (1.0 - focusSpeed) * focusBlend)

    property real focusSpeed: 0.45

    readonly property var worldPos: OrbitalMath.orbitPoint(worldOrbit, angle, systemYaw)
    readonly property var proj: OrbitalMath.project(worldPos, camZ, focal, centerX, centerY)
    readonly property bool occluded: OrbitalMath.hidden(worldPos, camZ, planetWorldRadius)
    readonly property real depthScale: Math.max(0.84, Math.min(1.16, camZ / (camZ - worldPos.z)))
    readonly property real depthNorm: Math.max(0.0, Math.min(1.0, worldPos.z / planetWorldRadius * 0.5 + 0.5))

    width: baseSize * depthScale
    height: width
    x: proj.x - width / 2
    y: proj.y - height / 2
    opacity: (entry === null || occluded) ? 0.0 : (0.72 + 0.28 * depthNorm)
    visible: opacity > 0.01
    enabled: entry !== null && !occluded

    // область ввода для mask: чуть больше самого медальона
    readonly property real hitSize: (entry !== null && !occluded) ? Math.round(width * 1.2) : 0
    readonly property real hitX: entry !== null ? Math.round(x + (width - hitSize) / 2) : 0
    readonly property real hitY: entry !== null ? Math.round(y + (height - hitSize) / 2) : 0

    scale: hovered ? 1.12 : (1.0 + 0.035 * focusBlend)
    Behavior on scale {
        NumberAnimation { duration: 170; easing.type: Easing.OutCubic }
    }

    Shape {
        id: halo
        anchors.centerIn: parent
        width: parent.width * 2.0
        height: width
        opacity: sat.hovered ? 1.0 : 0.0
        Behavior on opacity { NumberAnimation { duration: 180 } }
        preferredRendererType: Shape.CurveRenderer

        ShapePath {
            strokeWidth: 0
            fillGradient: RadialGradient {
                centerX: halo.width / 2
                centerY: halo.height / 2
                centerRadius: halo.width / 2
                GradientStop { position: 0.30; color: "#2eB8BEC3" }
                GradientStop { position: 0.66; color: "#12B8BEC3" }
                GradientStop { position: 1.00; color: "#00B8BEC3" }
            }
            startX: halo.width / 2
            startY: 0
            PathAngleArc {
                centerX: halo.width / 2
                centerY: halo.height / 2
                radiusX: halo.width / 2
                radiusY: halo.height / 2
                startAngle: -90
                sweepAngle: 360
            }
        }
    }

    Rectangle {
        id: ring
        anchors.fill: parent
        radius: width / 2
        border.width: Math.max(1.0, width * 0.035)
        border.color: sat.hovered ? "#C6CCD1" : "#5b6369"
        gradient: Gradient {
            orientation: Gradient.Vertical
            GradientStop { position: 0.0; color: "#252a2f" }
            GradientStop { position: 0.45; color: "#101315" }
            GradientStop { position: 1.0; color: "#050708" }
        }

        Behavior on border.color {
            ColorAnimation { duration: 160 }
        }
    }

    Rectangle {
        id: inset
        anchors.fill: parent
        anchors.margins: Math.max(2.0, width * 0.075)
        radius: width / 2
        color: "#0b0d0f"
        border.width: 1
        border.color: "#010202"
    }

    Rectangle {
        anchors.fill: inset
        anchors.margins: 1
        radius: width / 2
        gradient: Gradient {
            orientation: Gradient.Vertical
            GradientStop { position: 0.0; color: "#1d2226" }
            GradientStop { position: 0.55; color: "#101316" }
            GradientStop { position: 1.0; color: "#080a0c" }
        }
        opacity: 0.9
    }

    Image {
        anchors.centerIn: parent
        width: Math.round(sat.iconSize * sat.depthScale)
        height: width
        source: sat.entry && sat.entry.icon ? Quickshell.iconPath(sat.entry.icon) : ""
        sourceSize.width: Math.round(width * 2)
        sourceSize.height: Math.round(height * 2)
        fillMode: Image.PreserveAspectFit
        smooth: true
        mipmap: true
    }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        cursorShape: Qt.PointingHandCursor
        onEntered: sat.hovered = true
        onExited: sat.hovered = false
        onClicked: sat.activated()
    }

    Text {
        id: label
        anchors.top: parent.bottom
        anchors.topMargin: 7
        anchors.horizontalCenter: parent.horizontalCenter
        text: sat.entry ? sat.entry.name : ""
        color: "#B8BEC3"
        font.pixelSize: 11
        font.letterSpacing: 0.4
        style: Text.PlainText
        opacity: (sat.hovered || sat.focusBlend > 0.55) ? 1.0 : 0.0
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: 180 } }
    }
}
