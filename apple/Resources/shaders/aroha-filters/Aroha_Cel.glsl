// Aroha style filter: 赛璐璐 — posterized shading with darkened Sobel edges, a flat cel-animation look.
//!DESC Aroha-Style-Cel
//!HOOK MAIN
//!BIND HOOKED

float luma(vec2 o) { return dot(HOOKED_texOff(o).rgb, vec3(0.2126, 0.7152, 0.0722)); }

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    vec3 rgb = clamp(c.rgb, 0.0, 1.0);
    float l = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
    // Quantize brightness to 5 bands, keep hue.
    float q = (floor(l * 5.0) + 0.5) / 5.0;
    rgb = clamp(rgb * (q / max(l, 1e-3)), 0.0, 1.0);
    float gx = -luma(vec2(-1,-1)) - 2.0*luma(vec2(-1,0)) - luma(vec2(-1,1)) + luma(vec2(1,-1)) + 2.0*luma(vec2(1,0)) + luma(vec2(1,1));
    float gy = -luma(vec2(-1,-1)) - 2.0*luma(vec2(0,-1)) - luma(vec2(1,-1)) + luma(vec2(-1,1)) + 2.0*luma(vec2(0,1)) + luma(vec2(1,1));
    float e = smoothstep(0.25, 0.6, length(vec2(gx, gy)));
    rgb *= 1.0 - 0.85 * e;
    return vec4(rgb, c.a);
}
