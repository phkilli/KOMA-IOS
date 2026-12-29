#include <metal_stdlib>
using namespace metal;

struct KomaShaderUniforms {
    int mode;            // 0 = Off, 1 = Fast (CAS + deband), 2 = Quality (Anime4K-inspired)
    int splitCompare;    // 0 = full frame, 1 = split-screen compare
    float splitPosition; // 0.0...1.0 across viewport width
    float videoAspect;
    float viewAspect;
    int fillMode;        // 0 = aspectFit, 1 = aspectFill
    float pad0;
    float pad1;
};

struct VertexOut {
    float4 position [[position]];
    float2 texCoord;
    float screenX;
};

vertex VertexOut komaVideoVertex(
    uint vertexID [[vertex_id]],
    constant KomaShaderUniforms &u [[buffer(0)]]
) {
    const float2 positions[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    const float2 uvs[4] = {
        float2(0.0, 1.0),
        float2(1.0, 1.0),
        float2(0.0, 0.0),
        float2(1.0, 0.0)
    };

    float2 pos = positions[vertexID];
    float videoA = max(u.videoAspect, 0.01);
    float viewA = max(u.viewAspect, 0.01);

    float2 scale = float2(1.0, 1.0);
    if (u.fillMode == 0) {
        // Aspect Fit (letterbox/pillarbox)
        if (videoA > viewA) {
            scale.y = viewA / videoA;
        } else {
            scale.x = videoA / viewA;
        }
    } else {
        // Aspect Fill (crop)
        if (videoA > viewA) {
            scale.x = videoA / viewA;
        } else {
            scale.y = viewA / videoA;
        }
    }

    float2 scaledPos = pos * scale;
    VertexOut out;
    out.position = float4(scaledPos, 0.0, 1.0);
    out.texCoord = uvs[vertexID];
    out.screenX = scaledPos.x * 0.5 + 0.5;
    return out;
}

static inline float luma(float3 c) {
    return dot(c, float3(0.299, 0.587, 0.114));
}

static inline float3 applyDeband(
    texture2d<float, access::sample> tex,
    sampler s,
    float2 uv,
    float2 px,
    float3 center
) {
    float lum = luma(center);
    if (lum > 0.24) {
        return center;
    }
    float3 d1 = tex.sample(s, uv + float2( px.x * 2.0,  px.y * 2.0)).rgb;
    float3 d2 = tex.sample(s, uv + float2(-px.x * 2.0,  px.y * 2.0)).rgb;
    float3 d3 = tex.sample(s, uv + float2( px.x * 2.0, -px.y * 2.0)).rgb;
    float3 d4 = tex.sample(s, uv + float2(-px.x * 2.0, -px.y * 2.0)).rgb;
    float3 avg = (d1 + d2 + d3 + d4) * 0.25;
    float diff = length(center - avg);
    // Blend flat dark banding while preserving dark ink lines
    float weight = smoothstep(0.032, 0.006, diff) * 0.55;
    return mix(center, avg, weight);
}

static inline float3 applyFastCAS(
    texture2d<float, access::sample> tex,
    sampler s,
    float2 uv,
    float2 px
) {
    float3 c = tex.sample(s, uv).rgb;
    float3 n = tex.sample(s, uv + float2(0.0, -px.y)).rgb;
    float3 b = tex.sample(s, uv + float2(0.0,  px.y)).rgb;
    float3 l = tex.sample(s, uv + float2(-px.x, 0.0)).rgb;
    float3 r = tex.sample(s, uv + float2( px.x, 0.0)).rgb;

    float3 debanded = applyDeband(tex, s, uv, px, c);

    float3 mn = min(debanded, min(min(n, b), min(l, r)));
    float3 mx = max(debanded, max(max(n, b), max(l, r)));

    float3 amp = clamp(min(mn, 1.0 - mx) / max(mx, float3(0.001)), 0.0, 1.0);
    amp = sqrt(amp);
    float3 w = -amp * 0.14;
    float3 sharp = (debanded + (n + b + l + r) * w) / max(float3(0.001), 1.0 + 4.0 * w);
    return clamp(sharp, 0.0, 1.0);
}

static inline float3 applyQualityAnime4K(
    texture2d<float, access::sample> tex,
    sampler s,
    float2 uv,
    float2 px
) {
    float3 tl = tex.sample(s, uv + float2(-px.x, -px.y)).rgb;
    float3 tc = tex.sample(s, uv + float2( 0.0,  -px.y)).rgb;
    float3 tr = tex.sample(s, uv + float2( px.x, -px.y)).rgb;
    float3 ml = tex.sample(s, uv + float2(-px.x,  0.0 )).rgb;
    float3 mc = tex.sample(s, uv).rgb;
    float3 mr = tex.sample(s, uv + float2( px.x,  0.0 )).rgb;
    float3 bl = tex.sample(s, uv + float2(-px.x,  px.y)).rgb;
    float3 bc = tex.sample(s, uv + float2( 0.0,   px.y)).rgb;
    float3 br = tex.sample(s, uv + float2( px.x,  px.y)).rgb;

    // 1. Dark-scene debanding before edge enhancement
    float3 base = applyDeband(tex, s, uv, px, mc);

    // 2. Sobel edge detection on luma
    float ltl = luma(tl), ltc = luma(tc), ltr = luma(tr);
    float lml = luma(ml), lmc = luma(base), lmr = luma(mr);
    float lbl = luma(bl), lbc = luma(bc), lbr = luma(br);

    float gx = (-ltl - 2.0 * lml - lbl) + (ltr + 2.0 * lmr + lbr);
    float gy = (-ltl - 2.0 * ltc - ltr) + (lbl + 2.0 * lbc + lbr);
    float gradMag = clamp(sqrt(gx * gx + gy * gy), 0.0, 1.0);

    // 3. Anime line darkening: tighten thin dark line-art strokes
    float3 minCross = min(base, min(min(tc, bc), min(ml, mr)));
    float minLuma = luma(minCross);
    float isDarkLine = smoothstep(0.08, 0.35, gradMag) * smoothstep(0.45, 0.12, minLuma);
    float3 darkened = mix(base, minCross, isDarkLine * 0.30);

    // 4. Edge-directed sharpening + anti-alias along edge tangent
    float3 blurCross = (tc + bc + ml + mr) * 0.25;
    float3 highPass = darkened - blurCross;
    float3 sharpened = darkened + highPass * (0.42 + 0.32 * gradMag);

    // 5. Clamp to local 3x3 envelope to avoid ringing halos
    float3 localMin = min(min(min(tl, tc), min(tr, ml)), min(min(base, mr), min(min(bl, bc), br)));
    float3 localMax = max(max(max(tl, tc), max(tr, ml)), max(max(base, mr), max(max(bl, bc), br)));
    sharpened = clamp(sharpened, localMin - 0.04, localMax + 0.04);

    // 6. Subtle OLED micro-contrast & anime vibrancy lift
    float3 contrasted = clamp((sharpened - 0.5) * 1.055 + 0.5, 0.0, 1.0);
    float lumOut = luma(contrasted);
    float3 finalColor = mix(float3(lumOut), contrasted, 1.06);
    return clamp(finalColor, 0.0, 1.0);
}

fragment float4 komaAnime4KFragment(
    VertexOut in [[stage_in]],
    texture2d<float, access::sample> inputTex [[texture(0)]],
    constant KomaShaderUniforms &u [[buffer(0)]]
) {
    constexpr sampler s(address::clamp_to_edge, filter::linear);
    float2 texSize = float2(float(inputTex.get_width()), float(inputTex.get_height()));
    float2 px = 1.0 / max(texSize, float2(1.0, 1.0));

    float3 origColor = inputTex.sample(s, in.texCoord).rgb;

    if (u.mode == 0) {
        return float4(origColor, 1.0);
    }

    if (u.splitCompare != 0 && in.screenX < u.splitPosition) {
        return float4(origColor, 1.0);
    }

    float3 enhanced;
    if (u.mode == 1) {
        enhanced = applyFastCAS(inputTex, s, in.texCoord, px);
    } else {
        enhanced = applyQualityAnime4K(inputTex, s, in.texCoord, px);
    }

    return float4(enhanced, 1.0);
}

// MARK: - Ambient Cinema Glow Edge Reduction Kernel (4 threads: top, bottom, left, right)
kernel void komaAmbientEdgeKernel(
    texture2d<float, access::sample> inputTex [[texture(0)]],
    device float4 *outEdgeColors [[buffer(0)]],
    uint tid [[thread_position_in_grid]]
) {
    if (tid >= 4) { return; }
    constexpr sampler s(address::clamp_to_edge, filter::linear);

    float3 sum = float3(0.0);
    const int taps = 16;

    for (int i = 0; i < taps; i++) {
        float t = (float(i) + 0.5) / float(taps);
        float2 uv;
        if (tid == 0) {
            uv = float2(t, 0.05);       // Top edge
        } else if (tid == 1) {
            uv = float2(t, 0.95);       // Bottom edge
        } else if (tid == 2) {
            uv = float2(0.05, t);       // Left edge
        } else {
            uv = float2(0.95, t);       // Right edge
        }
        sum += inputTex.sample(s, uv).rgb;
    }

    float3 avg = sum / float(taps);
    float lum = luma(avg);
    // Gently boost saturation for rich cinematic ambient glow
    float3 boosted = clamp(mix(float3(lum), avg, 1.35), 0.0, 1.0);
    outEdgeColors[tid] = float4(boosted, 1.0);
}
