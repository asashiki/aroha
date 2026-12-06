// Aroha filter: 鲜明 — gentle S-curve contrast plus vibrance (lifts muted colours more than saturated ones).
//!DESC Aroha-Filter-Vivid
//!HOOK MAIN
//!BIND HOOKED

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    vec3 rgb = clamp(c.rgb, 0.0, 1.0);
    // S-curve around mid grey, 12% strength.
    vec3 s = rgb * rgb * (3.0 - 2.0 * rgb);
    rgb = mix(rgb, s, 0.12);
    // Vibrance: more saturation where saturation is low; skin tones barely move.
    float l = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
    float sat = max(max(rgb.r, rgb.g), rgb.b) - min(min(rgb.r, rgb.g), rgb.b);
    rgb = mix(vec3(l), rgb, 1.0 + 0.22 * (1.0 - sat));
    return vec4(clamp(rgb, 0.0, 1.0), c.a);
}
