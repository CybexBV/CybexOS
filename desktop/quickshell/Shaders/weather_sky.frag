#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 u_size;
    float u_time;
    float u_kind;   // 0=clear, 1=clouds, 2=fog, 3=rain, 4=snow, 5=storm
    float u_isDay;  // 1.0=day, 0.0=night
    float u_dark;   // 1.0=dark theme, 0.0=light theme
} ubuf;

float hash21(vec2 p) {
    p = fract(p * vec2(234.34, 435.345));
    p += dot(p, p + 34.23);
    return fract(p.x * p.y);
}

float noise(vec2 p) {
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
        v += amp * noise(p);
        p = p * 2.05 + vec2(5.2, 9.1);
        amp *= 0.5;
    }
    return v;
}

float snowLayer(vec2 uv, float scale, float speed, float time) {
    vec2 p = uv * scale;
    p.y -= time * speed;
    p.x += sin(time * 0.45 + p.y * 0.7) * 0.35;
    vec2 id = floor(p);
    vec2 gv = fract(p) - 0.5;
    float rnd = hash21(id);
    if (rnd < 0.72)
        return 0.0;
    vec2 off = vec2(hash21(id + 11.7) - 0.5, hash21(id + 29.3) - 0.5) * 0.55;
    float d = length(gv - off);
    float r = mix(0.045, 0.11, fract(rnd * 17.3));
    return smoothstep(r, r * 0.25, d) * mix(0.35, 0.85, fract(rnd * 31.1));
}

float rainStreaks(vec2 uv, float time) {
    // Gentle angled rain streaks sliding down frosted glass.
    vec2 slant = vec2(uv.x + uv.y * 0.16, uv.y);
    vec2 grid = vec2(slant.x * 34.0, slant.y * 6.5 - time * 1.45);
    vec2 id = floor(grid);
    vec2 gv = fract(grid);
    float rnd = hash21(vec2(id.x, floor(id.y)));
    if (rnd < 0.58)
        return 0.0;
    float xOff = 0.2 + 0.6 * fract(rnd * 19.7);
    float lineX = smoothstep(0.085, 0.0, abs(gv.x - xOff));
    float head = smoothstep(0.1, 0.65, gv.y) * smoothstep(1.0, 0.72, gv.y);
    return lineX * head * (0.28 + 0.42 * fract(rnd * 43.3));
}

float starField(vec2 uv, float time) {
    vec2 grid = uv * vec2(26.0, 12.0);
    vec2 id = floor(grid);
    vec2 gv = fract(grid) - 0.5;
    float rnd = hash21(id + vec2(3.7, 8.1));
    if (rnd < 0.86)
        return 0.0;
    vec2 off = (vec2(hash21(id + 19.1), hash21(id + 53.7)) - 0.5) * 0.6;
    float d = length(gv - off);
    float twinkle = 0.55 + 0.45 * sin(time * (0.9 + fract(rnd * 11.0) * 1.1) + rnd * 6.283);
    return smoothstep(0.085, 0.015, d) * twinkle;
}

