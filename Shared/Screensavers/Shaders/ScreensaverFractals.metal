// Five music-reactive fractal screensavers. Each fragment function receives the same
// uniforms; music drives them only through smoothed levels so nothing flickers.
#include "ScreensaverShaderCommon.h"

vertex ScreensaverVertexOut screensaverVertex(uint id [[vertex_id]]) {
    const float2 corners[3] = {float2(-1, -1), float2(3, -1), float2(-1, 3)};
    ScreensaverVertexOut out;
    out.position = float4(corners[id], 0, 1);
    out.uv = float2(corners[id].x * 0.5 + 0.5, 0.5 - corners[id].y * 0.5);
    return out;
}

// MARK: - Aurora: domain-warped fractal noise, silky ribbons of light.

fragment half4 screensaverAurora(
    ScreensaverVertexOut in [[stage_in]], constant ScreensaverUniforms& u [[buffer(0)]]
) {
    float2 p = ssCentered(in.uv, u.resolution) * 2.4;
    float t = u.flow * 0.06;
    float warp = 1.5 + u.bass * 1.6 + u.beat * 0.35;
    float2 q = float2(ssFbm(p + float2(0.0, t)), ssFbm(p + float2(5.2, 1.3) - t));
    float2 r = float2(
        ssFbm(p + warp * q + float2(1.7, 9.2) + 0.7 * t),
        ssFbm(p + warp * q + float2(8.3, 2.8) - 0.5 * t));
    float f = ssFbm(p + warp * r);

    float3 sky = mix(float3(0.006, 0.012, 0.035), float3(0.03, 0.015, 0.07), in.uv.y);
    float3 tint = ssGradient4(
        f * 1.1 + r.x * 0.35 + u.hue, float3(0.10, 0.95, 0.70), float3(0.35, 1.00, 0.45),
        float3(0.55, 0.35, 1.00), float3(1.00, 0.35, 0.75));
    // Only the crests of the warped field glow, so the sky stays dark between curtains.
    float crest = pow(smoothstep(0.18, 0.85, f), 1.8);
    float3 color = sky + tint * crest * (1.6 + 1.2 * u.bass);
    float filaments = pow(abs(sin((f * 7.0 + r.x * 3.0 - t * 3.0) * 3.14159)), 18.0 - 8.0 * u.mid);
    color += tint * filaments * crest * (0.35 + 0.9 * u.treble + 0.3 * u.energy);
    // A soft ring expands from the center on every beat.
    float radius = (1.0 - u.beat) * 1.6;
    color += exp(-pow((length(p) - radius) * 3.0, 2.0)) * u.beat * 0.25 * tint;

    color = ssTonemap(color * (0.9 + 0.5 * u.energy)) * ssVignette(in.uv);
    return half4(half3(ssDither(color, in.position.xy)), 1);
}

// MARK: - Bloom: a Julia set whose seed circles the Mandelbrot boundary.

fragment half4 screensaverBloom(
    ScreensaverVertexOut in [[stage_in]], constant ScreensaverUniforms& u [[buffer(0)]]
) {
    float2 p = ssCentered(in.uv, u.resolution);
    float zoom = 1.95 - 0.22 * u.beat - 0.15 * u.bass;
    float2 z = ssRotation(u.flow * 0.03) * p * zoom;
    float angle = u.flow * 0.045 + 0.6;
    float2 c = (0.7885 + 0.012 * sin(u.flow * 0.11)) * float2(cos(angle), sin(angle));

    float trap = 1e4;
    float n = 0.0;
    const int limit = 140;
    int i = 0;
    for (; i < limit; i++) {
        z = float2(z.x * z.x - z.y * z.y, 2.0 * z.x * z.y) + c;
        float m = dot(z, z);
        trap = min(trap, abs(length(z) - 0.45 - 0.08 * u.mid));
        if (m > 256.0) break;
    }
    float3 color;
    if (i < limit) {
        n = float(i) - log2(log2(dot(z, z))) + 4.0;
        float s = n / float(limit);
        float3 tint = ssGradient4(
            pow(s, 0.5) * 1.3 + u.hue, float3(0.35, 0.12, 0.65), float3(1.00, 0.35, 0.65),
            float3(1.00, 0.78, 0.40), float3(0.45, 0.85, 1.00));
        color = tint * pow(smoothstep(0.0, 0.55, s), 1.6) * 2.2;
    } else {
        color = float3(0.03, 0.015, 0.06);
    }
    color += float3(0.05, 0.02, 0.09) * exp(-dot(p, p) * 3.0);
    // Orbit trap glow gives petals a silky inner light that swells with the bass.
    float3 petal = ssPalette(
        trap * 2.0 + u.hue + 0.3, float3(0.6), float3(0.4), float3(1.0), float3(0.85, 0.55, 0.30));
    color += petal * exp(-trap * 14.0) * (0.35 + 0.8 * u.bass + 0.4 * u.beat);
    color = ssTonemap(color * (0.85 + 0.45 * u.energy)) * ssVignette(in.uv);
    return half4(half3(ssDither(color, in.position.xy)), 1);
}

// MARK: - Kaleidoscope: a kaleidoscopic iterated function system drawn in neon lines.

