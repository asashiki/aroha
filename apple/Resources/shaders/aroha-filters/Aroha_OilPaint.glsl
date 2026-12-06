// Aroha style filter: 油画 — Kuwahara filter (4 quadrants, radius 4): flattens texture into painted strokes while
// keeping edges. Heavy: 4 × 25 taps per output pixel.
//!DESC Aroha-Style-OilPaint
//!HOOK MAIN
//!BIND HOOKED

#define R 4

vec4 hook() {
    vec3 m[4];
    vec3 v[4];
    for (int k = 0; k < 4; k++) { m[k] = vec3(0.0); v[k] = vec3(0.0); }
    for (int j = 0; j <= R; j++) {
        for (int i = 0; i <= R; i++) {
            vec3 a = HOOKED_texOff(vec2(-i, -j)).rgb; m[0] += a; v[0] += a * a;
            vec3 b = HOOKED_texOff(vec2( i, -j)).rgb; m[1] += b; v[1] += b * b;
            vec3 c = HOOKED_texOff(vec2(-i,  j)).rgb; m[2] += c; v[2] += c * c;
            vec3 d = HOOKED_texOff(vec2( i,  j)).rgb; m[3] += d; v[3] += d * d;
        }
    }
    float n = float((R + 1) * (R + 1));
    float best = 1e9;
    vec3 outc = vec3(0.0);
    for (int k = 0; k < 4; k++) {
        vec3 mean = m[k] / n;
        vec3 var = abs(v[k] / n - mean * mean);
        float s = var.r + var.g + var.b;
        if (s < best) { best = s; outc = mean; }
    }
    return vec4(outc, HOOKED_tex(HOOKED_pos).a);
}
