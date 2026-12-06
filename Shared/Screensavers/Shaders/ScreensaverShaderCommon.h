// Shared declarations for the screensaver shaders (Mac player and iPhone previews).
// The uniform layout must match `ScreensaverUniforms` in ScreensaverRenderer.swift.
#pragma once
#include <metal_stdlib>
using namespace metal;

struct ScreensaverUniforms {
    float2 resolution;  // drawable size in pixels
    float time;         // wall-clock seconds since the screensaver appeared
    float flow;         // music time: advances faster while music is loud
    float bass;         // smoothed band levels, 0...1
    float mid;
    float treble;
    float energy;       // overall loudness, 0...1
    float beat;         // beat pulse: 1 on a detected beat, decays to 0
    float beatCount;    // number of beats so far
    float hue;          // slowly drifting palette offset; nudged by beats
    float reserved;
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