fragment half4 screensaverKaleido(
    ScreensaverVertexOut in [[stage_in]], constant ScreensaverUniforms& u [[buffer(0)]]
) {
    float2 p = ssCentered(in.uv, u.resolution) * (2.1 - 0.25 * u.beat);
    p = ssRotation(u.flow * 0.035) * p;
    const float sectors = 8.0;
    const float wedge = 6.2831853 / sectors;
    float angle = atan2(p.y, p.x) + 6.2831853;
    angle = abs(fmod(angle, wedge) - wedge * 0.5);
    float radius = length(p);
    p = radius * float2(cos(angle), sin(angle));

    float3 color = float3(0.0);
    float scale = 1.0;
    float2 offset = float2(0.58 + 0.10 * sin(u.flow * 0.13), 0.32 + 0.16 * u.bass);
    float2x2 turn = ssRotation(0.62 + 0.25 * sin(u.flow * 0.07) + 0.12 * u.mid);
    for (int i = 0; i < 7; i++) {
        p = abs(p) - offset;
        p = turn * p;
        p *= 1.34;
        scale *= 1.34;
        float d = abs(p.y) / scale;
        float3 tint = ssGradient4(
            float(i) * 0.11 + radius * 0.2 + u.hue, float3(1.00, 0.30, 0.80),
            float3(0.30, 0.85, 1.00), float3(1.00, 0.85, 0.35), float3(0.60, 0.40, 1.00));
        float width = 0.0012 + 0.0012 * u.treble;
        color += tint * (width / (d + width)) * 0.75 * pow(0.8, float(i));
    }
    float core = exp(-radius * radius * 5.0) * (0.15 + 0.45 * u.beat);
    color += core * float3(1.0, 0.75, 0.9);
    color = ssTonemap(color * (0.8 + 0.6 * u.energy)) * ssVignette(in.uv);
    return half4(half3(ssDither(color, in.position.xy)), 1);
}

// MARK: - Nebula: volumetric flight through a folded inversion fractal.

fragment half4 screensaverNebula(
    ScreensaverVertexOut in [[stage_in]], constant ScreensaverUniforms& u [[buffer(0)]]
) {
    float2 uv = ssCentered(in.uv, u.resolution);
    float3 dir = normalize(float3(uv * 0.95, 1.0));
    float2x2 yaw = ssRotation(0.45 + u.time * 0.012);
    float2x2 pitch = ssRotation(0.65 + sin(u.time * 0.02) * 0.2);
    dir.xz = yaw * dir.xz;
    dir.xy = pitch * dir.xy;
    float3 origin = float3(1.0, 0.5, 0.5) + float3(1.0, 0.6, 0.4) * u.flow * 0.006;
    origin.xz = yaw * origin.xz;
    origin.xy = pitch * origin.xy;

    const float tile = 0.85;
    float shape = 0.53 + 0.015 * u.bass;
    float travel = 0.1;
    float fade = 1.0;
    float3 light = float3(0.0);
    for (int layer = 0; layer < 15; layer++) {
        float3 p = origin + travel * dir * 0.5;
        p = abs(float3(tile) - fmod(p, float3(tile * 2.0)));
        float previous = 0.0;
        float density = 0.0;
        for (int i = 0; i < 12; i++) {
            p = abs(p) / dot(p, p) - shape;
            float len = length(p);
            density += abs(len - previous);
            previous = len;
        }
        float dark = max(0.0, 0.3 - density * density * 0.001);
        density *= density * density;
        if (layer > 6) fade *= 1.0 - dark;
        float3 tint = ssPalette(
            float(layer) * 0.045 + u.hue, float3(0.55, 0.45, 0.60), float3(0.45, 0.40, 0.40),
            float3(1.0, 1.0, 1.0), float3(0.70, 0.40, 0.20));
        light += fade * 0.12 * tint;
        light += tint * density * 0.0012 * fade * (0.8 + 0.9 * u.mid);
        fade *= 0.73;
        travel += 0.1;
    }
    float3 color = light * 0.03 * (0.75 + 0.6 * u.energy + 0.5 * u.beat);
    color = mix(float3(length(color)), color, 0.85);
    color = ssTonemap(color) * ssVignette(in.uv);
    return half4(half3(ssDither(color, in.position.xy)), 1);
}

// MARK: - Bubbles: an Apollonian gasket of iridescent circles.

fragment half4 screensaverBubbles(
    ScreensaverVertexOut in [[stage_in]], constant ScreensaverUniforms& u [[buffer(0)]]
) {
    float2 uv = ssCentered(in.uv, u.resolution);
    float zoom = 1.25 + 0.35 * sin(u.flow * 0.021) - 0.12 * u.beat;
    float2 p = ssRotation(u.flow * 0.018) * uv * zoom + float2(0.3 * sin(u.flow * 0.013), 0.0);
    float tension = 1.18 + 0.07 * sin(u.flow * 0.09) + 0.08 * u.bass;

    float scale = 1.0;
    float trap = 1e4;
    for (int i = 0; i < 9; i++) {
        p = -1.0 + 2.0 * fract(0.5 * p + 0.5);
        float r2 = dot(p, p);
        trap = min(trap, r2);
        float k = tension / r2;
        p *= k;
        scale *= k;
    }
    float edge = 0.25 * abs(p.y) / scale;
    float pixel = 1.5 * zoom / u.resolution.y;
    float rim = 1.0 - smoothstep(0.0, pixel * 2.0, edge);
    float glow = exp(-edge * 420.0);
    float3 film = ssGradient4(
        log(trap + 1e-3) * 0.22 + u.hue, float3(0.35, 0.90, 1.00), float3(0.75, 0.55, 1.00),
        float3(1.00, 0.50, 0.75), float3(1.00, 0.85, 0.45));
    float3 color = float3(0.015, 0.01, 0.04);
    color += film * glow * (0.30 + 0.55 * u.mid);
    color += film * 0.12 * smoothstep(0.15, 1.0, trap);
    color += mix(float3(1.0), film, 0.7) * rim * (0.35 + 0.6 * u.beat);
    color = ssTonemap(color * (0.85 + 0.45 * u.energy)) * ssVignette(in.uv);
    return half4(half3(ssDither(color, in.position.xy)), 1);
}
