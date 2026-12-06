#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 u_accent;
    vec2 u_size;
    vec2 u_pointer;
    float u_radius;
    float u_hover;
    float u_dark;
    float u_rimStrength;
    float u_grainStrength;
} ubuf;

// Signed distance to a rounded rectangle centered at the origin.
float sdRoundedBox(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + vec2(r);
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

// Fast spatial micro-grain hash (static per pixel, 0 fps at rest).
float hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

void main() {
    vec2 size = max(ubuf.u_size, vec2(2.0));
    vec2 px = qt_TexCoord0 * size;
    vec2 halfSize = size * 0.5;
    float radius = clamp(ubuf.u_radius, 0.0, min(halfSize.x, halfSize.y));

    float dist = sdRoundedBox(px - halfSize, halfSize, radius);
    // Strict rounded-rectangle clip (anti-aliased 1 px edge).
    float inside = 1.0 - smoothstep(-0.75, 0.5, dist);
    if (inside <= 0.001) {
        fragColor = vec4(0.0);
        return;
    }

    // 1.5 px inner chamfered rim mask along the perimeter.
    float rimBand = (1.0 - smoothstep(0.0, 1.65, -dist)) * inside;
    // Softer inner bevel falloff extending ~7 px inward from the edge.
    float innerSheen = (1.0 - smoothstep(0.0, 7.5, -dist)) * inside;

    // Subtle overhead prism catch along the top edge, fading toward corners.
    float topMask = smoothstep(0.32, 0.0, qt_TexCoord0.y);
    float edgeFadeX = smoothstep(0.0, 0.16, qt_TexCoord0.x) * smoothstep(1.0, 0.84, qt_TexCoord0.x);
    float topCatch = rimBand * topMask * (0.45 + 0.55 * edgeFadeX);

    // Pointer-reactive specular reflection along the rim and near-edge bevel.
    float pointerDist = length(px - ubuf.u_pointer);
    float tightGlint = exp(-pointerDist * pointerDist / (92.0 * 92.0));
    float wideGlint = exp(-pointerDist * pointerDist / (210.0 * 210.0));
    float pointerRim = rimBand * (tightGlint * 0.85 + wideGlint * 0.35) * ubuf.u_hover;
    float pointerBevel = innerSheen * wideGlint * 0.14 * ubuf.u_hover;

    // Gentle light-vs-dark calibration: warm alabaster gleam in dark mode,
    // crisp ivory highlight in light mode.
    vec3 whiteGleam = mix(vec3(1.0, 1.0, 1.0), vec3(0.98, 0.97, 0.94), ubuf.u_dark);
    vec3 rimTint = mix(whiteGleam, mix(whiteGleam, ubuf.u_accent.rgb, 0.32), tightGlint * ubuf.u_hover);

    float darkScale = mix(0.68, 1.0, ubuf.u_dark);
    float rimAlpha = (topCatch * 0.14 + pointerRim * 0.42 + pointerBevel * 0.24)
        * ubuf.u_rimStrength * darkScale;

    // Barely-there optical frosted film micro-grain inside the surface.
    float grainSample = hash12(floor(px) + vec2(17.3, 41.7));
    float grainCentered = grainSample - 0.5;
    float grainAlpha = abs(grainCentered) * mix(0.014, 0.024, ubuf.u_dark) * ubuf.u_grainStrength * inside;
    vec3 grainColor = grainCentered > 0.0 ? vec3(1.0) : vec3(0.0);

    vec3 outRgb = rimTint * rimAlpha + grainColor * grainAlpha;
    float outAlpha = clamp(rimAlpha + grainAlpha, 0.0, 1.0);

    fragColor = vec4(outRgb, outAlpha) * ubuf.qt_Opacity;
}