void main() {
    vec2 uv = qt_TexCoord0;
    float aspect = ubuf.u_size.x / max(ubuf.u_size.y, 1.0);
    vec2 p = vec2(uv.x * aspect, uv.y);
    float t = ubuf.u_time;

    // Fade softly downward so text and month grid stay clean and crisp.
    float vertFade = smoothstep(0.86, 0.02, uv.y);

    vec3 skyColor = vec3(0.0);
    float skyAlpha = 0.0;

    if (ubuf.u_kind < 0.5) {
        // Clear sky: warm upper-left sunbeam glow by day, moonlight + subtle stars by night.
        if (ubuf.u_isDay > 0.5) {
            vec2 sunPos = vec2(0.18 * aspect, 0.08);
            float sunDist = length(p - sunPos);
            float halo = exp(-sunDist * 1.9);
            float ray = 0.5 + 0.5 * sin(atan(p.y - sunPos.y, p.x - sunPos.x) * 4.0 + t * 0.14);
            float beams = exp(-sunDist * 2.5) * (0.65 + 0.35 * ray);
            vec3 sunTint = mix(vec3(0.95, 0.72, 0.34), vec3(1.0, 0.78, 0.44), ubuf.u_dark);
            vec3 skyTint = mix(vec3(0.55, 0.76, 0.96), vec3(0.28, 0.44, 0.66), ubuf.u_dark);
            skyColor = mix(skyTint, sunTint, clamp(beams * 1.15, 0.0, 1.0));
            skyAlpha = (halo * 0.34 + 0.10) * vertFade;
        } else {
            vec2 moonPos = vec2(0.22 * aspect, 0.14);
            float moonGlow = exp(-length(p - moonPos) * 2.6);
            float stars = starField(uv, t) * smoothstep(0.62, 0.05, uv.y);
            vec3 nightTint = mix(vec3(0.42, 0.48, 0.72), vec3(0.20, 0.25, 0.44), ubuf.u_dark);
            vec3 starTint = vec3(0.88, 0.92, 1.0);
            skyColor = mix(nightTint, starTint, clamp(stars * 0.9 + moonGlow * 0.35, 0.0, 1.0));
            skyAlpha = (0.14 + moonGlow * 0.20 + stars * 0.38) * vertFade;
        }
    } else if (ubuf.u_kind < 2.5) {
        // Clouds (1) or Fog (2): calm drifting translucent mist banks.
        float fogMode = step(1.5, ubuf.u_kind);
        float driftA = fbm(vec2(uv.x * 2.6 - t * 0.045, uv.y * 2.2));
        float driftB = fbm(vec2(uv.x * 4.2 - t * 0.075 + 3.1, uv.y * 3.0 + 1.4));
        float cloud = mix(driftA * 0.65 + driftB * 0.35, driftA * 0.8 + 0.2, fogMode);
        vec3 baseTint = ubuf.u_isDay > 0.5
            ? mix(vec3(0.62, 0.68, 0.78), vec3(0.46, 0.52, 0.62), ubuf.u_dark)
            : mix(vec3(0.44, 0.48, 0.60), vec3(0.26, 0.30, 0.42), ubuf.u_dark);
        skyColor = baseTint * (0.85 + 0.28 * cloud);
        skyAlpha = (0.12 + cloud * mix(0.22, 0.28, fogMode)) * vertFade;
    } else if (ubuf.u_kind < 3.5) {
        // Rain: cool slate wash + delicate angled rain streaks on glass.
        float mist = fbm(vec2(uv.x * 3.0 - t * 0.05, uv.y * 2.0));
        float streaks = rainStreaks(uv, t);
        vec3 rainWash = mix(vec3(0.42, 0.62, 0.86), vec3(0.26, 0.46, 0.70), ubuf.u_dark);
        vec3 dropHighlight = mix(vec3(0.75, 0.88, 1.0), vec3(0.84, 0.93, 1.0), ubuf.u_dark);
        skyColor = mix(rainWash, dropHighlight, clamp(streaks * 1.4, 0.0, 1.0));
        skyAlpha = (0.12 + mist * 0.10 + streaks * 0.34) * vertFade;
    } else if (ubuf.u_kind < 4.5) {
        // Snow: quiet frost wash + two-depth bokeh flakes.
        float farFlakes = snowLayer(uv, 9.5, 0.22, t);
        float nearFlakes = snowLayer(uv + vec2(0.31, 0.17), 5.8, 0.34, t);
        float flakes = clamp(farFlakes * 0.6 + nearFlakes * 0.85, 0.0, 1.0);
        vec3 frostWash = mix(vec3(0.68, 0.80, 0.92), vec3(0.50, 0.64, 0.80), ubuf.u_dark);
        skyColor = mix(frostWash, vec3(0.95, 0.98, 1.0), flakes);
        skyAlpha = (0.12 + flakes * 0.38) * vertFade;
    } else {
        // Thunderstorm: moody indigo clouds + gentle diffuse sheet shimmer (never strobing).
        float clouds = fbm(vec2(uv.x * 3.2 - t * 0.08, uv.y * 2.4));
        float streaks = rainStreaks(uv, t * 1.2) * 0.75;
        float distantGlow = pow(0.5 + 0.5 * sin(t * 0.55) * sin(t * 0.23 + 1.2), 6.0)
            * exp(-length(p - vec2(0.72 * aspect, 0.18)) * 2.4);
        vec3 stormBase = mix(vec3(0.48, 0.42, 0.72), vec3(0.32, 0.26, 0.54), ubuf.u_dark);
        vec3 sheetTint = vec3(0.84, 0.80, 1.0);
        skyColor = mix(stormBase, sheetTint, clamp(distantGlow * 0.8 + streaks * 0.7, 0.0, 1.0));
        skyAlpha = (0.15 + clouds * 0.14 + streaks * 0.22 + distantGlow * 0.22) * vertFade;
    }

    // Keep light mode understated so panel contrast never drops.
    skyAlpha *= mix(0.62, 1.0, ubuf.u_dark);
    skyAlpha = clamp(skyAlpha, 0.0, 0.48);

    fragColor = vec4(skyColor * skyAlpha, skyAlpha) * ubuf.qt_Opacity;
}
