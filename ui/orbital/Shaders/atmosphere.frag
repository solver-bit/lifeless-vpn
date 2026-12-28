VARYING vec3 vN;
VARYING vec3 vW;

void MAIN()
{
    vec3 N = normalize(vN);
    vec3 V = normalize(CAMERA_POSITION - vW);
    vec3 L = normalize(vec3(-0.58, 0.52, 0.62));

    float ndv = clamp(dot(N, V), 0.0, 1.0);
    float fres = pow(1.0 - ndv, 3.6);
    float lit = clamp(dot(N, L) * 0.5 + 0.5, 0.0, 1.0);

    float a = fres * (0.08 + 0.92 * pow(lit, 2.4)) * uIntensity;
    FRAGCOLOR = vec4(uColor, clamp(a, 0.0, 1.0));
}
