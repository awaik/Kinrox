// Shared declarations for the screensaver shaders (Mac player and iPhone previews).
// The uniform layout must match `ScreensaverUniforms` in ScreensaverMotion.swift.
#pragma once
#include <metal_stdlib>
using namespace metal;

constant int ssRippleCount = 12;

struct ScreensaverUniforms {
    float2 resolution;      // drawable size in pixels
    float time;             // wall-clock seconds since the screensaver appeared
    float flow;             // music time: advances a little faster while music swells
    float bass;             // band levels, 0...1, critically damped over about 0.25 s
    float mid;
    float treble;
    float energy;           // overall loudness, 0...1, same speed
    float swell;            // slow loudness envelope (about 1.5 s): the only level for geometry
    float beat;             // rounded beat pulse: rises to 1 in 120 ms, then fades
    float tempoPhase;       // position inside the beat, 0..<1; 0 lands on the beat
    float tempoConfidence;  // 0 without a steady beat, toward 1 with one
    float hue;              // continuously drifting palette offset
    float frameDelta;       // seconds since the previous frame; 0 when there is no history
    float2 drift;           // point floating across the screen, in centered units
    float4 ripples[12];     // beat ripples: center xy, start time, strength (0 = unused)
    float dance;            // smooth 0...1 pulse that may move geometry (see ssDance)
};

struct ScreensaverVertexOut {
    float4 position [[position]];
    float2 uv;  // 0...1, origin at the top-left corner
};

/// Centered coordinates: y spans -0.5...0.5 and grows downward; x keeps the aspect ratio.
inline float2 ssCentered(float2 uv, float2 resolution) {
    return (uv - 0.5) * float2(resolution.x / max(resolution.y, 1.0), 1.0);
}

inline float ssHash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

inline float ssHash1(float n) { return fract(sin(n * 127.1) * 43758.5453); }

inline float ssNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 w = f * f * (3.0 - 2.0 * f);
    float a = ssHash(i);
    float b = ssHash(i + float2(1, 0));
    float c = ssHash(i + float2(0, 1));
    float d = ssHash(i + float2(1, 1));
    return mix(mix(a, b, w.x), mix(c, d, w.x), w.y);
}

/// Fractal Brownian motion: five octaves of value noise, each rotated to hide the grid.
inline float ssFbm(float2 p) {
    const float2x2 turn = float2x2(float2(0.80, 0.60), float2(-0.60, 0.80));
    float sum = 0.0;
    float amplitude = 0.5;
    for (int i = 0; i < 5; i++) {
        sum += amplitude * ssNoise(p);
        p = turn * p * 2.02 + 17.0;
        amplitude *= 0.5;
    }
    return sum;
}

inline float2x2 ssRotation(float angle) {
    float c = cos(angle);
    float s = sin(angle);
    return float2x2(float2(c, s), float2(-s, c));
}

/// Cosine gradient palette.
inline float3 ssPalette(float t, float3 a, float3 b, float3 c, float3 d) {
    return a + b * cos(6.2831853 * (c * t + d));
}

/// Soft filmic tone curve so bright accents saturate instead of clipping.
inline float3 ssTonemap(float3 color) {
    color = max(color, 0.0);
    return color * (2.51 * color + 0.03) / (color * (2.43 * color + 0.59) + 0.14);
}

inline float ssVignette(float2 uv) {
    float2 d = uv - 0.5;
    return clamp(1.15 - dot(d, d) * 1.6, 0.0, 1.0);
}

/// Low-amplitude ordered dither that hides banding in dark gradients.
inline float3 ssDither(float3 color, float2 pixel) {
    return color + (ssHash(pixel) - 0.5) / 255.0;
}

/// Cyclic four-stop gradient: t wraps every 1.0 and stops blend smoothly.
inline float3 ssGradient4(float t, float3 a, float3 b, float3 c, float3 d) {
    float x = fract(t) * 4.0;
    float f = smoothstep(0.0, 1.0, fract(x));
    int i = int(x);
    float3 from = i == 0 ? a : i == 1 ? b : i == 2 ? c : d;
    float3 to = i == 0 ? b : i == 1 ? c : i == 2 ? d : a;
    return mix(from, to, f);
}

