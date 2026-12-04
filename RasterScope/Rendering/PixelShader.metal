#include <metal_stdlib>
using namespace metal;

struct CanvasUniforms {
    float4 viewportAndImage; // (viewWidthPx, viewHeightPx, imageWidth, imageHeight)
    float4 transform;        // (panOffsetXPx, panOffsetYPx, zoomPhysicalPxPerImgPx, splitRatio)
    float4 options;          // (samplingModeRaw, showGridFloat, backdropModeRaw, checkerSizePx)
    float4 reserved;         // (pixelGridAlpha, screenScale, 0, 0)
};

struct VertexOut {
    float4 position [[position]];
};

vertex VertexOut rasterVertex(uint vid [[vertex_id]]) {
    VertexOut out;
    float2 pos = float2((vid << 1) & 2, vid & 2) * 2.0 - 1.0;
    out.position = float4(pos, 0.0, 1.0);
    return out;
}

static float3 resolveBackdrop(float2 screenPx, int mode, float checkerSizePx) {
    if (mode == 2) {
        return float3(0.0, 0.0, 0.0);
    }
    if (mode == 3) {
        return float3(1.0, 1.0, 1.0);
    }
    if (mode == 1) {
        float size = max(4.0, checkerSizePx);
        int cx = int(floor(screenPx.x / size));
        int cy = int(floor(screenPx.y / size));
        bool even = ((cx + cy) & 1) == 0;
        return even ? float3(0.16, 0.17, 0.21) : float3(0.24, 0.25, 0.30);
    }
    // Darkroom default (#121216)
    return float3(0.071, 0.071, 0.086);
}

fragment float4 rasterFragment(
    VertexOut in [[stage_in]],
    constant CanvasUniforms &u [[buffer(0)]],
    texture2d<float, access::sample> colorTexture [[texture(0)]]
) {
    float2 screenPx = in.position.xy;
    float viewW = max(1.0, u.viewportAndImage.x);
    float viewH = max(1.0, u.viewportAndImage.y);
    float imgW = max(1.0, u.viewportAndImage.z);
    float imgH = max(1.0, u.viewportAndImage.w);

    float offsetX = u.transform.x;
    float offsetY = u.transform.y;
    float zoom = max(0.01, u.transform.z);
    float splitRatio = clamp(u.transform.w, 0.0, 1.0);

    int samplingMode = int(round(u.options.x));
    bool showGrid = u.options.y > 0.5;
    int backdropMode = int(round(u.options.z));
    float checkerSizePx = u.options.w;
    float gridAlpha = clamp(u.reserved.x, 0.0, 1.0);

    float3 backdropRGB = resolveBackdrop(screenPx, backdropMode, checkerSizePx);

    float imgX = imgW * 0.5 + (screenPx.x - viewW * 0.5 - offsetX) / zoom;
    float imgY = imgH * 0.5 + (screenPx.y - viewH * 0.5 - offsetY) / zoom;

    float splitX = splitRatio * viewW;
    bool insideImage = (imgX >= 0.0 && imgX < imgW && imgY >= 0.0 && imgY < imgH);

    float3 outRGB = backdropRGB;

    if (insideImage) {
        bool useLinear = (samplingMode == 2) || (samplingMode == 1 && screenPx.x >= splitX);
        float4 texel;

        if (useLinear) {
            constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
            float2 uv = float2(imgX / imgW, imgY / imgH);
            texel = colorTexture.sample(linearSampler, uv);
        } else {
            uint px = min(uint(max(0.0f, floor(imgX))), uint(imgW) - 1u);
            uint py = min(uint(max(0.0f, floor(imgY))), uint(imgH) - 1u);
            texel = colorTexture.read(uint2(px, py));
        }

        outRGB = mix(backdropRGB, texel.rgb, texel.a);

        // Crisp 1-physical-pixel grid overlay along exact image pixel boundaries.
        if (showGrid && zoom >= 6.0) {
            float prevImgX = imgX - (1.0 / zoom);
            float prevImgY = imgY - (1.0 / zoom);
            bool onVerticalEdge = (prevImgX >= 0.0) && (floor(imgX) != floor(prevImgX));
            bool onHorizontalEdge = (prevImgY >= 0.0) && (floor(imgY) != floor(prevImgY));

            if (onVerticalEdge || onHorizontalEdge) {
                float luma = dot(outRGB, float3(0.299, 0.587, 0.114));
                float3 gridTint = (luma > 0.55) ? float3(0.0, 0.0, 0.0) : float3(1.0, 1.0, 1.0);
                outRGB = mix(outRGB, gridTint, gridAlpha);
            }
        }
    }

    // Crisp split-screen divider line in compare mode.
    if (samplingMode == 1 && abs(screenPx.x - splitX) <= 1.25) {
        outRGB = float3(0.28, 0.82, 0.98);
    }

    return float4(outRGB, 1.0);
}
