#version 440

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 u_color;
    vec4 u_card;       // (x, y, width, height) in local pixels; z <= 0 disables card glow/sweep
    vec2 u_size;       // shader item size in pixels
    vec2 u_p0;         // cubic Bezier start (local pixels)
    vec2 u_p1;         // cubic Bezier control 1
    vec2 u_p2;         // cubic Bezier control 2
    vec2 u_p3;         // cubic Bezier end (local pixels)
    float u_radius;    // card corner radius in pixels
    float u_progress;  // 0..1 one-shot progress (mode 0) or 0..1 looping phase (mode 1)
    float u_mode;      // 0 = one-shot cast, 1 = live stream, 2 = landing ripple, 3 = hop trail + landing ripple
    float u_intensity; // 1.0 steady, >1.0 when streaming words flush
    float u_sweepDir;  // 0 = top->bottom, 1 = bottom->top, 2 = left->right, 3 = right->left
    float u_dark;      // 1.0 dark theme, 0.0 light theme
} ubuf;

const float PI = 3.14159265;

float easeOutCubic(float x) {
    float t = clamp(x, 0.0, 1.0);
    float inv = 1.0 - t;
    return 1.0 - inv * inv * inv;
}

vec2 cubicBezier(vec2 a, vec2 b, vec2 c, vec2 d, float t) {
    float u = 1.0 - t;
    return u * u * u * a
        + 3.0 * u * u * t * b
        + 3.0 * u * t * t * c
        + t * t * t * d;
}

vec2 cubicTangent(vec2 a, vec2 b, vec2 c, vec2 d, float t) {
    float u = 1.0 - t;
    return 3.0 * u * u * (b - a)
        + 6.0 * u * t * (c - b)
        + 3.0 * t * t * (d - c);
}

// Returns vec2(minDistancePx, closestT) across 16 polyline segments.
vec2 bezierClosest(vec2 p, vec2 a, vec2 b, vec2 c, vec2 d) {
    float minD = 1e6;
    float bestT = 0.0;
    vec2 prev = a;
    const int SEGS = 16;
    for (int i = 1; i <= SEGS; ++i) {
        float t1 = float(i) / float(SEGS);
        vec2 curr = cubicBezier(a, b, c, d, t1);
        vec2 ba = curr - prev;
        float denom = max(dot(ba, ba), 1e-4);
        float h = clamp(dot(p - prev, ba) / denom, 0.0, 1.0);
        float dist = length(p - prev - ba * h);
        if (dist < minD) {
            minD = dist;
            bestT = (float(i - 1) + h) / float(SEGS);
        }
        prev = curr;
    }
    return vec2(minD, bestT);
}

// Crisp four-point star glint matching Whiz's sparkle language.
float starGlint(vec2 d, float radius, float angle) {
    if (radius <= 0.25)
        return 0.0;
    float cs = cos(angle);
    float sn = sin(angle);
    vec2 r = vec2(cs * d.x - sn * d.y, sn * d.x + cs * d.y);
    float thin = max(radius * 0.16, 0.55);
    float armX = exp(-pow(r.x / radius, 2.0) - pow(r.y / thin, 2.0));
    float armY = exp(-pow(r.y / radius, 2.0) - pow(r.x / thin, 2.0));
    float core = exp(-dot(r, r) / max(radius * radius * 0.14, 0.5));
    return clamp(armX + armY + core * 0.85, 0.0, 1.0);
}

