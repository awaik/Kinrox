// Music-reactive fractal screensavers that share one full-screen triangle. Motion comes
// from slow, layered oscillators, the `swell` envelope and the smooth `ssDance` pulse, so
// each fractal dances with the music instead of shaking; flashes stay small.
#include "ScreensaverShaderCommon.h"

vertex ScreensaverVertexOut screensaverVertex(uint id [[vertex_id]]) {
    const float2 corners[3] = {float2(-1, -1), float2(3, -1), float2(-1, 3)};
    ScreensaverVertexOut out;
    out.position = float4(corners[id], 0, 1);
    out.uv = float2(corners[id].x * 0.5 + 0.5, 0.5 - corners[id].y * 0.5);
    return out;
}

/// Light from beat ripples crossing point `p`: a soft ring, rounded in and out.
inline float ssRippleLight(float2 p, constant ScreensaverUniforms& u, float speed) {
    float light = 0.0;
    for (int i = 0; i < ssRippleCount; i++) {
        float4 r = u.ripples[i];
        float age = u.time - r.z;
        if (r.w <= 0.0 || age <= 0.0 || age > 3.2) continue;
        float x = length(p - r.xy) - age * speed;
        light += r.w * exp(-x * x * 40.0) * smoothstep(0.0, 0.3, age)
            * (1.0 - smoothstep(1.2, 3.2, age)) / (1.0 + age * 0.8);
    }
    return light;
}

// MARK: - Bloom: a Julia set whose seed circles the Mandelbrot boundary.

inline float3 bloomSample(float2 z, float2 c, constant ScreensaverUniforms& u) {
    float trap = 1e4;
    const int limit = 140;
    int i = 0;
    for (; i < limit; i++) {
        z = float2(z.x * z.x - z.y * z.y, 2.0 * z.x * z.y) + c;
        trap = min(trap, abs(length(z) - 0.45));
        if (dot(z, z) > 256.0) break;
    }
    float3 color;
    if (i < limit) {
        float n = float(i) - log2(log2(dot(z, z))) + 4.0;
        float s = n / float(limit);
        float3 tint = ssGradient4(
            pow(s, 0.5) * 1.3 + u.hue, float3(0.35, 0.12, 0.65), float3(1.00, 0.35, 0.65),
            float3(1.00, 0.78, 0.40), float3(0.45, 0.85, 1.00));
        color = tint * pow(smoothstep(0.0, 0.55, s), 1.6) * 2.2;
    } else {
        color = float3(0.03, 0.015, 0.06);
    }
    // Orbit-trap glow gives the petals a silky inner light that swells with the bass.
    float3 petal = ssPalette(
        trap * 2.0 + u.hue + 0.3, float3(0.6), float3(0.4), float3(1.0), float3(0.85, 0.55, 0.30));
    return color + petal * exp(-trap * 14.0) * (0.3 + 0.35 * u.bass + 0.12 * u.beat);
}

fragment half4 screensaverBloom(
    ScreensaverVertexOut in [[stage_in]], constant ScreensaverUniforms& u [[buffer(0)]]
) {
    float2 p = ssCentered(in.uv, u.resolution);
    float zoom = 1.95 - 0.15 * u.swell + 0.02 * ssTempoPulse(u);
    float angle = 0.35 * sin(u.flow * 0.019) + 0.2 * sin(u.flow * 0.043 + 1.0) + u.flow * 0.012;
    float2x2 turn = ssRotation(angle);
    // On the circle |c| = 0.7885 every Julia set is ornate; the seed eases along it.
    float theta = u.flow * 0.04 + 0.6 * sin(u.flow * 0.013) + 0.6;
    float2 c = (0.7885 + 0.01 * sin(u.flow * 0.09)) * float2(cos(theta), sin(theta));

    // Four rotated-grid samples per pixel keep the filaments from crawling.
    float pixel = zoom / u.resolution.y;
    const float2 offsets[4] = {
        float2(0.125, 0.375), float2(-0.375, 0.125), float2(0.375, -0.125), float2(-0.125, -0.375)};
    float3 color = float3(0.0);
    for (int s = 0; s < 4; s++) {
        color += bloomSample(turn * (p * zoom + offsets[s] * pixel), c, u);
    }
    color *= 0.25;
    color += float3(0.05, 0.02, 0.09) * exp(-dot(p, p) * 3.0);
    color *= 1.0 + 0.25 * ssRippleLight(p, u, 0.3);
    color = ssTonemap(color * (0.85 + 0.35 * u.energy)) * ssVignette(in.uv);
    return half4(half3(ssDither(color, in.position.xy)), 1);
}

// MARK: - Kaleidoscope: a kaleidoscopic iterated function system in neon light.

