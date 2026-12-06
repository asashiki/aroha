// Aroha filter: 黑白 — luminance only with a mild contrast curve.
//!DESC Aroha-Filter-Mono
//!HOOK MAIN
//!BIND HOOKED

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    float l = clamp(dot(c.rgb, vec3(0.2126, 0.7152, 0.0722)), 0.0, 1.0);
    l = mix(l, l * l * (3.0 - 2.0 * l), 0.25);
    return vec4(vec3(l), c.a);
}