/// Tempo breathing: 1 on the beat, 0 halfway between, scaled by how steady the beat is.
inline float ssTempoPulse(constant ScreensaverUniforms& u) {
    return u.tempoConfidence * (0.5 + 0.5 * cos(6.2831853 * u.tempoPhase));
}

/// The dance: a smooth 0...1 signal that may move geometry, like Bloom's breathing.
/// Bass, the beat pulse and the tempo oscillator, passed through one more critically
/// damped spring on the CPU so even its acceleration has no steps.
inline float ssDance(constant ScreensaverUniforms& u) { return saturate(u.dance); }

/// A water surface sample: height, slope (gradient), curvature and the sideways
/// Gerstner drift of a point floating on it. Units are centered screen units.
struct SsWater {
    float height;
    float2 slope;
    float curvature;
    float2 shift;
};

/// Five long wave trains crossing the screen horizontally, vertically and diagonally,
/// with incommensurate speeds so the pattern never visibly repeats. `amplitude` scales
/// the whole sea and should only follow slow signals such as `swell`.
inline SsWater ssWaves(float2 p, float t, float amplitude) {
    const float2 directions[5] = {
        float2(1.0, 0.0), float2(0.0, 1.0), float2(0.8, 0.6), float2(-0.6, 0.8),
        float2(0.28, -0.96)};
    const float lengths[5] = {1.7, 1.15, 0.8, 0.55, 0.38};
    const float speeds[5] = {0.085, 0.07, 0.1, 0.08, 0.12};
    SsWater w = {0.0, float2(0.0), 0.0, float2(0.0)};
    for (int i = 0; i < 5; i++) {
        float k = 6.2831853 / lengths[i];
        float a = amplitude * lengths[i] * 0.018;
        float phase = k * (dot(directions[i], p) - speeds[i] * t) + float(i) * 1.7;
        float s = sin(phase);
        float c = cos(phase);
        w.height += a * s;
        w.slope += a * k * c * directions[i];
        w.curvature -= a * k * k * s;
        w.shift += a * c * directions[i];
    }
    return w;
}

/// Adds the beat ripples: rings that expand from where the drifting point was on the
/// beat, rounded in and out so they never snap. `delay` makes a ring arrive later,
/// which lets deep layers feel it before the surface.
inline void ssAddRipples(
    thread SsWater& w, float2 p, constant ScreensaverUniforms& u, float delay, float amplitude
) {
    for (int i = 0; i < ssRippleCount; i++) {
        float4 r = u.ripples[i];
        if (r.w <= 0.0) continue;
        float age = u.time - r.z - delay;
        if (age <= 0.0 || age > 3.2) continue;
        float2 d = p - r.xy;
        float dist = max(length(d), 1e-4);
        float radius = age * 0.3;
        float x = dist - radius;
        float envelope = smoothstep(0.0, 0.3, age) * (1.0 - smoothstep(1.6, 3.2, age))
            * r.w * amplitude / (1.0 + radius * 2.0);
        float band = exp(-x * x * 30.0);
        const float k = 22.0;
        float c = cos(x * k);
        float s = sin(x * k);
        float h = envelope * band * c;
        float dh = envelope * band * (-60.0 * x * c - k * s);
        float2 radial = d / dist;
        w.height += h;
        w.slope += dh * radial;
        w.curvature -= k * k * h;
        w.shift += radial * h * 0.6;
    }
}

/// Final colour for screensavers drawn with a feedback history: the screen gets dither,
/// the history keeps the exact value for the next frame.
struct ScreensaverFeedbackOut {
    half4 screen [[color(0)]];
    float4 history [[color(1)]];
};

inline ScreensaverFeedbackOut ssFeedbackOut(float3 color, float2 pixel) {
    ScreensaverFeedbackOut out;
    out.screen = half4(half3(ssDither(color, pixel)), 1);
    out.history = float4(color, 1);
    return out;
}

/// How much of the previous frame survives this frame, independent of the frame rate.
inline float ssHistoryKeep(constant ScreensaverUniforms& u, float halfLife) {
    return u.frameDelta > 0.0 ? exp2(-u.frameDelta / halfLife) : 0.0;
}

inline float3 ssHistory(texture2d<float> history, float2 uv) {
    constexpr sampler historySampler(address::clamp_to_edge, filter::linear);
    return max(history.sample(historySampler, uv).rgb, 0.0);
}
