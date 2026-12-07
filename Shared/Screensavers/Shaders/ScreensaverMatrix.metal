// Matrix: cheerful anime code rain seen through water. Seven glyph planes float at
// different depths and drift toward the viewer. A slow sea of crossing waves refracts and
// rocks them, wave crests rise from the deep layers to the surface, and every beat sends a
// soft ring out from a point that floats across the screen. Music moves the water through
// the slow `swell` only, so nothing shakes; beats light the heads and start ripples.
#include "ScreensaverShaderCommon.h"

constant int matrixLayers = 7;
constant float matrixFar = 6.5;
constant float matrixNear = 0.55;
constant float matrixCellWidth = 0.062;
constant float matrixCellHeight = 0.078;
constant float matrixAtlasGrid = 8.0;     // glyphs per atlas row and column
constant float matrixAtlasCell = 64.0;    // pixels per atlas glyph at mip level 0
constant float matrixDepthLead = 1.4;     // seconds the deepest water runs ahead of the surface
constant float matrixRippleRise = 0.5;    // seconds a ring takes from the deepest layer up

constant float3 matrixColors[6] = {
    float3(1.00, 0.42, 0.74),  // sakura pink
    float3(0.36, 0.84, 1.00),  // sky
    float3(1.00, 0.88, 0.36),  // lemon
    float3(0.70, 0.52, 1.00),  // lavender
    float3(0.40, 1.00, 0.70),  // mint
    float3(1.00, 0.60, 0.42),  // peach
};

inline float3 matrixPastel(float t) {
    float x = fract(t) * 6.0;
    int i = int(x);
    return mix(matrixColors[i], matrixColors[(i + 1) % 6], smoothstep(0.35, 1.0, fract(x)));
}

inline float matrixGlyphInk(
    texture2d<float> atlas, sampler glyphSampler, float glyph, float2 local, float lod
) {
    float2 atlasCell = float2(fmod(glyph, matrixAtlasGrid), floor(glyph / matrixAtlasGrid));
    float2 atlasUV = (atlasCell + 0.06 + local * 0.88) / matrixAtlasGrid;
    return atlas.sample(glyphSampler, atlasUV, level(lod)).r;
}

inline float matrixGlyphSample(
    texture2d<float> atlas, sampler glyphSampler, float2 cell, float layerID, float swapTime,
    float2 local, float lod
) {
    float swapIndex = floor(swapTime);
    float fade = smoothstep(0.78, 1.0, fract(swapTime));
    float glyph = floor(ssHash(cell + float2(swapIndex, layerID)) * 64.0);
    float ink = matrixGlyphInk(atlas, glyphSampler, glyph, local, lod);
    if (fade > 0.0) {
        float next = floor(ssHash(cell + float2(swapIndex + 1.0, layerID)) * 64.0);
        ink = mix(ink, matrixGlyphInk(atlas, glyphSampler, next, local, lod), fade);
    }
    return ink;
}

inline SsWater matrixMix(SsWater a, SsWater b, float t) {
    SsWater w;
    w.height = mix(a.height, b.height, t);
    w.slope = mix(a.slope, b.slope, t);
    w.curvature = mix(a.curvature, b.curvature, t);
    w.shift = mix(a.shift, b.shift, t);
    return w;
}

