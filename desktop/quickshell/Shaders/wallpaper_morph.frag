#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 u_tint;
    vec2 u_origin;
    float u_progress;
    float u_aspect;
    float u_tintOnly;
} ubuf;

layout(binding = 1) uniform sampler2D u_fromTex;
layout(binding = 2) uniform sampler2D u_toTex;

float hash21(vec2 p) {
    p = fract(p * vec2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float valueNoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + vec2(1.0, 0.0));
    float c = hash21(i + vec2(0.0, 1.0));
    float d = hash21(i + vec2(1.0, 1.0));
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
    float v = 0.0;
    float amp = 0.5;
    for (int i = 0; i < 3; ++i) {
        v += amp * valueNoise(p);
        p = p * 2.03 + vec2(7.1, 13.4);
        amp *= 0.5;
    }
    return v;
}

void main() {
    vec2 uv = qt_TexCoord0;
    float progress = clamp(ubuf.u_progress, 0.0, 1.0);

    // Aspect-corrected radial distance from transition origin.
    vec2 delta = uv - ubuf.u_origin;
    vec2 scaled = vec2(delta.x * max(ubuf.u_aspect, 0.5), delta.y);
    float maxR = length(vec2(max(ubuf.u_origin.x, 1.0 - ubuf.u_origin.x) * max(ubuf.u_aspect, 0.5),
        max(ubuf.u_origin.y, 1.0 - ubuf.u_origin.y)));
    float dist = length(scaled) / max(maxR, 0.001);

    // Organic mist edge perturbation.
    float mist = (fbm(uv * 5.2 + vec2(progress * 0.6, -progress * 0.35)) - 0.5) * 0.16;
    float front = progress * 1.24 - 0.12;
    float edge = smoothstep(front + 0.11, front - 0.11, dist + mist);

    // Soft glowing crest riding the boundary.
    float crest = exp(-pow((dist + mist - front) / 0.075, 2.0))
        * sin(progress * 3.14159265);

    if (ubuf.u_tintOnly > 0.5) {
        // Dark <-> Light mode subtle optical reveal wave over the wallpaper.
        float alpha = crest * 0.22;
        fragColor = vec4(ubuf.u_tint.rgb * alpha, alpha) * ubuf.qt_Opacity;
        return;
    }

    // Subtle glass-mist UV refraction right along the moving dissolve crest.
    vec2 dir = length(scaled) > 0.0001 ? normalize(delta) : vec2(0.0, 1.0);
    vec2 refractOffset = dir * crest * 0.0055;

    vec4 fromCol = texture(u_fromTex, clamp(uv - refractOffset, 0.001, 0.999));
    vec4 toCol = texture(u_toTex, clamp(uv + refractOffset, 0.001, 0.999));

    vec4 blended = mix(fromCol, toCol, edge);
    vec3 sheen = mix(vec3(1.0), ubuf.u_tint.rgb, 0.35) * crest * 0.09;
    vec3 finalRgb = blended.rgb + sheen * blended.a;
    fragColor = vec4(finalRgb, blended.a) * ubuf.qt_Opacity;
}
