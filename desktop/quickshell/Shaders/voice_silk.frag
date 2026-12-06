#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 u_primary;
    vec4 u_warm;
    vec2 u_size;
    float u_radius;
    float u_time;
    float u_level;    // 0..1 audio energy
    float u_warmMix;  // 0=listening/accent, 1=AI polish amber-gold
    float u_dark;
} ubuf;

float sdRoundedBox(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + vec2(r);
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

void main() {
    vec2 size = max(ubuf.u_size, vec2(2.0));
    vec2 px = qt_TexCoord0 * size;
    vec2 halfSize = size * 0.5;
    float radius = clamp(ubuf.u_radius, 0.0, min(halfSize.x, halfSize.y));

    float dist = sdRoundedBox(px - halfSize, halfSize, radius);
    float inside = 1.0 - smoothstep(-0.75, 0.5, dist);
    if (inside <= 0.001) {
        fragColor = vec4(0.0);
        return;
    }

    vec2 uv = qt_TexCoord0;
    float t = ubuf.u_time;
    float amp = mix(0.055, 0.24, clamp(ubuf.u_level, 0.0, 1.0));
    // Taper gently at the left and right pill caps.
    float envelope = smoothstep(0.0, 0.18, uv.x) * smoothstep(1.0, 0.82, uv.x);

    // Three layered silky sinusoidal waves rising softly from the bottom edge.
    float yFromBottom = 1.0 - uv.y;
    float w1 = 0.14 + amp * (0.55 + 0.45 * sin(uv.x * 7.2 - t * 2.2)) * envelope;
    float w2 = 0.11 + amp * 0.82 * (0.50 + 0.50 * sin(uv.x * 11.4 + t * 1.7 + 1.1)) * envelope;
    float w3 = 0.08 + amp * 0.65 * (0.50 + 0.50 * sin(uv.x * 16.0 - t * 2.8 + 2.4)) * envelope;

    // Soft glowing ribbons + gentle fill beneath each crest.
    float fill1 = smoothstep(w1 + 0.18, 0.0, yFromBottom) * 0.22;
    float fill2 = smoothstep(w2 + 0.14, 0.0, yFromBottom) * 0.16;
    float line1 = exp(-pow((yFromBottom - w1) / 0.055, 2.0)) * 0.34 * envelope;
    float line2 = exp(-pow((yFromBottom - w2) / 0.045, 2.0)) * 0.24 * envelope;
    float line3 = exp(-pow((yFromBottom - w3) / 0.038, 2.0)) * 0.18 * envelope;

    vec3 baseCol = mix(ubuf.u_primary.rgb, ubuf.u_warm.rgb, clamp(ubuf.u_warmMix, 0.0, 1.0));
    vec3 highlightCol = mix(baseCol, vec3(1.0), 0.45);

    float fillAlpha = (fill1 + fill2) * mix(0.65, 1.0, ubuf.u_dark);
    float crestAlpha = (line1 + line2 + line3) * mix(0.70, 1.0, ubuf.u_dark);

    vec3 outRgb = baseCol * fillAlpha + highlightCol * crestAlpha;
    float outAlpha = clamp((fillAlpha + crestAlpha) * inside, 0.0, 0.68);

    fragColor = vec4(outRgb, outAlpha) * ubuf.qt_Opacity;
}
