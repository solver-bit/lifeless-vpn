// Обсидиановая планета: процедурный рельеф, крупные кратеры, прожилки.
// Режим Shaded: Qt даёт свет, мы управляем альбедо/шероховатостью и нормалью.
// Кастомный vertexShader намеренно не используется — в Qt 6.12 он ломает
// рендер Unshaded-материалов, а bump можно посчитать прямо во фрагменте.

float hash13(vec3 p)
{
    p = fract(p * 0.1031);
    p += dot(p, p.zyx + 31.32);
    return fract((p.x + p.y) * p.z);
}

float vnoise(vec3 p)
{
    vec3 i = floor(p);
    vec3 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);

    float n000 = hash13(i + vec3(0.0, 0.0, 0.0));
    float n100 = hash13(i + vec3(1.0, 0.0, 0.0));
    float n010 = hash13(i + vec3(0.0, 1.0, 0.0));
    float n110 = hash13(i + vec3(1.0, 1.0, 0.0));
    float n001 = hash13(i + vec3(0.0, 0.0, 1.0));
    float n101 = hash13(i + vec3(1.0, 0.0, 1.0));
    float n011 = hash13(i + vec3(0.0, 1.0, 1.0));
    float n111 = hash13(i + vec3(1.0, 1.0, 1.0));

    float nx00 = mix(n000, n100, f.x);
    float nx10 = mix(n010, n110, f.x);
    float nx01 = mix(n001, n101, f.x);
    float nx11 = mix(n011, n111, f.x);
    float nxy0 = mix(nx00, nx10, f.y);
    float nxy1 = mix(nx01, nx11, f.y);
    return mix(nxy0, nxy1, f.z);
}

float fbm(vec3 p)
{
    float s = 0.0;
    float a = 0.5;
    mat3 r = mat3(0.00, 0.80, 0.60,
                 -0.80, 0.36, -0.48,
                 -0.60, -0.48, 0.64);
    for (int i = 0; i < 4; i++) {
        s += a * vnoise(p);
        p = r * p * 2.03 + vec3(1.7, 3.1, 0.9);
        a *= 0.5;
    }
    return s * 1.0667;
}

float craterField(vec3 p, float scale, float seed)
{
    vec3 q = p * scale + vec3(seed, seed * 0.7, seed * 1.3);
    vec3 cell = floor(q);
    float best = 9.0;
    float bestRand = 0.0;

    for (int z = 0; z <= 1; z++) {
        for (int y = 0; y <= 1; y++) {
            for (int x = 0; x <= 1; x++) {
                vec3 o = vec3(float(x), float(y), float(z));
                float r1 = hash13(cell + o);
                float r2 = hash13(cell + o + vec3(11.3, 5.9, 27.1));
                float r3 = hash13(cell + o + vec3(31.7, 19.3, 7.7));
                vec3 c = cell + o + vec3(r1, r2, r3);
                float dist = length(q - c);
                if (dist < best) {
                    best = dist;
                    bestRand = r1;
                }
            }
        }
    }

    float radius = 0.24 + 0.46 * bestRand;
    float t = best / radius;
    if (t > 1.35)
        return 0.0;

    float bowl = 1.0 - smoothstep(0.0, 1.0, min(t, 1.0));
    float rimT = (t - 1.0) * 4.0;
    float rim = exp(-rimT * rimT);
    return -0.80 * bowl * bowl + 0.45 * rim;
}

float surfaceHeight(vec3 d)
{
    float h = 0.0;
    h += 0.50 * (fbm(d * 1.15 + vec3(5.0, 2.0, 9.0)) - 0.5);
    h += 0.15 * (fbm(d * 2.35 + vec3(13.0, 7.0, 3.0)) - 0.5);

    float rn = fbm(d * 1.90 + vec3(21.0, 4.0, 17.0));
    float ridged = 1.0 - abs(2.0 * rn - 1.0);
    h += 0.050 * ridged * ridged;

    h += 0.020 * craterField(d, 2.9, 1.7);
    h += 0.008 * craterField(d, 6.2, 6.3);

    return h;
}

void MAIN()
{
    vec3 wp = VAR_WORLD_POSITION;
    vec3 d = normalize(wp);
    vec3 N = normalize(NORMAL);

    vec3 up = abs(d.y) > 0.95 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
    vec3 t = normalize(cross(up, d));
    vec3 b = cross(d, t);

    float e = 0.0080;
    float h0 = surfaceHeight(d);
    float h1 = surfaceHeight(normalize(d + t * e));
    float h2 = surfaceHeight(normalize(d + b * e));

    float bump = 0.32;
    vec3 grad = ((h1 - h0) / e) * t + ((h2 - h0) / e) * b;
    NORMAL = normalize(N - grad * bump);

    float hN = clamp(h0 * 0.75 + 0.50, 0.0, 1.0);
    float grain = fbm(d * 3.4 + vec3(3.0, 8.0, 1.0));
    float marbling = smoothstep(0.44, 0.76, fbm(d * 2.1 + vec3(31.0, 11.0, 7.0)));

    vec3 deepRock = vec3(0.004, 0.005, 0.006);
    vec3 litRock = vec3(0.032, 0.035, 0.041);
    vec3 albedo = mix(deepRock, litRock, hN * 0.85);
    albedo = mix(albedo, litRock * 0.55, marbling * 0.35);
    albedo *= 0.90 + 0.14 * grain;

    BASE_COLOR = vec4(albedo, 1.0);
    ROUGHNESS = clamp(0.42 + 0.22 * (1.0 - hN) + 0.08 * (grain - 0.5), 0.34, 0.74);
    METALNESS = clamp(0.10 + 0.12 * marbling, 0.0, 0.24);

    // Кромка: холодный ободок по силуэту. Пишем в BASE_COLOR,
    // потому что EMISSIVE в кастомном Shaded-материале недоступен.
    vec3 V = normalize(CAMERA_POSITION - wp);
    float ndv = clamp(dot(N, V), 0.0, 1.0);
    float fres = pow(1.0 - ndv, 3.4);
    float lightSide = clamp(dot(N, normalize(vec3(-0.58, 0.52, 0.62))) * 0.5 + 0.5, 0.0, 1.0);
    BASE_COLOR.rgb += vec3(0.12, 0.135, 0.15) * fres * (0.20 + 0.80 * lightSide) * uAtmosphere;
}
