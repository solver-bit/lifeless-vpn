import QtQuick
import QtQuick3D
import Quickshell

CustomMaterial {
    id: material

    property real uDetail: 1.0
    property real uAtmosphere: 1.0

    // QtQuick3D не открывает qs:@-URL из VFS, поэтому путь к шейдеру
    // собираем как абсолютный file:// от каталога конфига.
    readonly property string shadersDir: "file://" + Quickshell.shellDir + "/Shaders"

    shadingMode: CustomMaterial.Shaded
    fragmentShader: material.shadersDir + "/planet.frag"
}
