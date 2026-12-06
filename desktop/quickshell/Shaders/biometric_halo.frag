#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 u_accent;
    vec4 u_ok;
    vec4 u_error;
    float u_time;     // 0..1 repeating breathing cycle
    float u_waiting;  // 0..1 waiting/biometric cue strength
    float u_success;  // 0..1 one-shot emerald bloom progress
    float u_fail;     // 0..1 one-shot crimson pulse progress
    float u_dark;
} ubuf;

void main() {
    vec2 uv = qt_TexCoord0 * 2.0 - 1.0;
    float r = length(uv);
    if (r > 1.0) {
        fragColor = vec4(0.0);
        return;
    }

    vec3 rgb = vec3(0.0);
    float alpha = 0.0;
    float modeScale = mix(0.75, 1.0, ubuf.u_dark);

    // Calm concentric frosted breathing halos while waiting for fingerprint / passkey.
    if (ubuf.u_waiting > 0.001) {
        float phaseA = fract(ubuf.u_time);
        float phaseB = fract(ubuf.u_time + 0.5);

        float radA = mix(0.38, 0.94, phaseA);
        float ringA = exp(-pow((r - radA) / 0.07, 2.0)) * sin(phaseA * 3.14159265);

        float radB = mix(0.38, 0.94, phaseB);
        float ringB = exp(-pow((r - radB) / 0.07, 2.0)) * sin(phaseB * 3.14159265);

        float coreGlow = exp(-pow((r - 0.44) / 0.18, 2.0)) * 0.22;
        float waitAlpha = (ringA * 0.46 + ringB * 0.46 + coreGlow) * ubuf.u_waiting * modeScale;
        vec3 waitCol = mix(ubuf.u_accent.rgb, vec3(1.0), 0.28);
        rgb += waitCol * waitAlpha;
        alpha += waitAlpha;
    }

    // One-shot emerald iris bloom on biometric/password match.
    if (ubuf.u_success > 0.001 && ubuf.u_success < 0.999) {
        float p = ubuf.u_success;
        float rad = mix(0.32, 0.98, p);
        float iris = exp(-pow((r - rad) / 0.11, 2.0)) * (1.0 - p);
        float glow = exp(-r * r * 3.2) * (1.0 - p) * 0.42;
        float okAlpha = (iris * 0.72 + glow) * modeScale;
        vec3 okCol = mix(ubuf.u_ok.rgb, vec3(1.0), 0.2);
        rgb += okCol * okAlpha;
        alpha += okAlpha;
    }

    // One-shot crisp crimson ring flash on mismatch/failure.
    if (ubuf.u_fail > 0.001 && ubuf.u_fail < 0.999) {
        float p = ubuf.u_fail;
        float rad = mix(0.40, 0.88, p);
        float flash = exp(-pow((r - rad) / 0.085, 2.0)) * (1.0 - p);
        float errAlpha = flash * 0.78 * modeScale;
        rgb += ubuf.u_error.rgb * errAlpha;
        alpha += errAlpha;
    }

    // Soft outer fade so nothing touches the square bounds.
    float edgeFade = smoothstep(1.0, 0.82, r);
    alpha = clamp(alpha * edgeFade, 0.0, 0.85);
    rgb *= edgeFade;

    fragColor = vec4(rgb, alpha) * ubuf.qt_Opacity;
}
