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
    float u_radius; // the corners of the tile it is drawn on, in pixels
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
    // Gentle angled rain streaks, as far apart on any size of tile.
    vec2 px = uv * ubuf.u_size;
    vec2 grid = vec2((px.x + px.y * 0.2) / 15.0, px.y / 46.0 - time * 1.45);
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
    vec2 grid = uv * ubuf.u_size / 19.0;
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

    // Quieter towards the foot, where the place is written.
    float vertFade = smoothstep(1.2, 0.05, uv.y);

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
            vec3 sunTint = vec3(1.0, 0.78, 0.44);
            vec3 skyTint = vec3(0.28, 0.44, 0.66);
            skyColor = mix(skyTint, sunTint, clamp(beams * 1.15, 0.0, 1.0));
            skyAlpha = (halo * 0.34 + 0.10) * vertFade;
        } else {
            vec2 moonPos = vec2(0.22 * aspect, 0.14);
            float moonGlow = exp(-length(p - moonPos) * 2.6);
            float stars = starField(uv, t) * smoothstep(0.62, 0.05, uv.y);
            vec3 nightTint = vec3(0.20, 0.25, 0.44);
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
            ? vec3(0.46, 0.52, 0.62)
            : vec3(0.26, 0.30, 0.42);
        skyColor = baseTint * (0.85 + 0.28 * cloud);
        skyAlpha = (0.12 + cloud * mix(0.22, 0.28, fogMode)) * vertFade;
    } else if (ubuf.u_kind < 3.5) {
        // Rain: cool slate wash + delicate angled rain streaks on glass.
        float mist = fbm(vec2(uv.x * 3.0 - t * 0.05, uv.y * 2.0));
        float streaks = rainStreaks(uv, t);
        vec3 rainWash = vec3(0.26, 0.46, 0.70);
        vec3 dropHighlight = vec3(0.84, 0.93, 1.0);
        skyColor = mix(rainWash, dropHighlight, clamp(streaks * 1.4, 0.0, 1.0));
        skyAlpha = (0.12 + mist * 0.10 + streaks * 0.34) * vertFade;
    } else if (ubuf.u_kind < 4.5) {
        // Snow: quiet frost wash + two-depth bokeh flakes.
        float farFlakes = snowLayer(uv, 9.5, 0.22, t);
        float nearFlakes = snowLayer(uv + vec2(0.31, 0.17), 5.8, 0.34, t);
        float flakes = clamp(farFlakes * 0.6 + nearFlakes * 0.85, 0.0, 1.0);
        vec3 frostWash = vec3(0.50, 0.64, 0.80);
        skyColor = mix(frostWash, vec3(0.95, 0.98, 1.0), flakes);
        skyAlpha = (0.12 + flakes * 0.38) * vertFade;
    } else {
        // Thunderstorm: moody indigo clouds + gentle diffuse sheet shimmer (never strobing).
        float clouds = fbm(vec2(uv.x * 3.2 - t * 0.08, uv.y * 2.4));
        float streaks = rainStreaks(uv, t * 1.2) * 0.75;
        float distantGlow = pow(0.5 + 0.5 * sin(t * 0.55) * sin(t * 0.23 + 1.2), 6.0)
            * exp(-length(p - vec2(0.72 * aspect, 0.18)) * 2.4);
        vec3 stormBase = vec3(0.32, 0.26, 0.54);
        vec3 sheetTint = vec3(0.84, 0.80, 1.0);
        skyColor = mix(stormBase, sheetTint, clamp(distantGlow * 0.8 + streaks * 0.7, 0.0, 1.0));
        skyAlpha = (0.15 + clouds * 0.14 + streaks * 0.22 + distantGlow * 0.22) * vertFade;
    }

    skyAlpha = clamp(skyAlpha, 0.0, 0.48);
    vec2 corner = abs(uv - 0.5) * ubuf.u_size - ubuf.u_size * 0.5 + ubuf.u_radius;
    skyAlpha *= clamp(0.5 - (length(max(corner, 0.0)) - ubuf.u_radius), 0.0, 1.0);

    fragColor = vec4(skyColor * skyAlpha, skyAlpha) * ubuf.qt_Opacity;
}
