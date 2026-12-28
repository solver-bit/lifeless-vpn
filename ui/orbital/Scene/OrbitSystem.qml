import QtQuick
import "../Services/OrbitalMath.js" as OrbitalMath

Canvas {
    id: canvas

    property var orbits: []
    property real systemYaw: 0
    property real focusBlend: 0
    property real camZ: 900
    property real focal: 1483
    property real centerX: 280
    property real centerY: 558
    property real planetRadiusWorld: 50
    property real baseAlpha: 0.5

    antialiasing: true

    onOrbitsChanged: requestPaint()
    onSystemYawChanged: requestPaint()
    onFocusBlendChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    Component.onCompleted: requestPaint()

    onPaint: {
        var ctx = getContext("2d");
        ctx.reset();
        if (!orbits || orbits.length === 0)
            return;

        ctx.lineCap = "round";
        ctx.lineJoin = "round";

        var segments = 176;
        for (var oi = 0; oi < orbits.length; oi++) {
            var o = orbits[oi];
            var scaled = {
                radius: o.radius * planetRadiusWorld,
                eccentricity: o.eccentricity,
                inclination: o.inclination,
                node: o.node
            };
            var prev = null;
            for (var i = 0; i <= segments; i++) {
                var theta = i / segments * Math.PI * 2.0;
                var p = OrbitalMath.orbitPoint(scaled, theta, systemYaw);
                var hid = OrbitalMath.hidden(p, camZ, planetRadiusWorld);
                var q = OrbitalMath.project(p, camZ, focal, centerX, centerY);

                if (prev && !hid && !prev.hid) {
                    var lit = OrbitalMath.lightFactor(p);
                    var depth = Math.max(0.0, Math.min(1.0, p.z / planetRadiusWorld * 0.5 + 0.5));
                    var alpha = baseAlpha * (0.24 + 0.76 * depth) * (0.55 + 0.45 * lit) * (1.0 + 0.7 * focusBlend);
                    alpha = Math.min(alpha, 0.85);
                    ctx.strokeStyle = "rgba(170,178,184," + alpha.toFixed(3) + ")";
                    ctx.lineWidth = 1.0;
                    ctx.beginPath();
                    ctx.moveTo(prev.x, prev.y);
                    ctx.lineTo(q.x, q.y);
                    ctx.stroke();
                }

                prev = { x: q.x, y: q.y, hid: hid };
            }
        }
    }
}
