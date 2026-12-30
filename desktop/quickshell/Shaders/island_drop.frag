#version 440

// A window that drips out of the clock's island (IslandDropWindow.qml). The
// island, the neck and the window's shape are distances that melt into one
// another, so there is no line where they meet. The island draws itself, on its
// own surface: this leaves its inside free and covers only its edge, where the
// neck hangs from it.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float u_flip;       // 1: from the bottom edge
    float u_link;       // 1: the neck holds; less: its two ends draw back
    float u_melt;       // how far shapes reach for one another
    vec2 u_size;        // of the surface, in logical pixels
    float u_glow;
    float u_tone;       // 0: the island's colour, 1: the window's
    vec4 u_island;      // left, right, depth, corner
    vec4 u_body;        // left, near, right, far
    vec4 u_drawn;       // what of the window is on the screen, the same way
    vec4 u_neck;        // x at the island, x at the window, half width of its ends and of its middle
    vec4 u_veil;        // how much of the window shows, solid up to, clear from, the shape's radius
    vec3 u_islandInk;
    float u_islandAlpha;
    vec3 u_windowInk;
    float u_shadow;
    vec3 u_rimInk;
    float u_rim;        // its strength
    vec3 u_glowInk;
    float u_rimWidth;
} ubuf;

float box(vec2 p, vec2 a, vec2 b, float r) {
    vec2 h = (b - a) * 0.5;
    r = min(r, min(h.x, h.y));
    vec2 q = abs(p - (a + b) * 0.5) - h + r;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

float melt(float a, float b, float k) {
    k = max(k, 0.001);
    float h = max(k - abs(a - b), 0.0) / k;
    return min(a, b) - h * h * k * 0.25;
}

// Thin in the middle and wide where it is held. Broken, it is two drops that
// go back where they came from.
float neck(vec2 p, float from, float to) {
    float span = max(to - from, 1.0);
    float s = clamp((p.y - from) / span, 0.0, 1.0);
    float link = clamp(ubuf.u_link, 0.001, 1.0);
    float t = (1.0 - abs(2.0 * s - 1.0)) / link;
    float r = ubuf.u_neck.w + (ubuf.u_neck.z - ubuf.u_neck.w) * pow(max(1.0 - t, 0.0), 2.2);
    if (link < 0.995)
        r = t < 1.0 ? r * (1.0 - t * t * t * t) : (1.0 - t) * span * 0.5 * link;
    float side = abs(p.x - mix(ubuf.u_neck.x, ubuf.u_neck.y, s)) - r;
    return max(side, max(from - p.y, p.y - to));
}

void main() {
    vec2 p = qt_TexCoord0 * ubuf.u_size;
    if (ubuf.u_flip > 0.5)
        p.y = ubuf.u_size.y - p.y;

    vec2 near = ubuf.u_body.xy, far = ubuf.u_body.zw;
    float island = box(p, vec2(ubuf.u_island.x, -200.0), vec2(ubuf.u_island.y, ubuf.u_island.z), ubuf.u_island.w);
    float window = box(p, near, far, ubuf.u_veil.w);
    float d = island;
    if (ubuf.u_link > 0.01)
        d = melt(d, neck(p, ubuf.u_island.z - 8.0, near.y + 8.0), ubuf.u_melt);
    d = melt(d, window, ubuf.u_melt);

    // Pixels, whatever the scale of the screen and the slope of what melted.
    float slope = max(length(vec2(dFdx(d), dFdy(d))), 0.0001);
    float pixel = max(length(vec2(dFdx(p.x), dFdy(p.x))), 0.0001);
    float cover = clamp(0.5 - d / slope, 0.0, 1.0);
    // What the island draws itself, but for the last pixels of its edge.
    float outside = clamp((island + 1.5) / pixel + 0.5, 0.0, 1.0);

    float mine = clamp(0.5 + (island - window) / 46.0, 0.0, 1.0) * ubuf.u_tone;
    vec3 ink = mix(ubuf.u_islandInk, ubuf.u_windowInk, mine);
    float solid = mix(ubuf.u_islandAlpha, 1.0, mine);

    float inner = -d / slope * pixel;   // how deep inside, in logical pixels
    float rim = 1.0 - smoothstep(ubuf.u_rimWidth, ubuf.u_rimWidth + pixel, inner);
    vec2 middle = vec2(mix(ubuf.u_neck.x, ubuf.u_neck.y, 0.5), (ubuf.u_island.z + near.y) * 0.5);
    vec2 away = (p - middle) / vec2(90.0, max(26.0, (near.y - ubuf.u_island.z) * 0.4));
    ink = mix(ink, ubuf.u_rimInk, rim * ubuf.u_rim);
    ink += ubuf.u_glowInk * rim * exp(-dot(away, away)) * ubuf.u_glow * 0.75;

    // The real window, through the middle of its shape and only where it is.
    vec2 edge = min(p - ubuf.u_drawn.xy, ubuf.u_drawn.zw - p);
    float there = min(edge.x, edge.y), band = ubuf.u_veil.z - ubuf.u_veil.y;
    float clear = band > 0.01 ? smoothstep(ubuf.u_veil.y, ubuf.u_veil.z, -window) * smoothstep(0.0, band, there)
        : step(0.0, min(-window, there));
    float alpha = cover * solid * (1.0 - clear * ubuf.u_veil.x);

    // Hyprland's own shadow (looknfeel.lua), until the window has that again.
    float under = box(p - vec2(0.0, ubuf.u_flip > 0.5 ? -8.0 : 8.0), near, far, ubuf.u_veil.w);
    float fall = clamp(1.0 - under / 36.0, 0.0, 1.0);
    float shade = ubuf.u_shadow * fall * fall * fall * (1.0 - cover);

    alpha *= outside;
    shade *= outside;
    fragColor = vec4(ink * alpha, alpha + shade * (1.0 - alpha)) * ubuf.qt_Opacity;
}
