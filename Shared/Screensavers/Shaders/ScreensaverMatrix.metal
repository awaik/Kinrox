// Matrix: cheerful anime code rain in depth. Seven glyph planes drift toward the viewer;
// every column carries its own pastel hue, heads flash on beats and bass speeds the rain.
#include "ScreensaverShaderCommon.h"

constant int matrixLayers = 7;
constant float matrixFar = 6.5;
constant float matrixNear = 0.55;
constant float matrixCellWidth = 0.062;
constant float matrixCellHeight = 0.078;
constant float matrixAtlasGrid = 8.0;     // glyphs per atlas row and column
constant float matrixAtlasCell = 64.0;    // pixels per atlas glyph at mip level 0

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
    return mix(matrixColors[i], matrixColors[(i + 1) % 6], smoothstep(0.8, 1.0, fract(x)));
}

fragment half4 screensaverMatrix(
    ScreensaverVertexOut in [[stage_in]], constant ScreensaverUniforms& u [[buffer(0)]],
    texture2d<float> atlas [[texture(0)]]
) {
    constexpr sampler glyphSampler(
        address::clamp_to_edge, filter::linear, mip_filter::linear);
    float2 p = ssCentered(in.uv, u.resolution);
    // Soft twilight sky: indigo at the top, a warm violet glow near the floor.
    float3 color = mix(float3(0.02, 0.02, 0.075), float3(0.09, 0.03, 0.13), in.uv.y);
    color += float3(0.12, 0.04, 0.12) * exp(-pow(p.x * 1.2, 2.0) - pow((in.uv.y - 1.0) * 2.5, 2.0));

    // Camera: gentle sway gives parallax; the planes move toward the viewer with the music.
    float2 sway = float2(sin(u.time * 0.07) * 0.55, cos(u.time * 0.05) * 0.25);
    float travel = u.flow * 0.11;
    float pixelsPerUnit = u.resolution.y;

    for (int i = 0; i < matrixLayers; i++) {
        float cycle = (float(i) + travel) / float(matrixLayers);
        float phase = fract(cycle);
        float layerID = floor(cycle) * float(matrixLayers) + float(i);
        float z = mix(matrixFar, matrixNear, phase);
        float visibility = smoothstep(0.0, 0.22, phase) * (1.0 - smoothstep(0.82, 1.0, phase));
        if (visibility <= 0.001) continue;

        float2 q = p * z + sway + float2(ssHash1(layerID) * 41.0, 0.0);
        float2 cell = floor(q / float2(matrixCellWidth, matrixCellHeight));
        float2 local = fract(q / float2(matrixCellWidth, matrixCellHeight));

        float columnSeed = ssHash(float2(cell.x, layerID));
        if (columnSeed > 0.58) continue;
        float rows = z / matrixCellHeight;
        float top = floor((sway.y - 0.5 * z) / matrixCellHeight) - 3.0;
        float trailLength = 7.0 + 15.0 * ssHash(float2(cell.x, layerID + 7.1));
        float span = rows + trailLength + 8.0;
        float speed = (3.0 + 5.0 * ssHash(float2(cell.x, layerID + 3.3))) * (0.85 + 0.25 * z);
        float head = fmod(u.flow * speed + columnSeed * 97.0 * span, span);
        float behind = head - (cell.y - top);
        if (behind < 0.0 || behind > trailLength) continue;

        bool isHead = behind < 1.0;
        float trail = isHead ? 1.0 : pow(1.0 - behind / trailLength, 1.5);
        float swap = floor(u.time * (isHead ? 9.0 : 1.3) + ssHash(cell + layerID) * 13.0);
        float glyph = floor(ssHash(cell + float2(swap, layerID)) * 64.0);
        float2 atlasCell = float2(fmod(glyph, matrixAtlasGrid), floor(glyph / matrixAtlasGrid));
        float2 atlasUV = (atlasCell + 0.06 + local * 0.88) / matrixAtlasGrid;
        float cellPixels = matrixCellHeight / z * pixelsPerUnit;
        float lod = max(0.0, log2(matrixAtlasCell / max(cellPixels, 1.0)));
        float ink = atlas.sample(glyphSampler, atlasUV, level(lod)).r;

        float3 hueColor = matrixPastel(ssHash(float2(cell.x, layerID + 1.7)) + u.hue);
        float3 glyphColor = isHead ? mix(float3(1.0), hueColor, 0.25) : hueColor;
        float2 centered = local - 0.5;
        float halo = isHead ? exp(-dot(centered, centered) * 24.0) * (0.25 + 0.7 * u.beat) : 0.0;
        float depthLight = 1.15 - 0.12 * z;
        float pulse = 1.0 + (isHead ? 1.2 : 0.35) * u.beat + 0.4 * u.treble;
        color += glyphColor * (ink * trail * 1.25 + halo) * visibility * depthLight * pulse;
    }

    // Twinkling sparkles, brighter with treble.
    float2 grid = in.uv * u.resolution / 28.0;
    float2 star = floor(grid);
    float sparkleSeed = ssHash(star);
    if (sparkleSeed > 0.985) {
        float2 offset = fract(grid) - 0.5 - (float2(ssHash(star + 3.1), ssHash(star + 7.7)) - 0.5) * 0.6;
        float twinkle = 0.5 + 0.5 * sin(u.time * (2.0 + sparkleSeed * 4.0) + sparkleSeed * 40.0);
        float sparkle = exp(-dot(offset, offset) * 60.0) * twinkle * (0.25 + 0.9 * u.treble);
        color += matrixPastel(sparkleSeed * 5.0 + u.hue) * sparkle;
    }
    color = ssTonemap(color * (0.95 + 0.35 * u.energy)) * ssVignette(in.uv);
    return half4(half3(ssDither(color, in.position.xy)), 1);
}
