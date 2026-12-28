import QtQuick
import "."

Item {
    id: root

    property var values: []
    property color stroke: Theme.accent
    property real fillOpacity: 0.10

    implicitHeight: 54

    onValuesChanged: canvas.requestPaint()
    onWidthChanged: canvas.requestPaint()
    onHeightChanged: canvas.requestPaint()

    Canvas {
        id: canvas
        anchors.fill: parent
        opacity: root.enabled ? 1.0 : 0.45

        Connections {
            target: root
            function onStrokeChanged() { canvas.requestPaint() }
        }

        onPaint: {
            let ctx = getContext("2d");
            ctx.reset();

            let vals = root.values || [];
            if (vals.length < 2) return;

            let w = width;
            let h = height;
            let pad = 3;
            let maxV = 0.0001;
            for (let i = 0; i < vals.length; i++) maxV = Math.max(maxV, vals[i]);

            function px(i) { return pad + (w - pad * 2) * i / (vals.length - 1); }
            function py(v) { return h - pad - (h - pad * 2) * (v / maxV); }

            // faint horizontal grid
            ctx.lineWidth = 1;
            for (let g = 1; g <= 3; g++) {
                let y = h * g / 4;
                ctx.strokeStyle = Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.035);
                ctx.beginPath();
                ctx.moveTo(0, y);
                ctx.lineTo(w, y);
                ctx.stroke();
            }

            // fill
            let grad = ctx.createLinearGradient(0, 0, 0, h);
            grad.addColorStop(0, Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.16));
            grad.addColorStop(1, Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.00));
            ctx.fillStyle = grad;
            ctx.beginPath();
            ctx.moveTo(px(0), h);
            for (let i = 0; i < vals.length; i++) ctx.lineTo(px(i), py(vals[i]));
            ctx.lineTo(px(vals.length - 1), h);
            ctx.closePath();
            ctx.fill();

            // line
            ctx.strokeStyle = Qt.rgba(Theme.text.r, Theme.text.g, Theme.text.b, 0.86);
            ctx.lineWidth = 1.4;
            ctx.lineJoin = "round";
            ctx.lineCap = "round";
            ctx.beginPath();
            ctx.moveTo(px(0), py(vals[0]));
            for (let i = 1; i < vals.length; i++) {
                let x0 = px(i - 1);
                let y0 = py(vals[i - 1]);
                let x1 = px(i);
                let y1 = py(vals[i]);
                let mx = (x0 + x1) / 2;
                ctx.bezierCurveTo(mx, y0, mx, y1, x1, y1);
            }
            ctx.stroke();

            // last dot
            let lx = px(vals.length - 1);
            let ly = py(vals[vals.length - 1]);
            ctx.fillStyle = Theme.text;
            ctx.beginPath();
            ctx.arc(lx, ly, 2, 0, Math.PI * 2);
            ctx.fill();
        }
    }
}
