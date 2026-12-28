VARYING vec2 vUV;

void MAIN()
{
    vec2 p = vUV - vec2(0.5);
    float r = length(p) * 2.0;

    float inner = max(uPlanetRatio, 0.001);
    float d = max(r - inner, 0.0) / max(1.0 - inner, 0.001);

    float glow = exp(-d * 4.2) * 0.70 + exp(-d * 15.0) * 0.55;
    glow *= smoothstep(1.0, 0.70, r);

    vec2 dir = normalize(p + vec2(0.0001, 0.0001));
    float bias = clamp(dot(dir, uLightDir) * 0.5 + 0.5, 0.0, 1.0);
    glow *= mix(0.14, 1.0, pow(bias, 2.1));

    FRAGCOLOR = vec4(uColor, clamp(glow * uIntensity, 0.0, 1.0));
}
