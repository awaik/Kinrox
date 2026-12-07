// Aurora and Nebula: soft, volumetric skies drawn with a feedback history. Each frame
// blends a slightly moved copy of the previous one, which turns noise and fine detail into
// silky trails. Music shapes them through the slow swell and the smooth `ssDance` pulse.
#include "ScreensaverShaderCommon.h"

// MARK: - Aurora: curtains of northern lights with vertical rays over a starry sky.

/// Brightness wave that runs sideways along the curtains from each beat ripple.
inline float auroraBeatWave(float x, constant ScreensaverUniforms& u) {
    float wave = 0.0;
    for (int i = 0; i < ssRippleCount; i++) {
        float4 r = u.ripples[i];
        float age = u.time - r.z;
        if (r.w <= 0.0 || age <= 0.0 || age > 3.2) continue;
        float front = abs(x - r.x) - age * 0.45;
        wave += r.w * exp(-front * front * 14.0) * smoothstep(0.0, 0.3, age)
            * (1.0 - smoothstep(1.4, 3.2, age));
    }
    return wave;
}

fragment ScreensaverFeedbackOut screensaverAurora(
    ScreensaverVertexOut in [[stage_in]], constant ScreensaverUniforms& u [[buffer(0)]],
    texture2d<float> history [[texture(1)]]
) {
    float2 p = ssCentered(in.uv, u.resolution);
    float t = u.flow;
    float breath = ssTempoPulse(u);
    float dance = ssDance(u);

    // Night sky with a faint teal glow low on the horizon and slowly twinkling stars.
    float3 color = mix(float3(0.004, 0.008, 0.03), float3(0.01, 0.04, 0.065), smoothstep(-0.5, 0.55, p.y));
    float2 starGrid = p * 64.0;
    float2 starCell = floor(starGrid);
    float starSeed = ssHash(starCell);
    if (starSeed > 0.965) {
        float2 offset = fract(starGrid) - 0.5 - (float2(ssHash(starCell + 2.3), ssHash(starCell + 5.1)) - 0.5) * 0.5;
        float twinkle = 0.55 + 0.45 * sin(u.time * (0.6 + starSeed * 1.4) + starSeed * 50.0);
        color += float3(0.75, 0.8, 1.0) * exp(-dot(offset, offset) * 90.0) * twinkle * 0.5
            * smoothstep(0.45, -0.2, p.y);
    }

    // Three curtains fill the sky: the nearest hangs low over the horizon, far ones higher,
    // fainter and slower. With the dance they leap up and their folds deepen.
    float wave = auroraBeatWave(p.x, u);
    float3 aurora = float3(0.0);
    for (int c = 0; c < 3; c++) {
        float layer = float(c);
        float x = p.x * (1.0 + layer * 0.35) + layer * 3.7;
        float drift = t * (0.035 - layer * 0.008);
        // The lower edge folds slowly; the swell deepens the folds.
        float fold = (ssFbm(float2(x * 0.7 + drift, layer * 4.1 + t * 0.02)) - 0.5)
            * (0.4 + 0.3 * u.swell + 0.3 * dance);
        float edge = 0.5 - layer * 0.21 + fold - 0.08 * dance;
        float above = edge - p.y;
        // Below the lower edge the curtain spills a faint diffuse glow toward the ground.
        float spill = exp(min(above, 0.0) / 0.2) * 0.22;
        float lower = smoothstep(-0.04, 0.015, above);
        float height = 0.42 + 0.14 * u.swell + 0.12 * dance + 0.08 * layer;
        float rise = saturate(above / height);
        float body = lower * exp(-max(above, 0.0) / height * 2.3);
        // Rays: noise stretched along the curtain, sliding slowly sideways.
        float rays = ssNoise(float2(x * 24.0 + fold * 9.0 - t * 0.1, above * 1.3 + t * 0.04));
        rays = 0.3 + (1.1 + 0.5 * dance) * pow(rays, 2.2)
            + 0.45 * ssNoise(float2(x * 55.0 - t * 0.25, layer * 7.0 + above * 2.0));
        float rim = exp(-pow(above / 0.035, 2.0)) * lower;
        // Colour by altitude: green rim, teal body, violet and pink crown.
        float3 tint = mix(float3(0.15, 1.0, 0.5), float3(0.1, 0.8, 0.85), smoothstep(0.0, 0.35, rise));
        tint = mix(tint, float3(0.55, 0.32, 1.0), smoothstep(0.3, 0.75, rise));
        tint = mix(tint, float3(1.0, 0.38, 0.72), 0.6 * smoothstep(0.7, 1.0, rise));
        tint = mix(tint, tint.gbr, 0.12 + 0.12 * sin(u.hue * 6.2831853));
        float light = body * rays + rim * 0.9 + spill * (1.0 - lower);
        aurora += tint * light * (0.45 + 0.25 * u.bass + 0.12 * breath + 0.35 * wave)
            / (1.0 + layer * 0.55);
    }
    color += aurora * (0.8 + 0.15 * u.energy);
    color = ssTonemap(color) * ssVignette(in.uv);

    // The previous frame rises a little and fades, so rays leave silky trails.
    float3 previous = ssHistory(history, in.uv + float2(0.0, 0.03 * u.frameDelta));
    color = mix(color, previous, ssHistoryKeep(u, 0.08));
    return ssFeedbackOut(color, in.position.xy);
}

