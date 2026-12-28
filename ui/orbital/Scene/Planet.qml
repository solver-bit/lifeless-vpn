import QtQuick
import QtQuick3D
import "../Materials"

Model {
    id: planet

    property real planetScale: 1.5
    property real detail: 1.0
    property real atmosphere: 1.0
    property real rotationSeconds: 210

    source: "#Sphere"
    scale: Qt.vector3d(planetScale, planetScale, planetScale)

    materials: PlanetMaterial {
        uDetail: planet.detail
        uAtmosphere: planet.atmosphere
    }

    // Вращение считаем по реальному времени в 30 Гц, чтобы не держать
    // постоянный рендер на 60 fps. Скорость берётся из настроек на лету.
    property real spin: 0
    property double spinEpoch: Date.now()

    eulerRotation.y: spin

    Timer {
        interval: 33
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: {
            var degPerSec = 360.0 / Math.max(20.0, planet.rotationSeconds);
            planet.spin = ((Date.now() - planet.spinEpoch) / 1000.0 * degPerSec) % 360.0;
        }
    }
}
