#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 u_accent;
    vec2 u_size;
    float u_pointerX;  // logical px along the bar width
    float u_hover;     // 0..1 smooth pointer presence over bar
    float u_radius;    // >0 when floating, 0 when edge-attached
    float u_bottomBar; // 0=top bar, 1=bottom bar
    float u_dark;      // 1=dark bar foreground, 0=light bar foreground
    float u_edgeInset; // >0 for Hug bar so horizon tapers clear of curved ears
} ubuf;

float sdRoundedBox(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + vec2(r);
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

// Liquid-glass optical sheen for the menubar: overhead frosted volume,
// crisp 1 px specular horizon edge, subtle centre optical shimmer, and a
// pointer-tracking prism glint along the glass rim (0 fps at rest).
void main() {
    vec2 size = max(ubuf.u_size, vec2(2.0));
    vec2 px = qt_TexCoord0 * size;
    vec2 halfSize = size * 0.5;
    float radius = clamp(ubuf.u_radius, 0.0, min(halfSize.x, halfSize.y));

    float inside = 1.0;
    float floatingRim = 0.0;
    if (radius > 0.5) {
        float dist = sdRoundedBox(px - halfSize, halfSize, radius);
        inside = 1.0 - smoothstep(-0.75, 0.5, dist);
        if (inside <= 0.001) {
            fragColor = vec4(0.0);
            return;
        }
        floatingRim = (1.0 - smoothstep(0.0, 1.35, -dist)) * inside;
    }

    // Distance from the screen-facing top and content-facing inner edge.
    float yFromTop = px.y;
    float yFromBottom = size.y - px.y;
    float innerEdgeDist = mix(yFromBottom, yFromTop, ubuf.u_bottomBar);
    float outerEdgeDist = mix(yFromTop, yFromBottom, ubuf.u_bottomBar);

    // 1 px luminous glass horizon line facing the desktop + soft top volume.
    // On a Hug bar, taper the horizon clear of the curved corner ears so no
    // horizontal seam cuts across the concave corners.
    float hugFade = ubuf.u_edgeInset > 0.5
        ? smoothstep(ubuf.u_edgeInset - 1.0, ubuf.u_edgeInset + 10.0, px.x)
            * smoothstep(size.x - ubuf.u_edgeInset + 1.0, size.x - ubuf.u_edgeInset - 10.0, px.x)
        : 1.0;
    float horizonLine = (1.0 - smoothstep(0.0, 1.35, innerEdgeDist)) * hugFade;
    float topVolume = smoothstep(size.y * 0.55, 0.0, outerEdgeDist);
    float innerCaustic = exp(-innerEdgeDist * innerEdgeDist / (8.5 * 8.5));

    // Gentle optical shimmer centred under the clock / live-activity island.
    float centerDelta = (qt_TexCoord0.x - 0.5) * 2.0;
    float centerPool = exp(-centerDelta * centerDelta * 14.0);

    // Pointer-following specular glint along the horizon edge and glass body.
    float dx = px.x - ubuf.u_pointerX;
    float tightCursor = exp(-(dx * dx) / (96.0 * 96.0)) * ubuf.u_hover;
    float wideCursor = exp(-(dx * dx) / (240.0 * 240.0)) * ubuf.u_hover;

    vec3 studioWhite = mix(vec3(1.0, 1.0, 1.0), vec3(0.92, 0.97, 1.0), ubuf.u_dark);
    vec3 accentTint = mix(studioWhite, ubuf.u_accent.rgb, 0.62);

    float modeScale = mix(0.68, 1.0, ubuf.u_dark);
    float volumeAlpha = topVolume * mix(0.09, 0.048, ubuf.u_dark);
    float rimBase = max(horizonLine * mix(0.14, 0.17, ubuf.u_dark),
        floatingRim * mix(0.14, 0.18, ubuf.u_dark));
    float centerGlow = (horizonLine * 0.16 + innerCaustic * 0.045) * centerPool * modeScale;
    float cursorGlow = (horizonLine * tightCursor * 0.42 + innerCaustic * wideCursor * 0.11
        + floatingRim * tightCursor * 0.30) * modeScale;

    vec3 rgb = studioWhite * (volumeAlpha + rimBase)
        + accentTint * centerGlow
        + mix(studioWhite, accentTint, 0.55) * cursorGlow;
    float alpha = clamp((volumeAlpha + rimBase + centerGlow + cursorGlow) * inside, 0.0, 0.72);

    fragColor = vec4(rgb, alpha) * ubuf.qt_Opacity;
}
