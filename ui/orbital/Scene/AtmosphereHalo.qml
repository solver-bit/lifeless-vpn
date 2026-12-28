import QtQuick

// Мягкая корона позади планеты: 2D-градиент дешевле 3D-оболочки
// и не зависит от ограничений Unshaded-материалов.
Item {
    id: halo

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

            var r = Math.max(1, halo.planetRadius);
            var cx = halo.centerX;
            var cy = halo.centerY;
            var R = r * 1.34;
            // лёгкий сдвиг к источнику света (верх-лево)
            var lx = cx - R * 0.07;
            var ly = cy - R * 0.09;
            var a = Math.max(0, Math.min(1.4, halo.glow * halo.intensity));

            var g = ctx.createRadialGradient(lx, ly, 0, lx, ly, R);
            g.addColorStop(0.00, "rgba(184,190,195,0)");
            g.addColorStop(0.66, "rgba(184,190,195,0)");
            g.addColorStop(0.715, "rgba(196,203,209," + (0.045 * a) + ")");
            g.addColorStop(0.750, "rgba(168,176,183," + (0.085 * a) + ")");
            g.addColorStop(0.810, "rgba(120,127,134," + (0.040 * a) + ")");
            g.addColorStop(0.900, "rgba(84,90,96," + (0.012 * a) + ")");
            g.addColorStop(1.00, "rgba(64,70,76,0)");

            ctx.fillStyle = g;
            ctx.beginPath();
            ctx.arc(lx, ly, R, 0, Math.PI * 2);
            ctx.fill();
        }
    }
}
