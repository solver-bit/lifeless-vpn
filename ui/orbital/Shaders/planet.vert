VARYING vec3 vDir;
VARYING vec3 vT;
VARYING vec3 vB;
VARYING vec3 vW0;
VARYING vec3 vW1;
VARYING vec3 vW2;
VARYING vec3 vPos;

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

float fbm2(vec3 p)
{
    float s = 0.0;
    s += 0.55 * vnoise(p);
    s += 0.28 * vnoise(p * 2.07 + vec3(3.1, 7.7, 1.3));
    s += 0.14 * vnoise(p * 4.13 + vec3(9.2, 2.4, 5.6));
    return s;
}

void MAIN()
{
    vec3 d = normalize(VERTEX);

    float h = 0.62 * (fbm2(d * 2.1 + vec3(3.0, 1.0, 7.0)) - 0.5)
            + 0.38 * (fbm2(d * 5.4 + vec3(8.0, 4.0, 2.0)) - 0.5);

    VERTEX = d * (1.0 + h * 0.018);

    vec3 up = abs(d.y) > 0.95 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
    vec3 t = normalize(cross(up, d));
    vec3 b = cross(d, t);

    vDir = d;
    vT = t;
    vB = b;

    mat3 m = mat3(MODEL_MATRIX);
    vW0 = m[0];
    vW1 = m[1];
    vW2 = m[2];

    vPos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
