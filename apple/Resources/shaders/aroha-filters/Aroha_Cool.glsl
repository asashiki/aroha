// Aroha filter: 清透冷调 — cooler white balance with a touch of clarity in the mids.
//!DESC Aroha-Filter-Cool
//!HOOK MAIN
//!BIND HOOKED

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    vec3 rgb = clamp(c.rgb, 0.0, 1.0);
    rgb *= vec3(0.95, 1.0, 1.05);
    vec3 s = rgb * rgb * (3.0 - 2.0 * rgb);
    rgb = mix(rgb, s, 0.08);
    return vec4(clamp(rgb, 0.0, 1.0), c.a);
}
