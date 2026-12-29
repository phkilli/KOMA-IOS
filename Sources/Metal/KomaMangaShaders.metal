#include <metal_stdlib>
using namespace metal;

struct KomaMangaShaderParams {
    int mode; // 0 = Off, 1 = Smart OLED Dark, 2 = Warm E-Ink Paper, 3 = Screentone De-Moire
    float strength;
};

static inline float mangaLuma(float3 c) {
    return dot(c, float3(0.299, 0.587, 0.114));
}

kernel void komaMangaFilterKernel(
    texture2d<float, access::read> inTex [[texture(0)]],
    texture2d<float, access::write> outTex [[texture(1)]],
    constant KomaMangaShaderParams &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = outTex.get_width();
    uint h = outTex.get_height();
    if (gid.x >= w || gid.y >= h) { return; }

    float4 orig = inTex.read(gid);
    float3 c = orig.rgb;

    if (p.mode == 1) {
        // Smart OLED Dark Mode: invert neutral paper/gutters to pure #000000 while keeping colored art/skin natural!
        float maxC = max(c.r, max(c.g, c.b));
        float minC = min(c.r, min(c.g, c.b));
        float sat = (maxC > 0.001) ? ((maxC - minC) / maxC) : 0.0;
        float colorMask = smoothstep(0.14, 0.34, sat);

        float3 inverted = float3(1.0) - c;
        // Crush inverted near-black paper backgrounds cleanly to true OLED #000000
        inverted = clamp((inverted - 0.06) / 0.94, 0.0, 1.0);
        // Slightly dim saturated panels for OLED comfort without altering hue
        float3 naturalColor = c * 0.92;
        float3 blended = mix(inverted, naturalColor, colorMask);
        outTex.write(float4(mix(c, blended, p.strength), orig.a), gid);
        return;
    }

    if (p.mode == 2) {
        // Warm E-Ink Paper Filter: low-eye-strain warm cream + soft highlight roll-off
        float3 warm = c * float3(1.0, 0.94, 0.84);
        warm = warm / (warm + float3(0.08)) * 1.04;
        outTex.write(float4(clamp(mix(c, warm, p.strength), 0.0, 1.0), orig.a), gid);
        return;
    }

    if (p.mode == 3) {
        // Screentone De-Moire Cleaner: edge-preserving 3x3 bilateral filter on halftone dots
        float centerLum = mangaLuma(c);
        float3 sum = float3(0.0);
        float wSum = 0.0;
        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                uint2 coord = uint2(
                    clamp(int(gid.x) + dx, 0, int(w) - 1),
                    clamp(int(gid.y) + dy, 0, int(h) - 1)
                );
                float3 sampleRGB = inTex.read(coord).rgb;
                float diff = abs(mangaLuma(sampleRGB) - centerLum);
                float weight = exp(-diff * diff * 28.0);
                sum += sampleRGB * weight;
                wSum += weight;
            }
        }
        float3 smoothed = sum / max(wSum, 0.0001);
        outTex.write(float4(mix(c, smoothed, p.strength), orig.a), gid);
        return;
    }

    outTex.write(orig, gid);
}
