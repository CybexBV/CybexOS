#version 440

// A picture with round corners (Windows/WindowPicture.qml). The corner is cut
// here, in the one pass that draws the picture, so nothing square lies under it.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float u_radius;
    vec2 u_size;
} ubuf;

layout(binding = 1) uniform sampler2D source;

float sdRoundedBox(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + vec2(r);
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

void main() {
    vec2 halfSize = ubuf.u_size * 0.5;
    float radius = clamp(ubuf.u_radius, 0.0, min(halfSize.x, halfSize.y));
    float dist = sdRoundedBox(qt_TexCoord0 * ubuf.u_size - halfSize, halfSize, radius);
    float inside = 1.0 - smoothstep(-0.75, 0.25, dist);
    fragColor = texture(source, qt_TexCoord0) * inside * ubuf.qt_Opacity;
}
