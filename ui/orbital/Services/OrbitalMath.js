.pragma library

function deg2rad(d) {
    return d * Math.PI / 180.0;
}

// Мировая точка на эллиптической орбите.
// o: { radius, eccentricity, inclination, node, phase, speed }
// radius задан в радиусах планеты, theta — угол в радианах.
function orbitPoint(o, theta, systemYaw) {
    var ecc = o.eccentricity === undefined ? 0.0 : o.eccentricity;
    var a = o.radius;
    var b = o.radius * (1.0 - ecc);

    var x = a * Math.cos(theta);
    var y = 0.0;
    var z = b * Math.sin(theta);

    var inc = deg2rad(o.inclination === undefined ? 0.0 : o.inclination);
    var ci = Math.cos(inc);
    var si = Math.sin(inc);
    var y1 = y * ci - z * si;
    var z1 = y * si + z * ci;

    var node = deg2rad((o.node === undefined ? 0.0 : o.node) + (systemYaw === undefined ? 0.0 : systemYaw));
    var cn = Math.cos(node);
    var sn = Math.sin(node);
    var x2 = x * cn + z1 * sn;
    var z2 = -x * sn + z1 * cn;

    return { x: x2, y: y1, z: z2 };
}

// Проекция мировой точки в пиксели окна.
// (cx, cy) — экранные координаты мировой точки (0,0,0).
function project(p, camZ, focal, cx, cy) {
    var dz = camZ - p.z;
    if (dz < 1.0)
        dz = 1.0;
    return {
        x: cx + p.x * focal / dz,
        y: cy - p.y * focal / dz,
        depth: dz,
        scale: camZ / dz
    };
}

// Перекрыта ли точка планетой (сфера в начале координат).
function hidden(p, camZ, planetRadius) {
    var dx = p.x;
    var dy = p.y;
    var dz = p.z - camZ;
    var dd = dx * dx + dy * dy + dz * dz;
    if (dd < 1e-6)
        return false;
    var s = -(camZ * dz) / dd;
    if (s <= 0.0 || s >= 1.0)
        return false;
    var qz = camZ + s * dz;
    var qx = s * dx;
    var qy = s * dy;
    return (qx * qx + qy * qy + qz * qz) < planetRadius * planetRadius;
}

// Насколько точка освещена (для яркости линий орбит).
function lightFactor(p) {
    var l = { x: -0.62, y: 0.58, z: 0.53 };
    var len = Math.sqrt(p.x * p.x + p.y * p.y + p.z * p.z) || 1.0;
    return Math.max(0.0, Math.min(1.0, (p.x * l.x + p.y * l.y + p.z * l.z) / len * 0.5 + 0.5));
}