fragment ScreensaverFeedbackOut screensaverKaleido(
    ScreensaverVertexOut in [[stage_in]], constant ScreensaverUniforms& u [[buffer(0)]],
    texture2d<float> history [[texture(1)]]
) {
    float2 screen = ssCentered(in.uv, u.resolution);
    float dance = ssDance(u);
    float zoom = 2.1 - 0.2 * u.swell - 0.3 * dance;
    float spin = 0.6 * sin(u.flow * 0.021) + 0.25 * sin(u.flow * 0.047 + 2.0) + u.flow * 0.01;
    float2 p = ssRotation(spin) * screen * zoom;
    const float sectors = 8.0;
    const float wedge = 6.2831853 / sectors;
    float angle = atan2(p.y, p.x) + 6.2831853;
    angle = abs(fmod(angle, wedge) - wedge * 0.5);
    float radius = length(p);
    p = radius * float2(cos(angle), sin(angle));

    float3 color = float3(0.0);
    float scale = 1.0;
    float2 offset = float2(
        0.58 + 0.08 * sin(u.flow * 0.05) + 0.04 * sin(u.flow * 0.031 + 1.0),
        0.32 + 0.12 * (ssNoise(float2(u.flow * 0.04, 3.1)) - 0.5) + 0.06 * u.swell
            + 0.05 * dance);
    float2x2 turn = ssRotation(
        0.62 + 0.22 * sin(u.flow * 0.037) + 0.07 * sin(u.flow * 0.071) + 0.05 * dance);
    float pixel = zoom / u.resolution.y;
    float width = max(0.0012, pixel * 1.2) * (1.0 + 0.3 * u.treble);
    for (int i = 0; i < 7; i++) {
        p = abs(p) - offset;
        p = turn * p;
        p *= 1.34;
        scale *= 1.34;
        float d = abs(p.y) / scale;
        float3 tint = ssGradient4(
            float(i) * 0.11 + radius * 0.2 + u.hue, float3(1.00, 0.30, 0.80),
            float3(0.30, 0.85, 1.00), float3(1.00, 0.85, 0.35), float3(0.60, 0.40, 1.00));
        float strength = pow(0.8, float(i));
        color += tint * (width / (d + width)) * 0.7 * strength;
        color += tint * exp(-d / (width * 10.0)) * 0.035 * strength;
    }
    float core = exp(-radius * radius * 5.0) * (0.12 + 0.15 * u.beat + 0.08 * ssTempoPulse(u));
    color += core * float3(1.0, 0.75, 0.9);
    color *= 1.0 + 0.2 * ssRippleLight(screen, u, 0.35);
    color = ssTonemap(color * (0.8 + 0.4 * u.energy)) * ssVignette(in.uv);

    // Neon afterglow: the previous frame turns and sinks inward a little, then fades; the
    // brighter of the two wins, so lines leave luminous trails without dulling.
    float aspect = u.resolution.x / max(u.resolution.y, 1.0);
    float2 centered = (in.uv - 0.5) * float2(aspect, 1.0);
    centered = ssRotation(0.04 * u.frameDelta) * centered * (1.0 + 0.05 * u.frameDelta);
    float3 previous = ssHistory(history, centered / float2(aspect, 1.0) + 0.5);
    color = max(color, previous * ssHistoryKeep(u, 0.12));
    return ssFeedbackOut(color, in.position.xy);
}

// MARK: - Bubbles: an Apollonian gasket of iridescent circles.

fragment half4 screensaverBubbles(
    ScreensaverVertexOut in [[stage_in]], constant ScreensaverUniforms& u [[buffer(0)]]
) {
    float2 uv = ssCentered(in.uv, u.resolution);
    float dance = ssDance(u);
    float zoom = 1.25 + 0.3 * sin(u.flow * 0.017) + 0.08 * sin(u.flow * 0.041) - 0.06 * u.swell
        - 0.16 * dance;
    float spin = 0.5 * sin(u.flow * 0.013) + u.flow * 0.008;
    float2 pan = float2(0.3 * sin(u.flow * 0.011), 0.15 * sin(u.flow * 0.017 + 0.6));
    float2 p = ssRotation(spin) * uv * zoom + pan;
    float tension = 1.18 + 0.05 * sin(u.flow * 0.05) + 0.025 * sin(u.flow * 0.029);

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
    // Iridescent film: colours slide slowly over each bubble.
    float3 film = ssGradient4(
        log(trap + 1e-3) * 0.22 + u.hue + u.flow * 0.01, float3(0.35, 0.90, 1.00),
        float3(0.75, 0.55, 1.00), float3(1.00, 0.50, 0.75), float3(1.00, 0.85, 0.45));
    float shine = ssRippleLight(uv, u, 0.32);
    float3 color = float3(0.015, 0.01, 0.04);
    color += film * glow * (0.3 + 0.25 * u.mid + 0.2 * shine);
    color += film * 0.12 * smoothstep(0.15, 1.0, trap);
    color += mix(float3(1.0), film, 0.7) * rim
        * (0.3 + 0.06 * u.beat + 0.06 * u.bass + 0.2 * shine);
    color = ssTonemap(color * (0.85 + 0.2 * u.energy)) * ssVignette(in.uv);
    return half4(half3(ssDither(color, in.position.xy)), 1);
}