float sdRoundedBox(vec2 p, vec2 b, float r) {
    vec2 q = abs(p) - b + vec2(r);
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

void addGlow(inout vec3 rgb, inout float alpha, vec3 col, float a) {
    float k = clamp(a, 0.0, 1.0);
    rgb += col * k;
    alpha = 1.0 - (1.0 - alpha) * (1.0 - k);
}

void main() {
    vec2 size = max(ubuf.u_size, vec2(2.0));
    vec2 px = qt_TexCoord0 * size;
    vec3 baseCol = ubuf.u_color.rgb;
    float dark = clamp(ubuf.u_dark, 0.0, 1.0);
    // Keep highlights vivid on dark surfaces and saturated enough to read on light ones.
    vec3 hiCol = mix(baseCol, vec3(1.0), mix(0.42, 0.72, dark));
    vec3 hotCol = mix(baseCol, vec3(1.0), mix(0.68, 0.94, dark));
    float contrast = mix(0.92, 1.0, dark);
    float glowBoost = mix(0.76, 1.0, dark);

    vec2 bc = bezierClosest(px, ubuf.u_p0, ubuf.u_p1, ubuf.u_p2, ubuf.u_p3);
    float distCurve = bc.x;
    float bestT = bc.y;

    vec3 rgb = vec3(0.0);
    float alpha = 0.0;

    if (ubuf.u_mode < 0.5) {
        // ---- One-shot wand cast ---------------------------------------------
        float p = clamp(ubuf.u_progress, 0.0, 1.0);

        // 1. Wand-tip anticipation charge + four-point star glint (0.00..0.26).
        if (p < 0.28) {
            float cp = clamp(p / 0.26, 0.0, 1.0);
            float env = sin(cp * PI);
            vec2 d0 = px - ubuf.u_p0;
            float r0 = length(d0);
            float halo = exp(-r0 * r0 / (13.0 * 13.0)) * 0.42 * env * glowBoost;
            float core = exp(-r0 * r0 / (3.2 * 3.2)) * 0.85 * env;
            float star = starGlint(d0, 9.5 * (0.35 + 0.65 * env), cp * 0.85) * 0.92 * env;
            addGlow(rgb, alpha, baseCol, halo);
            addGlow(rgb, alpha, hotCol, core + star * 0.85);
        }

        // 2. Luminous Bezier filament, ambient glow ribbon & white-hot comet.
        // Comet head reaches u_p3 (t = 1.0) at p = 0.47; tail absorbs smoothly by p = 0.61.
        float cometS = (p - 0.10) / 0.37;
        float tailLen = 0.36;
        if (cometS > 0.0 && p < 0.78) {
            float headEased = cometS <= 1.0
                ? mix(cometS, easeOutCubic(cometS), 0.55)
                : 1.0 + (cometS - 1.0) * 1.15;
            float trailIn = smoothstep(0.0, 0.16, cometS);
            float trailOut = 1.0 - smoothstep(0.48, 0.76, p);
            float drawnMask = 1.0 - smoothstep(headEased - 0.02, headEased + 0.015, bestT);
            float endTaper = smoothstep(0.0, 0.04, bestT) * smoothstep(1.0, 0.96, bestT);

            // Faint Whombat filament + soft ambient glow ribbon.
            float filament = exp(-pow(distCurve / 1.15, 2.0)) * 0.36 * drawnMask * trailIn * trailOut * contrast;
            float ribbon = exp(-pow(distCurve / 8.5, 2.0)) * 0.17 * drawnMask * trailIn * trailOut * glowBoost * endTaper;
            addGlow(rgb, alpha, baseCol, ribbon);
            addGlow(rgb, alpha, hiCol, filament);

            // Tapered glowing comet body sliding along the curve and absorbing into u_p3.
            float behind = headEased - bestT;
            if (behind >= -0.02 && behind <= tailLen) {
                float uTail = clamp(1.0 - behind / tailLen, 0.0, 1.0);
                float frontCap = smoothstep(-0.015, 0.035, behind);
                float widthPx = mix(0.85, 3.1, uTail * uTail);
                float body = exp(-pow(distCurve / widthPx, 2.0)) * pow(uTail, 1.45) * frontCap;
                float outer = exp(-pow(distCurve / (widthPx * 3.0), 2.0)) * pow(uTail, 1.8) * 0.42 * glowBoost * frontCap;
                float absorb = 1.0 - smoothstep(1.0, 1.0 + tailLen, headEased);
                vec3 cometCol = mix(baseCol, hotCol, smoothstep(0.25, 0.95, uTail));
                addGlow(rgb, alpha, baseCol, outer * trailIn * absorb);
                addGlow(rgb, alpha, cometCol, body * 0.92 * trailIn * absorb);
            }

            // White-hot comet head bloom while in flight (headEased <= 1.02).
            if (headEased > 0.0 && headEased < 1.04) {
                vec2 headPos = cubicBezier(ubuf.u_p0, ubuf.u_p1, ubuf.u_p2, ubuf.u_p3, clamp(headEased, 0.0, 1.0));
                float dHead = length(px - headPos);
                float headEnv = smoothstep(0.0, 0.10, headEased) * (1.0 - smoothstep(0.95, 1.04, headEased));
                float headBloom = exp(-dHead * dHead / (11.0 * 11.0)) * 0.55 * headEnv * glowBoost;
                float headCore = exp(-dHead * dHead / (3.4 * 3.4)) * 0.95 * headEnv;
                addGlow(rgb, alpha, hiCol, headBloom);
                addGlow(rgb, alpha, hotCol, headCore);
            }
        }

        // 3. Drifting micro-sparks + two delicate four-point Whiz star glints along the curve.
        if (p > 0.14 && p < 0.80) {
            for (int i = 0; i < 6; ++i) {
                float fi = float(i);
                float tSpawn = 0.15 + fi * 0.14;
                float spawnP = 0.10 + tSpawn * 0.35;
                float age = (p - spawnP) / 0.28;
                if (age > 0.0 && age < 1.0) {
                    vec2 basePt = cubicBezier(ubuf.u_p0, ubuf.u_p1, ubuf.u_p2, ubuf.u_p3, tSpawn);
                    vec2 tang = cubicTangent(ubuf.u_p0, ubuf.u_p1, ubuf.u_p2, ubuf.u_p3, tSpawn);
                    vec2 nrm = normalize(vec2(-tang.y, tang.x) + vec2(1e-4, 0.0));
                    float side = mod(fi, 2.0) < 0.5 ? 1.0 : -1.0;
                    float drift = (5.0 + mod(fi * 3.7, 6.0)) * easeOutCubic(age) * side;
                    vec2 spPos = basePt + nrm * drift + vec2(0.0, -3.5 * age);
                    float spEnv = sin(age * PI);
                    vec2 dSp = px - spPos;
                    if (i == 1 || i == 4) {
                        float gl = starGlint(dSp, 5.2 * (0.4 + 0.6 * spEnv), age * 1.1 + fi) * 0.85 * spEnv;
                        addGlow(rgb, alpha, hotCol, gl);
                    } else {
                        float rSp = length(dSp);
                        float dotA = exp(-rSp * rSp / (2.3 * 2.3)) * 0.78 * spEnv;
                        addGlow(rgb, alpha, hiCol, dotA);
                    }
                }
            }
        }

        // 4. Arrival impact at u_p3: concentric double ripple rings, star flash & impact sparks.
        if (p > 0.45 && p < 0.98) {
            float uImp = clamp((p - 0.45) / 0.50, 0.0, 1.0);
            vec2 d3 = px - ubuf.u_p3;
            float r3 = length(d3);

            // Outer ripple ring.
            float rad1 = 2.5 + 27.0 * easeOutCubic(uImp);
            float ring1 = exp(-pow((r3 - rad1) / 1.9, 2.0)) * pow(1.0 - uImp, 1.55) * 0.76 * contrast;
            addGlow(rgb, alpha, hiCol, ring1);

            // Inner delayed ripple ring.
            if (p > 0.50) {
                float uImp2 = clamp((p - 0.50) / 0.45, 0.0, 1.0);
                float rad2 = 2.0 + 19.0 * easeOutCubic(uImp2);
                float ring2 = exp(-pow((r3 - rad2) / 1.45, 2.0)) * pow(1.0 - uImp2, 1.5) * 0.48 * contrast;
                addGlow(rgb, alpha, baseCol, ring2);
            }

            // Arrival bloom + crisp four-point star flash.
            float flashEnv = smoothstep(0.0, 0.08, uImp) * pow(1.0 - smoothstep(0.08, 0.58, uImp), 1.6);
            float bloom = exp(-r3 * r3 / (17.0 * 17.0)) * 0.52 * flashEnv * glowBoost;
            float starImp = starGlint(d3, 10.5 * flashEnv, 0.35 + uImp * 1.0) * 0.92 * flashEnv;
            addGlow(rgb, alpha, baseCol, bloom);
            addGlow(rgb, alpha, hotCol, starImp);

            // Six radiating impact sparks.
            float spLife = clamp((p - 0.46) / 0.36, 0.0, 1.0);
            if (spLife > 0.0 && spLife < 1.0) {
                float spEnv = (1.0 - spLife) * smoothstep(0.0, 0.12, spLife);
                float travel = 21.0 * easeOutCubic(spLife);
                for (int j = 0; j < 6; ++j) {
                    float ang = float(j) * (PI / 3.0) + 0.38;
                    vec2 pt = ubuf.u_p3 + vec2(cos(ang), sin(ang)) * travel * (0.78 + 0.22 * mod(float(j), 2.0));
                    float ds = length(px - pt);
                    addGlow(rgb, alpha, hotCol, exp(-ds * ds / (2.1 * 2.1)) * 0.78 * spEnv);
                }
            }
        }

        // 5. Card double-stroke border glow & clipped directional light sweep.
        if (ubuf.u_card.z > 0.5 && ubuf.u_card.w > 0.5 && p > 0.46) {
            float uGlow = clamp((p - 0.46) / 0.54, 0.0, 1.0);
            vec2 cardHalf = ubuf.u_card.zw * 0.5;
            vec2 cardCenter = ubuf.u_card.xy + cardHalf;
            float rad = clamp(ubuf.u_radius, 0.0, min(cardHalf.x, cardHalf.y));
            float dCard = sdRoundedBox(px - cardCenter, cardHalf, rad);

            float borderEnv = smoothstep(0.0, 0.14, uGlow) * pow(1.0 - smoothstep(0.16, 1.0, uGlow), 1.55);
            float nearImpact = 1.0 + 0.45 * exp(-length(px - ubuf.u_p3) / 72.0);
            float outerStroke = exp(-pow(dCard / 5.2, 2.0)) * 0.34 * borderEnv * glowBoost * nearImpact;
            float innerStroke = exp(-pow(dCard / 1.35, 2.0)) * 0.78 * borderEnv * contrast * nearImpact;
            addGlow(rgb, alpha, baseCol, outerStroke);
            addGlow(rgb, alpha, hiCol, innerStroke);

            // Clipped directional translucent light sweep across the card surface
            // (and a brighter bi-directional illumination wave on slim progress bars).
            float insideCard = 1.0 - smoothstep(-0.75, 0.5, dCard);
            float slimBar = smoothstep(22.0, 10.0, min(ubuf.u_card.z, ubuf.u_card.w));
            if (insideCard > 0.001 && slimBar > 0.01) {
                addGlow(rgb, alpha, hiCol, insideCard * borderEnv * slimBar * mix(0.24, 0.34, dark));
            }
            if (insideCard > 0.001 && p > 0.47 && p < 0.94) {
                float uSweep = clamp((p - 0.47) / 0.45, 0.0, 1.0);
                float sweepEnv = sin(uSweep * PI);
                if (slimBar > 0.5) {
                    // Expanding bi-directional luminous pulse racing out from u_p3 along the bar.
                    float spread = easeOutCubic(uSweep) * max(ubuf.u_card.z, 1.0) * 0.92;
                    float distWave = abs(abs(px.x - ubuf.u_p3.x) - spread);
                    float band = exp(-pow(distWave / 34.0, 2.0));
                    addGlow(rgb, alpha, hotCol, band * sweepEnv * insideCard * mix(0.45, 0.68, dark));
                } else {
                    float coord;
                    if (ubuf.u_sweepDir < 0.5)
                        coord = (px.y - ubuf.u_card.y) / max(ubuf.u_card.w, 1.0);
                    else if (ubuf.u_sweepDir < 1.5)
                        coord = 1.0 - (px.y - ubuf.u_card.y) / max(ubuf.u_card.w, 1.0);
                    else if (ubuf.u_sweepDir < 2.5)
                        coord = (px.x - ubuf.u_card.x) / max(ubuf.u_card.z, 1.0);
                    else
                        coord = 1.0 - (px.x - ubuf.u_card.x) / max(ubuf.u_card.z, 1.0);

                    float sweepPos = mix(-0.22, 1.24, easeOutCubic(uSweep));
                    float band = exp(-pow((coord - sweepPos) / 0.17, 2.0));
                    float sweepAlpha = band * sweepEnv * insideCard * mix(0.11, 0.16, dark);
                    addGlow(rgb, alpha, hiCol, sweepAlpha);
                }
            }
        }
    } else if (ubuf.u_mode < 1.5) {
        // ---- Continuous live stream (working pill open) ---------------------
        float phase = fract(ubuf.u_progress);
        float boost = clamp(ubuf.u_intensity, 0.6, 1.8);
        float endTaper = smoothstep(0.0, 0.06, bestT) * smoothstep(1.0, 0.94, bestT);

        // Steady subtle Whombat filament & ambient glow ribbon.
        float filament = exp(-pow(distCurve / 1.15, 2.0)) * 0.25 * boost * contrast * endTaper;
        float ribbon = exp(-pow(distCurve / 8.5, 2.0)) * 0.10 * boost * glowBoost * endTaper;
        addGlow(rgb, alpha, baseCol, ribbon);
        addGlow(rgb, alpha, hiCol, filament);

        // Primary comet + softer staggered second comet cycling smoothly along the curve.
        for (int c = 0; c < 2; ++c) {
            float head = fract(phase + float(c) * 0.5);
            float cLen = c == 0 ? 0.30 : 0.22;
            float cGain = c == 0 ? 0.84 : 0.48;
            float behind = fract(head - bestT);
            if (behind < cLen) {
                float uTail = 1.0 - behind / cLen;
                float frontCap = smoothstep(0.0, 0.045, behind);
                float edgeMask = smoothstep(0.0, 0.06, bestT) * smoothstep(1.0, 0.92, bestT);
                float widthPx = mix(0.8, 2.5, uTail * uTail);
                float body = exp(-pow(distCurve / widthPx, 2.0)) * pow(uTail, 1.55) * frontCap * cGain * boost * edgeMask;
                float aura = exp(-pow(distCurve / (widthPx * 2.8), 2.0)) * pow(uTail, 1.8) * frontCap * cGain * 0.34 * boost * glowBoost * edgeMask;
                vec3 cCol = mix(baseCol, hotCol, smoothstep(0.35, 0.96, uTail));
                addGlow(rgb, alpha, baseCol, aura);
                addGlow(rgb, alpha, cCol, body);
            }
            vec2 hPos = cubicBezier(ubuf.u_p0, ubuf.u_p1, ubuf.u_p2, ubuf.u_p3, head);
            float dH = length(px - hPos);
            float hEnv = smoothstep(0.0, 0.08, head) * smoothstep(1.0, 0.90, head);
            addGlow(rgb, alpha, baseCol, exp(-dH * dH / (8.0 * 8.0)) * cGain * 0.36 * boost * glowBoost * hEnv);
            addGlow(rgb, alpha, hotCol, exp(-dH * dH / (2.7 * 2.7)) * cGain * 0.92 * boost * hEnv);
        }

        // Four gently drifting sparks along the stream.
        for (int i = 0; i < 4; ++i) {
            float fi = float(i);
            float ts = fract(phase + fi * 0.25);
            vec2 basePt = cubicBezier(ubuf.u_p0, ubuf.u_p1, ubuf.u_p2, ubuf.u_p3, ts);
            vec2 tang = cubicTangent(ubuf.u_p0, ubuf.u_p1, ubuf.u_p2, ubuf.u_p3, ts);
            vec2 nrm = normalize(vec2(-tang.y, tang.x) + vec2(1e-4, 0.0));
            float sway = sin(ts * 2.0 * PI + fi * 1.9) * 5.2;
            float dSp = length(px - (basePt + nrm * sway));
            float env = sin(ts * PI);
            addGlow(rgb, alpha, hotCol, exp(-dSp * dSp / (2.0 * 2.0)) * 0.58 * env * boost);
        }

        // Soft origin glint at u_p0 and breathing arrival flare at u_p3.
        float breathe = 0.72 + 0.28 * sin(phase * 2.0 * PI);
        float d0 = length(px - ubuf.u_p0);
        float d3 = length(px - ubuf.u_p3);
        addGlow(rgb, alpha, hiCol, exp(-d0 * d0 / (7.5 * 7.5)) * 0.28 * breathe * boost * glowBoost);
        addGlow(rgb, alpha, hotCol, starGlint(px - ubuf.u_p0, 5.2 * breathe, phase * PI) * 0.48 * boost);

        float arrivalPulse = 0.65 + 0.35 * pow(max(0.0, cos((phase - 0.96) * 2.0 * PI)), 3.0);
        addGlow(rgb, alpha, baseCol, exp(-d3 * d3 / (13.0 * 13.0)) * 0.36 * arrivalPulse * boost * glowBoost);
        addGlow(rgb, alpha, hotCol, exp(-d3 * d3 / (3.8 * 3.8)) * 0.52 * arrivalPulse * boost);

        // Local breathing highlight on the box rim right around the tail.
        if (ubuf.u_card.z > 0.5 && ubuf.u_card.w > 0.5) {
            vec2 cardHalf = ubuf.u_card.zw * 0.5;
            vec2 cardCenter = ubuf.u_card.xy + cardHalf;
            float rad = clamp(ubuf.u_radius, 0.0, min(cardHalf.x, cardHalf.y));
            float dCard = sdRoundedBox(px - cardCenter, cardHalf, rad);
            float localMask = exp(-d3 * d3 / (64.0 * 64.0));
            float rimGlow = exp(-pow(dCard / 2.2, 2.0)) * 0.36 * localMask * arrivalPulse * boost * contrast;
            addGlow(rgb, alpha, hiCol, rimGlow);
        }
    } else if (ubuf.u_mode < 2.5) {
        // ---- Landing ripple & star sparkle burst at u_p3 (Bring Whiz here) ---
        float p = clamp(ubuf.u_progress, 0.0, 1.0);
        vec2 d3 = px - ubuf.u_p3;
        float r3 = length(d3);

        float rad1 = 4.0 + 36.0 * easeOutCubic(p);
        float ring1 = exp(-pow((r3 - rad1) / 2.1, 2.0)) * pow(1.0 - p, 1.45) * 0.78 * contrast;
        addGlow(rgb, alpha, hiCol, ring1);

        if (p > 0.12) {
            float p2 = clamp((p - 0.12) / 0.88, 0.0, 1.0);
            float rad2 = 2.0 + 25.0 * easeOutCubic(p2);
            float ring2 = exp(-pow((r3 - rad2) / 1.5, 2.0)) * pow(1.0 - p2, 1.45) * 0.52 * contrast;
            addGlow(rgb, alpha, baseCol, ring2);
        }

        float flashEnv = smoothstep(0.0, 0.10, p) * pow(1.0 - smoothstep(0.10, 0.65, p), 1.5);
        addGlow(rgb, alpha, baseCol, exp(-r3 * r3 / (18.0 * 18.0)) * 0.45 * flashEnv * glowBoost);
        addGlow(rgb, alpha, hotCol, starGlint(d3, 9.0 * flashEnv, 0.25 + p * 0.9) * 0.85 * flashEnv);

        for (int j = 0; j < 4; ++j) {
            float ang = float(j) * (PI * 0.5) + 0.42 + p * 0.45;
            float dist = 9.0 + 28.0 * easeOutCubic(p);
            vec2 sp = ubuf.u_p3 + vec2(cos(ang), sin(ang)) * dist;
            float spEnv = smoothstep(0.0, 0.12, p) * pow(1.0 - p, 1.35);
            addGlow(rgb, alpha, hotCol, starGlint(px - sp, 4.4 * (0.4 + 0.6 * (1.0 - p)), ang) * 0.84 * spEnv);
        }
    } else {
        // ---- Parabolic hop comet trail (WelcomeWindow corner hand-off) -------
        // Linear flight occupies p in [0.0, 0.846] (880 ms of 1040 ms total),
        // then absorbs cleanly into u_p3 while AssistantWindow plays the
        // unclipped touchdown ripple (mode 2) on the desktop character.
        float p = clamp(ubuf.u_progress, 0.0, 1.0);
        float flightFrac = 0.846;
        float headT = p / flightFrac;
        float tailLen = 0.42;

        if (headT > 0.0 && headT < 1.0 + tailLen) {
            float behind = headT - bestT;
            if (behind >= 0.0 && behind <= tailLen) {
                float uTail = clamp(1.0 - behind / tailLen, 0.0, 1.0);
                float frontCap = smoothstep(0.0, 0.045, behind);
                float edgeMask = smoothstep(0.0, 0.03, bestT);
                float absorb = 1.0 - smoothstep(1.0, 1.0 + tailLen * 0.45, headT);
                float widthPx = mix(1.0, 4.2, uTail * uTail);
                float body = exp(-pow(distCurve / widthPx, 2.0)) * pow(uTail, 1.4) * frontCap * edgeMask * absorb;
                float aura = exp(-pow(distCurve / (widthPx * 3.0), 2.0)) * pow(uTail, 1.7) * 0.42 * glowBoost * frontCap * edgeMask * absorb;
                vec3 trailCol = mix(baseCol, hotCol, smoothstep(0.28, 0.94, uTail));
                addGlow(rgb, alpha, baseCol, aura);
                addGlow(rgb, alpha, trailCol, body * 0.88);
            }

            // Drifting four-point Whiz stars shed along the flight path.
            for (int i = 0; i < 8; ++i) {
                float fi = float(i);
                float tSpawn = 0.08 + fi * 0.115;
                float age = (headT - tSpawn) / 0.36;
                if (age > 0.0 && age < 1.0) {
                    vec2 basePt = cubicBezier(ubuf.u_p0, ubuf.u_p1, ubuf.u_p2, ubuf.u_p3, tSpawn);
                    vec2 tang = cubicTangent(ubuf.u_p0, ubuf.u_p1, ubuf.u_p2, ubuf.u_p3, tSpawn);
                    vec2 nrm = normalize(vec2(-tang.y, tang.x) + vec2(1e-4, 0.0));
                    float side = mod(fi, 2.0) < 0.5 ? 1.0 : -1.0;
                    float drift = (6.0 + mod(fi * 3.1, 8.0)) * easeOutCubic(age) * side;
                    vec2 spPos = basePt + nrm * drift + vec2(0.0, 4.0 * age);
                    float spEnv = sin(age * PI);
                    vec2 dSp = px - spPos;
                    if (mod(fi, 2.0) < 0.5) {
                        addGlow(rgb, alpha, hotCol, starGlint(dSp, 5.4 * (0.4 + 0.6 * spEnv), age * 1.1 + fi) * 0.88 * spEnv);
                    } else {
                        float rSp = length(dSp);
                        addGlow(rgb, alpha, hiCol, exp(-rSp * rSp / (2.4 * 2.4)) * 0.78 * spEnv);
                    }
                }
            }
        }
    }

    alpha = clamp(alpha, 0.0, 0.96);
    rgb = min(rgb, vec3(alpha));
    fragColor = vec4(rgb, alpha) * ubuf.qt_Opacity;
}
