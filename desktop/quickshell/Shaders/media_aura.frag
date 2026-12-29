#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float u_time;
    float u_dark;
    float u_energy;
} ubuf;

layout(binding = 1) uniform sampler2D u_cover;

vec3 adjustSaturation(vec3 rgb, float sat) {
    float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
    return mix(vec3(luma), rgb, sat);
}

void main() {
    vec2 uv = qt_TexCoord0;
    float t = ubuf.u_time;
    float drift = 0.045 + 0.045 * ubuf.u_energy;

    // Four gentle orbital mesh samples drifting slowly across the 24x24 cover.
    vec2 p1 = vec2(0.28 + cos(t) * drift, 0.32 + sin(t * 0.8) * drift);
    vec2 p2 = vec2(0.72 + sin(t * 0.7 + 1.4) * drift, 0.28 + cos(t * 0.9) * drift);
    vec2 p3 = vec2(0.35 + sin(t * 0.6 + 2.8) * drift, 0.74 + cos(t * 0.7) * drift);
    vec2 p4 = vec2(0.74 + cos(t * 0.5 + 4.1) * drift, 0.68 + sin(t * 0.8 + 1.1) * drift);

    // Subtle silky UV domain warp for soft liquid transitions.
    vec2 warp = vec2(
        sin(uv.y * 3.1 + t) * 0.035 + cos(uv.x * 2.4 - t * 0.7) * 0.025,
        cos(uv.x * 2.9 + t * 0.8) * 0.035 + sin(uv.y * 2.2 + t * 0.6) * 0.025
    ) * (0.4 + 0.6 * ubuf.u_energy);

    vec2 baseUv = clamp(uv + warp, vec2(0.06), vec2(0.94));
    vec3 c0 = texture(u_cover, baseUv).rgb;
    vec3 c1 = texture(u_cover, clamp(p1, vec2(0.08), vec2(0.92))).rgb;
    vec3 c2 = texture(u_cover, clamp(p2, vec2(0.08), vec2(0.92))).rgb;
    vec3 c3 = texture(u_cover, clamp(p3, vec2(0.08), vec2(0.92))).rgb;
    vec3 c4 = texture(u_cover, clamp(p4, vec2(0.08), vec2(0.92))).rgb;

    // Smooth radial weights so the four palette pockets breathe organically.
    float w1 = exp(-dot(uv - p1, uv - p1) * 3.4);
    float w2 = exp(-dot(uv - p2, uv - p2) * 3.4);
    float w3 = exp(-dot(uv - p3, uv - p3) * 3.4);
    float w4 = exp(-dot(uv - p4, uv - p4) * 3.4);
    float wSum = w1 + w2 + w3 + w4 + 0.001;
    vec3 mesh = (c1 * w1 + c2 * w2 + c3 * w3 + c4 * w4) / wSum;

    vec3 color = mix(c0, mesh, 0.58);
    color = adjustSaturation(color, 1.48);

    // Match MediaPopover's calibrated dark/light wash brightness so contrast
    // beneath the scrim stays consistent.
    if (ubuf.u_dark > 0.5) {
        color = clamp(color * 0.64, 0.0, 1.0);
    } else {
        color = clamp(mix(color, vec3(1.0), 0.28), 0.0, 1.0);
    }

    // Subtle slow breathing lift while playing.
    float breath = 1.0 + 0.045 * sin(t * 2.0) * ubuf.u_energy;
    color = clamp(color * breath, 0.0, 1.0);

    fragColor = vec4(color, 1.0) * ubuf.qt_Opacity;
}
