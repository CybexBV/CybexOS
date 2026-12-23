#version 440

// The dictation orb: a glass sphere with light folding inside it, always round
// and the same size. The voice draws a waveform inside the glass and lights it
// up; thinking winds the light up, polishing turns it gold, and done lets it
// settle in green.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float u_time;     // seconds
    float u_flow;     // the light's own clock: runs faster while there is voice
    float u_level;    // 0..1, the voice now
    float u_swell;    // 0..1, the voice over the last half second
    float u_wave;     // 0..1, how far the waveform swings
    float u_appear;   // 0 gone, 1 here
    float u_think;    // 0..1, understanding or polishing
    float u_warm;     // 0..1, polishing
    float u_done;     // 0..1
    float u_fail;     // 0..1
    float u_radius;   // sphere radius, as a part of half the item
    float u_pixel;    // one pixel, in the same unit
    vec4 u_accent;    // the theme's accent; alpha is how much it tints
} ubuf;

const float TAU = 6.2831853;
const int STEPS = 28;

mat2 rot(float a) {
    float s = sin(a), c = cos(a);
    return mat2(c, -s, s, c);
}

float hash(vec2 p) {
    return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

float gyroid(vec3 p) {
    return dot(sin(p), cos(p.zxy));
}

// Silk: folds of a gyroid, bent by a slower one.
float silk(vec3 p, float t) {
    p += 0.55 * sin(p.yzx * 1.3 + vec3(0.0, 1.7, 3.1) + t * 0.6);
    float a = gyroid(p * 1.7 + vec3(0.0, t * 0.7, 0.0));
    float b = gyroid(p.zxy * 3.3 - vec3(t * 0.5, 0.0, t * 0.3));
    return a * 0.68 + b * 0.27;
}

// Four colours in a circle, without a seam. They are mixed once per pixel:
// cool while listening, gold while polishing, green when done, red when it
// failed.
vec3 ink[4];

vec3 mood(vec3 cool, vec3 gold, vec3 green, vec3 red) {
    vec3 c = mix(cool, ubuf.u_accent.rgb * (0.70 + 0.55 * cool), ubuf.u_accent.a);
    c = mix(c, gold, ubuf.u_warm);
    c = mix(c, green, ubuf.u_done);
    return mix(c, red, ubuf.u_fail);
}

void mixInks() {
    ink[0] = mood(vec3(0.05, 0.55, 1.00), vec3(1.00, 0.62, 0.10), vec3(0.04, 0.92, 0.52), vec3(1.00, 0.14, 0.18));
    ink[1] = mood(vec3(0.36, 0.22, 1.00), vec3(1.00, 0.24, 0.26), vec3(0.06, 0.66, 0.98), vec3(0.62, 0.05, 0.30));
    ink[2] = mood(vec3(1.00, 0.20, 0.66), vec3(0.96, 0.26, 0.62), vec3(0.10, 0.96, 0.78), vec3(1.00, 0.32, 0.16));
    ink[3] = mood(vec3(0.08, 0.90, 0.92), vec3(1.00, 0.80, 0.30), vec3(0.42, 0.98, 0.40), vec3(0.80, 0.06, 0.22));
}

vec3 spectrum(float x) {
    x = fract(x) * 4.0;
    vec4 w = max(1.0 - abs(vec4(x, x - 1.0, x - 2.0, x - 3.0)), 0.0);
    w.x += max(x - 3.0, 0.0);
    w = w * w * (3.0 - 2.0 * w);
    return ink[0] * w.x + ink[1] * w.y + ink[2] * w.z + ink[3] * w.w;
}

// The voice, as three strands of light across the glass. They lie still and
// dark until there is one.
vec3 waveform(vec2 q) {
    float heard = smoothstep(0.03, 0.30, ubuf.u_level);
    if (heard <= 0.0)
        return vec3(0.0);
    // Tied down where the glass ends.
    float room = max(1.0 - q.x * q.x * 1.12, 0.0);
    float swing = ubuf.u_wave * room * room;
    float t = ubuf.u_flow * 2.6;
    vec3 sum = vec3(0.0);
    for (int i = 0; i < 3; ++i) {
        float k = float(i);
        float a = q.x * (5.2 + 1.5 * k) + t * (1.0 + 0.23 * k) + k * 2.1;
        float b = q.x * (9.4 - 1.7 * k) - t * 1.37 + k * 1.3;
        float y = swing * (0.60 - 0.12 * k) * (sin(a) * 0.72 + sin(b) * 0.36);
        // Distance to the strand itself, not straight up to it.
        float slope = swing * (0.60 - 0.12 * k) * (cos(a) * 0.72 * (5.2 + 1.5 * k) + cos(b) * 0.36 * (9.4 - 1.7 * k));
        float d = abs(q.y - y) / sqrt(1.0 + slope * slope);
        float strand = exp(-pow(d / (0.044 - 0.008 * k), 2.0));
        float haze = exp(-d * 8.5) * 0.34;
        vec3 tint = spectrum(0.06 + 0.27 * k + 0.10 * q.x);
        sum += (mix(tint, vec3(1.0), 0.62 - 0.24 * k) * strand * (1.0 - 0.22 * k) + tint * haze) * smoothstep(0.0, 0.42, room);
    }
    return sum * heard;
}

void main() {
    mixInks();
    vec2 p = (qt_TexCoord0 - 0.5) * 2.0;
    p.y = -p.y;
    float dist = length(p);
    float angle = atan(p.y, p.x);

    float radius = ubuf.u_radius * clamp(ubuf.u_appear, 0.0, 1.0);
    if (radius < 0.004) {
        fragColor = vec4(0.0);
        return;
    }

    vec3 light = vec3(0.0);
    float cover = 0.0;
    float edge = dist - radius;
    float inside = 1.0 - smoothstep(-ubuf.u_pixel, ubuf.u_pixel, edge);

    if (inside > 0.0) {
        vec2 q = p / radius;
        float rr = min(dot(q, q), 1.0);
        float z = sqrt(1.0 - rr);
        vec3 n = vec3(q, z);

        // Through the glass: the ray bends inward, so the middle is magnified.
        vec3 ro = n;
        vec3 rd = normalize(vec3(-q * 0.42, -1.0));
        float through = 2.0 * max(-dot(ro, rd), 0.0);
        float stepLen = through / float(STEPS);
        // Interleaved noise: neighbouring pixels start at evenly spread depths.
        float jitter = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715))));
        vec3 glow = vec3(0.0);
        mat2 spin = rot(ubuf.u_time * 0.22 + ubuf.u_flow * 0.10);
        float wind = ubuf.u_think * 2.6;
        for (int i = 0; i < STEPS; ++i) {
            vec3 s = ro + rd * stepLen * (float(i) + jitter);
            float r = length(s);
            s.xz = spin * s.xz;
            s.xy = rot(wind * (1.0 - r) + ubuf.u_think * ubuf.u_time * 1.9) * s.xy;
            float d = silk(s * 1.55, ubuf.u_flow);
            float sheet = 0.0165 / (0.0150 + d * d * (1.55 - 0.5 * ubuf.u_level));
            float body = smoothstep(1.02, 0.55, r);
            float hue = 0.30 * d + 0.42 * r + 0.26 * s.y + 0.14 * s.x + 0.05 * ubuf.u_time;
            glow += spectrum(hue) * sheet * body;
        }
        // Calm while it waits, brighter once it hears something.
        glow *= stepLen * (1.05 + 0.75 * ubuf.u_swell + 0.80 * ubuf.u_think + 0.70 * ubuf.u_done + 0.70 * ubuf.u_fail);

        // A core that lights up with the voice.
        float core = exp(-rr * 5.5);
        glow += mix(spectrum(0.02 + 0.05 * ubuf.u_time), vec3(1.0), 0.40) * core
              * (0.06 + 0.22 * ubuf.u_swell + 0.16 * ubuf.u_think + 0.40 * ubuf.u_done);

        vec3 deep = mix(vec3(0.016, 0.018, 0.060), spectrum(0.35) * 0.10, 0.5);
        vec3 c = deep + glow;

        // Rim: thin-film colour where the glass turns away.
        float fres = pow(1.0 - z, 2.6);
        c += spectrum(angle / TAU + 0.06 * ubuf.u_time + 0.25 * z) * fres * (0.95 + 0.9 * ubuf.u_level);
        c += vec3(1.0) * pow(1.0 - z, 9.0) * 0.38;

        // A comet running around the rim while it thinks.
        float comet = pow(0.5 + 0.5 * cos(angle + ubuf.u_time * 4.2), 14.0)
                    + 0.55 * pow(0.5 + 0.5 * cos(angle + ubuf.u_time * 4.2 + 3.1416), 14.0);
        c += mix(spectrum(0.1), vec3(1.0), 0.6) * comet * pow(1.0 - z, 3.2) * 2.4 * ubuf.u_think;

        // Filmic shoulder: bright folds stay coloured instead of clipping.
        c = 1.0 - exp(-c * 1.35);
        float grey = dot(c, vec3(0.30, 0.55, 0.15));
        c = clamp(mix(vec3(grey), c, 1.38), 0.0, 1.0);

        // The waveform, over the silk, which makes way for it.
        vec3 voice = waveform(q);
        c = c * (1.0 - 0.42 * smoothstep(0.03, 0.30, ubuf.u_level)) + voice;
        c = min(c, vec3(1.0));

        // Reflections: a soft window above, a small spark, light pooled below.
        float window = smoothstep(0.60, 0.0, length((q - vec2(-0.26, 0.56)) * vec2(0.85, 1.75)));
        c += vec3(0.92, 0.96, 1.0) * window * 0.24;
        c += vec3(1.0) * smoothstep(0.085, 0.0, length(q - vec2(-0.40, 0.52))) * 0.80;
        float pool = smoothstep(0.62, 0.0, length((q - vec2(0.16, -0.70)) * vec2(0.70, 1.9)));
        c += spectrum(0.75 + 0.05 * ubuf.u_time) * pool * 0.34;

        light = c * inside;
        cover = 0.965 * inside;
    }

    // Around it: an even halo that brightens with the voice.
    float outside = 1.0 - inside;
    if (outside > 0.0) {
        float away = max(edge, 0.0);
        float room = 1.0 - smoothstep(0.72, 0.99, dist);
        vec3 hue = spectrum(angle / TAU + 0.06 * ubuf.u_time);
        float strength = 0.24 + 0.70 * ubuf.u_swell + 0.16 * ubuf.u_think + 0.35 * ubuf.u_done;
        float halo = (exp(-away * 17.0) * 0.62 + exp(-away * 5.6) * 0.34) * strength;
        halo *= smoothstep(0.0, 0.6, ubuf.u_appear);
        float a = clamp(halo * room, 0.0, 0.85) * outside;
        light += mix(hue, vec3(1.0), 0.12 * exp(-away * 30.0)) * a;
        cover += a * 0.82;
    }

    // One step of noise hides the bands an 8-bit halo would show.
    float grain = (hash(gl_FragCoord.xy + fract(ubuf.u_time) * 61.0) - 0.5) / 255.0;
    cover = clamp(cover, 0.0, 1.0);
    light = min(max(light + grain * step(0.004, cover), 0.0), vec3(1.0));
    // More light than cover adds to what is behind it, as light does.
    fragColor = vec4(light, cover) * ubuf.qt_Opacity;
}
