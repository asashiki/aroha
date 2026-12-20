aroha.filters.add({
  id: "cel",
  title: "赛璐璐",
  note: "简化明暗层次，沿物体边缘轻描轮廓",
  shader: `//!DESC Aroha-Style-Cel
//!HOOK MAIN
//!BIND HOOKED

float arohaLuminance(vec2 pixelOffset) {
    vec2 uv = HOOKED_pos + pixelOffset * HOOKED_pt;
    return dot(HOOKED_tex(uv).rgb, vec3(0.2126, 0.7152, 0.0722));
}

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    vec3 rgb = clamp(c.rgb, 0.0, 1.0);
    float l = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
    // Soften the band boundaries to avoid flicker in gradients and near-black noise.
    float level = l * 6.0;
    float q = (floor(level) + smoothstep(0.36, 0.64, fract(level))) / 6.0;
    float weight = 0.72 * smoothstep(0.0, 0.12, l);
    rgb = clamp(rgb * mix(1.0, q / max(l, 1e-3), weight), 0.0, 1.0);

    // Sobel edges.
    float tl = arohaLuminance(vec2(-1, -1));
    float tc = arohaLuminance(vec2( 0, -1));
    float tr = arohaLuminance(vec2( 1, -1));
    float ml = arohaLuminance(vec2(-1,  0));
    float mr = arohaLuminance(vec2( 1,  0));
    float bl = arohaLuminance(vec2(-1,  1));
    float bc = arohaLuminance(vec2( 0,  1));
    float br = arohaLuminance(vec2( 1,  1));
    float gx = -tl - 2.0 * ml - bl + tr + 2.0 * mr + br;
    float gy = -tl - 2.0 * tc - tr + bl + 2.0 * bc + br;
    // Ink the darker side only. Keep bright reflections and small light sources clear.
    float edge = smoothstep(0.28, 0.98, length(vec2(gx, gy)));
    float shade = smoothstep(-0.03, 0.12, (tc + ml + mr + bc) * 0.25 - l);
    rgb *= 1.0 - 0.46 * edge * shade;
    return vec4(rgb, c.a);
}
`
});

aroha.filters.add({
  id: "oil",
  title: "油画",
  note: "保留边缘，将细节化成笔触。对 GPU 要求较高",
  shader: `//!DESC Aroha-Style-OilPaint
//!HOOK MAIN
//!BIND HOOKED

// Kuwahara filter. Choose the least varied of four overlapping 5x5 quadrants.
vec4 hook() {
    const int radius = 4;
    vec3 m[4];
    vec3 v[4];
    for (int k = 0; k < 4; k++) { m[k] = vec3(0.0); v[k] = vec3(0.0); }
    for (int j = 0; j <= radius; j++) {
        for (int i = 0; i <= radius; i++) {
            vec2 d = vec2(i, j) * HOOKED_pt;
            vec3 a = HOOKED_tex(HOOKED_pos - d).rgb;
            vec3 b = HOOKED_tex(HOOKED_pos + vec2( d.x, -d.y)).rgb;
            vec3 c = HOOKED_tex(HOOKED_pos + vec2(-d.x,  d.y)).rgb;
            vec3 s = HOOKED_tex(HOOKED_pos + d).rgb;
            m[0] += a; v[0] += a * a;
            m[1] += b; v[1] += b * b;
            m[2] += c; v[2] += c * c;
            m[3] += s; v[3] += s * s;
        }
    }
    float n = float((radius + 1) * (radius + 1));
    float best = 1e9;
    vec3 outc = vec3(0.0);
    for (int k = 0; k < 4; k++) {
        vec3 mean = m[k] / n;
        vec3 variance = abs(v[k] / n - mean * mean);
        float score = variance.r + variance.g + variance.b;
        if (score < best) { best = score; outc = mean; }
    }
    return vec4(outc, HOOKED_tex(HOOKED_pos).a);
}
`
});
