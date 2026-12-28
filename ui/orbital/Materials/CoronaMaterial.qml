import QtQuick
import QtQuick3D

CustomMaterial {
    id: material

    property real uIntensity: 0.8
    property real uPlanetRatio: 0.66
    property vector2d uLightDir: Qt.vector2d(-0.62, -0.55)
    property vector3d uColor: Qt.vector3d(0.66, 0.70, 0.74)

    shadingMode: CustomMaterial.Unshaded
    vertexShader: Qt.resolvedUrl("../Shaders/corona.vert")
    fragmentShader: Qt.resolvedUrl("../Shaders/corona.frag")

    sourceBlend: CustomMaterial.SrcAlpha
    destinationBlend: CustomMaterial.One
}
