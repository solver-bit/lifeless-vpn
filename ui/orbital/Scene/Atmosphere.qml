import QtQuick
import QtQuick3D
import "../Materials"

Node {
    id: atmosphere

    property real worldRadius: 50
    property real planetScale: 1.5
    property real glow: 0.7
    property real intensity: 1.0

    // Тонкая атмосферная оболочка: Fresnel-обод по силуэту.
    Model {
        source: "#Sphere"
        scale: Qt.vector3d(atmosphere.planetScale * 1.023,
                           atmosphere.planetScale * 1.023,
                           atmosphere.planetScale * 1.023)
        materials: AtmosphereMaterial {
            uIntensity: atmosphere.intensity
        }
    }

    // Мягкая корона за планетой: аддитивное свечение вокруг лимба.
    Model {
        source: "#Rectangle"
        position: Qt.vector3d(0, 0, -atmosphere.worldRadius * 0.18)
        scale: Qt.vector3d(atmosphere.worldRadius * 3.2 / 100.0,
                           atmosphere.worldRadius * 3.2 / 100.0,
                           1.0)
        materials: CoronaMaterial {
            uIntensity: atmosphere.glow
            uPlanetRatio: 0.625
        }
    }
}
