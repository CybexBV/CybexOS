#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 u_accent;
    vec2 u_size;
    float u_radius;
    float u_focusX;    // normalized 0..1 across dock card width
    float u_intensity; // 0..1 smooth hover strength
    float u_dark;
    float u_hasIcon;
} ubuf;

layout(binding = 1) uniform sampler2D u_icon;

float sdRoundedBox(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + vec2(r);
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

void main() {
    if (ubuf.u_intensity <= 0.001) {
        fragColor = vec4(0.0);
        return;
    }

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

    // Sample a 5x5 grid of the hovered app icon to pick its dominant vibrant hue.
    vec3 weightedColor = vec3(0.0);
    float weightSum = 0.0;
    if (ubuf.u_hasIcon > 0.5) {
        for (int iy = 0; iy < 5; ++iy) {
            for (int ix = 0; ix < 5; ++ix) {
                vec2 suv = (vec2(float(ix), float(iy)) + 0.5) / 5.0;
                vec4 s = texture(u_icon, suv);
                float a = s.a;
                if (a > 0.15) {
                    vec3 rgb = s.rgb / max(a, 0.001);
                    float maxC = max(rgb.r, max(rgb.g, rgb.b));
                    float minC = min(rgb.r, min(rgb.g, rgb.b));
                    float sat = maxC - minC;
                    // Prefer colourful pixels; monochrome icons gracefully fall back below.
                    float w = a * (0.08 + sat * sat * 3.5);
                    weightedColor += rgb * w;
                    weightSum += w;
                }
            }
        }
    }

    vec3 sampled = weightSum > 0.01 ? (weightedColor / weightSum) : ubuf.u_accent.rgb;
    float sMax = max(sampled.r, max(sampled.g, sampled.b));
    float sMin = min(sampled.r, min(sampled.g, sampled.b));
    float chroma = sMax - sMin;
    vec3 causticColor = mix(ubuf.u_accent.rgb, sampled, smoothstep(0.06, 0.26, chroma));
    // Lift luminance slightly so deep blues/purples still glow softly on dark glass.
    causticColor = clamp(mix(causticColor, vec3(1.0), 0.18), 0.0, 1.0);

    // Caustic pool resting on the dock floor directly beneath the hovered icon.
    float focusPxX = ubuf.u_focusX * size.x;
    vec2 poolDelta = vec2((px.x - focusPxX) / 54.0, (px.y - size.y) / 34.0);
    float pool = exp(-dot(poolDelta, poolDelta));

    // Tight optical refraction highlight along the bottom chamfered edge.
    float bottomRim = (1.0 - smoothstep(0.0, 2.2, -dist)) * smoothstep(0.55, 1.0, qt_TexCoord0.y);
    float rimFocus = exp(-pow((px.x - focusPxX) / 34.0, 2.0));
    float causticRim = bottomRim * rimFocus;

    float modeScale = mix(0.62, 1.0, ubuf.u_dark);
    float poolAlpha = pool * 0.26 * ubuf.u_intensity * modeScale * inside;
    float rimAlpha = causticRim * 0.52 * ubuf.u_intensity * modeScale * inside;

    vec3 rimRgb = mix(causticColor, vec3(1.0), 0.42);
    vec3 outRgb = causticColor * poolAlpha + rimRgb * rimAlpha;
    float outAlpha = clamp(poolAlpha + rimAlpha, 0.0, 0.72);

    fragColor = vec4(outRgb, outAlpha) * ubuf.qt_Opacity;
}
