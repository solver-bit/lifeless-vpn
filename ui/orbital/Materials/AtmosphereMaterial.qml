import QtQuick
import QtQuick3D

CustomMaterial {
    id: material

    property real uIntensity: 1.0
    property vector3d uColor: Qt.vector3d(0.62, 0.67, 0.72)

    shadingMode: CustomMaterial.Unshaded
    vertexShader: Qt.resolvedUrl("../Shaders/atmosphere.vert")
    fragmentShader: Qt.resolvedUrl("../Shaders/atmosphere.frag")

    sourceBlend: CustomMaterial.SrcAlpha
    destinationBlend: CustomMaterial.One
}