fragment half4 screensaverMatrix(
    ScreensaverVertexOut in [[stage_in]], constant ScreensaverUniforms& u [[buffer(0)]],
    texture2d<float> atlas [[texture(0)]]
) {
    constexpr sampler glyphSampler(
        address::clamp_to_edge, filter::linear, mip_filter::linear);
    float2 p = ssCentered(in.uv, u.resolution);
    float breath = ssTempoPulse(u);
    float dance = ssDance(u);

    // A soap-bubble lens floats with the drifting point that sends the beat rings. It
    // swells with the dance and magnifies the rain behind it.
    float2 toBubble = p - u.drift;
    float bubbleRadius = 0.15 + 0.07 * dance;
    float bubbleDistance = length(toBubble);
    float lens = exp(-dot(toBubble, toBubble) / (bubbleRadius * bubbleRadius));
    float2 seen = p - toBubble * lens * (0.22 + 0.5 * dance);

    // The sea, sampled at the surface and at the deepest layer. Deep water runs ahead in
    // time, so crests appear below first and climb toward the viewer.
    float seaHeight = 0.7 + 0.75 * u.swell + 0.3 * dance;
    float waveTime = u.flow;
    SsWater surface = ssWaves(seen, waveTime, seaHeight);
    SsWater deep = ssWaves(seen * 0.85, waveTime + matrixDepthLead, seaHeight * 1.15);
    ssAddRipples(surface, seen, u, matrixRippleRise, 0.022);
    ssAddRipples(deep, seen, u, 0.0, 0.027);

    // Deep twilight water: indigo above, a warm violet glow below, slow light shafts from
    // the surface and a faint caustic web that follows the waves.
    float3 color = mix(float3(0.015, 0.02, 0.075), float3(0.08, 0.03, 0.12), in.uv.y);
    color += float3(0.11, 0.04, 0.12) * exp(-pow(p.x * 1.2, 2.0) - pow((in.uv.y - 1.0) * 2.5, 2.0));
    float shafts = ssNoise(float2(p.x * 5.0 + p.y * 1.6 + u.time * 0.04, u.time * 0.025));
    color += float3(0.10, 0.12, 0.22) * pow(shafts, 3.0) * smoothstep(0.55, -0.5, p.y)
        * (0.25 + 0.35 * u.swell);
    float web = pow(0.5 + 0.5 * cos(surface.height * 70.0 + deep.height * 40.0), 10.0);
    color += float3(0.16, 0.22, 0.34) * web * (0.025 + 0.03 * u.swell)
        * smoothstep(-0.6, 0.6, p.y);

    // Camera: a slow wandering sway gives parallax; the planes move toward the viewer.
    float2 sway = float2(
        sin(u.time * 0.07) * 0.45 + sin(u.time * 0.023 + 1.0) * 0.2,
        cos(u.time * 0.05) * 0.2 + sin(u.time * 0.031) * 0.08);
    float travel = u.flow * 0.08;
    float pixelsPerUnit = u.resolution.y;
    float glow = 1.0 + 0.08 * breath + 0.22 * u.treble;

    for (int i = 0; i < matrixLayers; i++) {
        float cycle = (float(i) + travel) / float(matrixLayers);
        float phase = fract(cycle);
        float layerID = floor(cycle) * float(matrixLayers) + float(i);
        float baseZ = mix(matrixFar, matrixNear, phase);
        float visibility = smoothstep(0.0, 0.22, phase) * (1.0 - smoothstep(0.82, 1.0, phase));
        if (visibility <= 0.001) continue;

        // Water at this depth: refraction grows with the water above the layer, the
        // Gerstner drift rocks glyphs in slow orbits and the height lifts the layer.
        float depth = saturate((baseZ - matrixNear) / (matrixFar - matrixNear));
        SsWater w = matrixMix(surface, deep, depth);
        float2 bend = w.shift * (0.45 + 0.6 * depth) + w.slope * (0.006 + 0.016 * depth);
        // The whole field breathes toward the viewer with the dance.
        float z = baseZ * (1.0 - 1.2 * w.height) * (1.0 - 0.05 * dance);

        float2 q = (seen + bend) * z + sway + float2(ssHash1(layerID) * 41.0, 0.0);
        float2 cell = floor(q / float2(matrixCellWidth, matrixCellHeight));
        float2 local = fract(q / float2(matrixCellWidth, matrixCellHeight));

        float columnSeed = ssHash(float2(cell.x, layerID));
        if (columnSeed > 0.58) continue;
        // Column geometry uses the layer's resting depth so the water never tears a trail.
        float rows = baseZ / matrixCellHeight;
        float top = floor((sway.y - 0.5 * baseZ) / matrixCellHeight) - 3.0;
        float trailLength = 7.0 + 15.0 * ssHash(float2(cell.x, layerID + 7.1));
        float span = rows + trailLength + 8.0;
        float speed = (2.4 + 4.0 * ssHash(float2(cell.x, layerID + 3.3))) * (0.85 + 0.25 * baseZ);
        float head = fmod(u.flow * speed + columnSeed * 97.0 * span, span);
        float behind = head - (cell.y - top);
        if (behind < -0.45 || behind > trailLength) continue;

        // The head glides from cell to cell: a cell lights up as the head approaches and
        // hands its glow to the next one instead of switching on and off.
        float arrive = smoothstep(-0.45, 0.0, behind);
        float headness = arrive * (1.0 - smoothstep(0.0, 1.6, behind));
        float trail = max(headness, pow(saturate(1.0 - behind / trailLength), 1.5)) * arrive;

        // Glyphs cross-fade on separate steady clocks for trails and heads so a passing
        // head never speeds up glyph cycling later in the session.
        float cellSeed = ssHash(cell + layerID) * 13.0;
        float cellPixels = matrixCellHeight / z * pixelsPerUnit;
        float lod = max(0.0, log2(matrixAtlasCell / max(cellPixels, 1.0)));
        float ink = matrixGlyphSample(
            atlas, glyphSampler, cell, layerID, u.time * 0.45 + cellSeed, local, lod);
        if (headness > 0.001) {
            float headInk = matrixGlyphSample(
                atlas, glyphSampler, cell, layerID + 19.3, u.time * 3.0 + cellSeed, local, lod);
            ink = mix(ink, headInk, headness);
        }

        float3 hueColor = matrixPastel(ssHash(float2(cell.x, layerID + 1.7)) + u.hue);
        float3 glyphColor = mix(hueColor, mix(float3(1.0), hueColor, 0.25), headness);
        float2 centered = local - 0.5;
        float halo = headness * exp(-dot(centered, centered) * 22.0) * (0.22 + 0.45 * u.beat);
        // Caustic focus: glyphs under converging water catch a little more light.
        float focus = 1.0 + 0.08 * clamp(-w.curvature, -2.0, 3.0);
        float depthLight = 1.15 - 0.12 * baseZ;
        float pulse = glow + (0.15 + 0.6 * headness) * u.beat + 0.12 * u.bass * headness;
        color += glyphColor * (ink * trail * 1.25 + halo) * visibility * depthLight * pulse * focus;
    }

    // The bubble's iridescent rim and a soft highlight.
    float rim = exp(-pow((bubbleDistance - bubbleRadius) / 0.012, 2.0));
    float3 film = matrixPastel(atan2(toBubble.y, toBubble.x) * 0.16 + u.time * 0.03 + u.hue);
    color += film * rim * (0.05 + 0.12 * dance);
    color += float3(0.9, 0.95, 1.0) * lens * exp(-dot(toBubble + bubbleRadius * 0.45, toBubble + bubbleRadius * 0.45) * 900.0) * 0.25;

    // Twinkling plankton sparkles, drifting with the surface and brighter with treble.
    float2 grid = (in.uv + surface.shift * 0.5) * u.resolution / 28.0;
    float2 star = floor(grid);
    float sparkleSeed = ssHash(star);
    if (sparkleSeed > 0.985) {
        float2 offset = fract(grid) - 0.5 - (float2(ssHash(star + 3.1), ssHash(star + 7.7)) - 0.5) * 0.6;
        float twinkle = 0.5 + 0.5 * sin(u.time * (1.2 + sparkleSeed * 2.5) + sparkleSeed * 40.0);
        float sparkle = exp(-dot(offset, offset) * 60.0) * twinkle * (0.25 + 0.7 * u.treble);
        color += matrixPastel(sparkleSeed * 5.0 + u.hue) * sparkle;
    }
    color = ssTonemap(color * (0.95 + 0.25 * u.energy)) * ssVignette(in.uv);
    return half4(half3(ssDither(color, in.position.xy)), 1);
}
