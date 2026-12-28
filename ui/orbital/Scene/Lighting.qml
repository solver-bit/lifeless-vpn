import QtQuick
import QtQuick3D

Node {
    id: lighting

    property real brightness: 1.55

    // Направление света подобрано под верхне-левый блик атмосферы.
    DirectionalLight {
        eulerRotation: Qt.vector3d(-26, -38, 0)
        brightness: lighting.brightness
        color: "#eef3f6"
        ambientColor: Qt.rgba(0.10, 0.12, 0.14, 1.0)
        castsShadow: false
    }
}
