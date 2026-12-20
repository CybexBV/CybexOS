#version 440
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 u_size;
    float u_time;
    float u_level;
    float u_dark;
    float u_glow;
} ubuf;

// A single baseline splits into fine strands where speech has energy.
// Integral frequencies make the ten-second phase wrap continuous.
void main() {
    float x = qt_TexCoord0.x - 0.5;
    float y = (qt_TexCoord0.y - 0.5) * ubuf.u_size.y;
    float phase = ubuf.u_time;
    float envelope = exp(-40.0 * x * x);
    float amplitude = (0.035 + 0.37 * ubuf.u_level) * ubuf.u_size.y * envelope;
    float a = sin(27.0 * x - 4.0 * phase) * amplitude;
    float b = sin(34.0 * x + 3.0 * phase + 1.6) * amplitude * 0.80;
    float c = sin(22.0 * x - 3.0 * phase + 3.5) * amplitude * 0.68;
    float core = 0.0;
    float halo = 0.0;
    for (int i = 0; i < 13; ++i) {
        float t = float(i) / 12.0;
        float line = mix(mix(a, b, t), mix(b, c, t), t);
        float d = abs(y - line);
        float weight = (i == 0 || i == 6 || i == 12) ? 0.90 : 0.19;
        core = max(core, (1.0 - smoothstep(0.18, 1.22, d)) * weight);
        halo += weight * exp(-0.035 * d * d);
    }
    vec3 blue = mix(vec3(0.05, 0.32, 0.91), vec3(0.16, 0.65, 1.0), ubuf.u_dark);
    vec3 light = mix(vec3(0.02, 0.51, 0.89), vec3(0.50, 0.95, 1.0), ubuf.u_dark);
    float bloom = min(0.48, 0.09 * halo + 0.19 * envelope * exp(-0.002 * y * y)) * mix(0.47, 1.0, ubuf.u_glow);
    float alpha = core + bloom * (1.0 - core);
    fragColor = vec4(mix(blue, light, core) * alpha, alpha) * ubuf.qt_Opacity;
}
