import QtQuick

// Тонкий обод по силуэту планеты. Рисуется поверх View3D,
// чтобы подчеркнуть лимб, но не заливать диск.
Item {
    id: rim

    property real centerX: width / 2
    property real centerY: height / 2
    property real planetRadius: 126
    property real glow: 0.72
    property real intensity: 1.0

    onCenterXChanged: canvas.requestPaint()
    onCenterYChanged: canvas.requestPaint()
    onPlanetRadiusChanged: canvas.requestPaint()
    onGlowChanged: canvas.requestPaint()
    onIntensityChanged: canvas.requestPaint()

    Canvas {
        id: canvas
        anchors.fill: parent

        onPaint: {
            var ctx = getContext("2d");
            ctx.reset();

            var r = Math.max(1, rim.planetRadius);
            var cx = rim.centerX;
            var cy = rim.centerY;
            var a = Math.max(0, Math.min(1.2,
                0.55 * rim.intensity * (0.60 + 0.40 * rim.glow)));

            // едва заметное кольцо целиком
            ctx.lineWidth = Math.max(1.0, r * 0.010);
            ctx.strokeStyle = "rgba(202,210,216," + (0.12 * a) + ")";
            ctx.beginPath();
            ctx.arc(cx, cy, r * 1.006, 0, Math.PI * 2);
            ctx.stroke();

            // яркая дуга со стороны света (верх-лево)
            ctx.lineWidth = Math.max(1.3, r * 0.014);
            ctx.strokeStyle = "rgba(232,237,240," + (0.30 * a) + ")";
            ctx.beginPath();
            ctx.arc(cx, cy, r * 1.004, Math.PI * 0.98, Math.PI * 1.82);
            ctx.stroke();
        }
    }
}
