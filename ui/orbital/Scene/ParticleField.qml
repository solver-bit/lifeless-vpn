import QtQuick

Item {
    id: field

    property real clock: 0
    property real centerX: 280
    property real centerY: 558
    property real planetScreenRadius: 126
    property real density: 1.0
    property real baseOpacity: 0.42

    property var seeds: []

    Component.onCompleted: {
        var n = Math.round(22 * Math.max(0.2, density));
        var out = [];
        for (var i = 0; i < n; i++) {
            out.push({
                angle: Math.random() * Math.PI * 2.0,
                radius: 1.06 + Math.random() * 0.62,
                drift: 0.006 + Math.random() * 0.016,
                size: 0.9 + Math.random() * 1.5,
                phase: Math.random() * Math.PI * 2.0,
                twinkle: 0.4 + Math.random() * 1.1,
                depth: Math.random()
            });
        }
        seeds = out;
    }

    Repeater {
        model: field.seeds

        Rectangle {
            required property var modelData

            property real a: modelData.angle + field.clock * modelData.drift
            property real tw: 0.35 + 0.65 * (0.5 + 0.5 * Math.sin(field.clock * modelData.twinkle * 0.55 + modelData.phase))

            width: modelData.size
            height: modelData.size
            radius: width / 2
            color: "#C9D0D5"
            opacity: tw * baseOpacity * (0.45 + 0.55 * modelData.depth)
            x: field.centerX + Math.cos(a) * modelData.radius * field.planetScreenRadius * 1.02 - width / 2
            y: field.centerY + Math.sin(a) * modelData.radius * field.planetScreenRadius * 0.94 - height / 2
        }
    }
}