// MARK: - Nebula: volumetric flight through a folded inversion fractal.

fragment ScreensaverFeedbackOut screensaverNebula(
    ScreensaverVertexOut in [[stage_in]], constant ScreensaverUniforms& u [[buffer(0)]],
    texture2d<float> history [[texture(1)]]
) {
    float2 uv = ssCentered(in.uv, u.resolution);
    float dance = ssDance(u);
    // The view breathes: the field of view narrows a little with the dance, pulling the
    // nebula toward the viewer.
    float3 dir = normalize(float3(uv * (0.95 - 0.18 * dance), 1.0));
    // The camera looks around slowly and flies a gently curving path; the swell sets the
    // speed through `flow`.
    float2x2 yaw = ssRotation(0.45 + 0.25 * sin(u.time * 0.011) + u.flow * 0.004);
    float2x2 pitch = ssRotation(0.65 + sin(u.time * 0.017) * 0.18);
    dir.xz = yaw * dir.xz;
    dir.xy = pitch * dir.xy;
    float a = u.flow * 0.008;
    float3 origin = float3(1.0, 0.5, 0.5)
        + float3(a, a * 0.6 + 0.06 * sin(a * 9.0), a * 0.4 + 0.06 * cos(a * 7.0));
    origin.xz = yaw * origin.xz;
    origin.xy = pitch * origin.xy;

    const float tile = 0.85;
    float shape = 0.53 + 0.004 * dance;
    float travel = 0.1;
    float fade = 1.0;
    float3 light = float3(0.0);
    for (int layer = 0; layer < 15; layer++) {
        float3 q = origin + travel * dir * 0.5;
        q = abs(float3(tile) - fmod(q, float3(tile * 2.0)));
        float previous = 0.0;
        float density = 0.0;
        for (int i = 0; i < 12; i++) {
            q = abs(q) / dot(q, q) - shape;
            float len = length(q);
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
        light += tint * density * 0.0012 * fade * (0.85 + 0.6 * u.mid);
        fade *= 0.73;
        travel += 0.1;
    }
    float glow = 0.8 + 0.45 * u.energy + 0.2 * u.beat + 0.1 * ssTempoPulse(u);
    float3 color = light * 0.03 * glow;
    color = mix(float3(length(color)), color, 0.85);
    color = ssTonemap(color) * ssVignette(in.uv);

    // Flying forward: the previous frame expands from the centre and fades, smoothing the
    // fractal's fine shimmer into soft streaks.
    float2 expand = (in.uv - 0.5) * (1.0 - 0.06 * u.frameDelta) + 0.5;
    color = mix(color, ssHistory(history, expand), ssHistoryKeep(u, 0.07));
    return ssFeedbackOut(color, in.position.xy);
}
