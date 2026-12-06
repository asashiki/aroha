// Aroha filter: 暖调胶片 — warm white balance, softened blacks and slightly muted saturation.
//!DESC Aroha-Filter-Warm
//!HOOK MAIN
//!BIND HOOKED

vec4 hook() {
    vec4 c = HOOKED_tex(HOOKED_pos);
    vec3 rgb = clamp(c.rgb, 0.0, 1.0);
    rgb *= vec3(1.04, 1.0, 0.92);
    float l = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
    rgb = mix(vec3(l), rgb, 0.92);
    rgb = 0.035 + rgb * 0.955; // lifted, filmic blacks
    return vec4(clamp(rgb, 0.0, 1.0), c.a);
}
