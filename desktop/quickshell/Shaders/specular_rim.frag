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

// Signed distance to a rounded rectangle centered at the origin, matching
// QtQuick.Rectangle's exact circular corner curve to sub-pixel precision.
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
    float inside = 1.0 - smoothstep(-0.75, 0.5, dist);
    if (inside <= 0.001) {
        fragColor = vec4(0.0);
        return;
    }

    // Crisp 1.35 px full-perimeter glass chamfer + soft 9 px inner bevel.
    float rimBand = (1.0 - smoothstep(0.0, 1.35, -dist)) * inside;
    float innerBevel = (1.0 - smoothstep(0.0, 9.0, -dist)) * inside;

    // Overhead studio catch along the top edge + subtle grounded bottom catch.
    float topMask = smoothstep(0.36, 0.0, qt_TexCoord0.y);
    float bottomMask = smoothstep(0.72, 1.0, qt_TexCoord0.y);
    float edgeFadeX = smoothstep(0.0, 0.14, qt_TexCoord0.x) * smoothstep(1.0, 0.86, qt_TexCoord0.x);
    float baseRim = rimBand * mix(0.09, 0.13, ubuf.u_dark);
    float topCatch = rimBand * topMask * (0.55 + 0.45 * edgeFadeX) * 0.24;
    float topSheen = innerBevel * topMask * 0.055;
    float bottomBounce = rimBand * bottomMask * edgeFadeX * 0.09;

    // Pointer-reactive iridescent prism reflection gliding along the chamfer.
    float pointerDist = length(px - ubuf.u_pointer);
    float tightGlint = exp(-pointerDist * pointerDist / (88.0 * 88.0));
    float wideGlint = exp(-pointerDist * pointerDist / (220.0 * 220.0));
    float pointerRim = rimBand * (tightGlint * 0.92 + wideGlint * 0.36) * ubuf.u_hover;
    float pointerBevel = innerBevel * wideGlint * 0.16 * ubuf.u_hover;

    vec3 coolWhite = mix(vec3(1.0, 1.0, 1.0), vec3(0.92, 0.96, 1.0), ubuf.u_dark);
    vec3 prismAccent = mix(coolWhite, ubuf.u_accent.rgb, 0.42);
    vec3 rimTint = mix(coolWhite, prismAccent, clamp(tightGlint * ubuf.u_hover * 0.85 + bottomMask * 0.35, 0.0, 1.0));

    float modeScale = mix(0.72, 1.0, ubuf.u_dark);
    float rimAlpha = (baseRim + topCatch + topSheen + bottomBounce + pointerRim * 0.46 + pointerBevel * 0.24)
        * ubuf.u_rimStrength * modeScale;

    // Subtle static frosted optical micro-grain inside the glass surface.
    float grainSample = hash12(floor(px) + vec2(17.3, 41.7));
    float grainCentered = grainSample - 0.5;
    float grainAlpha = abs(grainCentered) * mix(0.012, 0.020, ubuf.u_dark) * ubuf.u_grainStrength * inside;
    vec3 grainColor = grainCentered > 0.0 ? vec3(1.0) : vec3(0.0);

    vec3 outRgb = rimTint * rimAlpha + grainColor * grainAlpha;
    float outAlpha = clamp(rimAlpha + grainAlpha, 0.0, 1.0);

    fragColor = vec4(outRgb, outAlpha) * ubuf.qt_Opacity;
}
