import QtQuick
import QtQuick3D

Item {
    id: scene

    property real planetDiameter: 264
    property real planetDetail: 1.0
    property real planetRotation: 210
    property real atmosphere: 1.0
    property real glow: 0.7

    // смещение композиции в пикселях от центра окна
    property real centerOffsetX: 12
    property real centerOffsetY: 0

    readonly property real camZ: 900
    readonly property real fov: 40
    readonly property real focal: (height / 2.0) / Math.tan(fov * Math.PI / 360.0)

    // радиус планеты в мировых единицах (#Sphere имеет радиус 50)
    readonly property real planetWorldRadius: 50.0 * planetScale
    readonly property real planetScale: planetDiameter * camZ / (100.0 * focal)
    readonly property real planetScreenRadius: planetWorldRadius * focal / camZ

    readonly property real centerScreenX: width / 2.0 + centerOffsetX
    readonly property real centerScreenY: height / 2.0 + centerOffsetY

    View3D {
        anchors.fill: parent
        camera: camera

        environment: SceneEnvironment {
            backgroundMode: SceneEnvironment.Transparent
            clearColor: "#00000000"
            antialiasingMode: SceneEnvironment.MSAA
            antialiasingQuality: SceneEnvironment.Medium
        }

        PerspectiveCamera {
            id: camera
            position: Qt.vector3d(0, 0, scene.camZ)
            fieldOfView: scene.fov
            clipNear: 1
            clipFar: 4000
        }

        Lighting {}

        Node {
            id: world
            // мировое смещение, соответствующее пиксельному centerOffset
            y: -scene.centerOffsetY * scene.camZ / scene.focal
            x: scene.centerOffsetX * scene.camZ / scene.focal

            Planet {
                planetScale: scene.planetScale
                detail: scene.planetDetail
                atmosphere: scene.atmosphere
                rotationSeconds: scene.planetRotation
            }
        }
    }
}
