// Core Image Metal kernels. Built with MTL_COMPILER_FLAGS=-fcikernel / MTLLINKER_FLAGS=-cikernel
// (set in project.yml). Loaded by Kernels.swift from the default metallib.
#include <CoreImage/CoreImage.h>

extern "C" {
namespace coreimage {

constant float3 kLuma = float3(0.2126, 0.7152, 0.0722);

/// Texture-preserving recolor. Moves the region to `target` while keeping each pixel's shading
/// relative to the region's mean luminance (so pores, hair strands, fabric folds and lighting stay).
/// `strength` 0...1, `mask` white = apply.
float4 rsRecolor(sample_t src, sample_t mask, float3 target, float meanLuma, float strength) {
    float l = dot(src.rgb, kLuma);
    float ratio = clamp(l / max(meanLuma, 0.001), 0.0, 4.0);
    float3 shaded = clamp(target * ratio, 0.0, 1.0);
    // Keep a little of the original chroma variation (subsurface / reflections) for realism.
    float3 outRGB = mix(shaded, shaded + (src.rgb - l) * 0.15, 0.5);
    float a = clamp(mask.r * strength, 0.0, 1.0);
    return float4(mix(src.rgb, clamp(outRGB, 0.0, 1.0), a), src.a);
}

/// Normalized-convolution hole fill: blur(img * (1-m)) / blur(1-m). Fills a masked object with the
/// colours around it. Cheap stand-in for neural inpainting (MI-GAN / LaMa are on the roadmap).
float4 rsNormalizedFill(sample_t num, sample_t den) {
    float w = max(den.r, 0.0005);
    return float4(clamp(num.rgb / w, 0.0, 1.0), 1.0);
}

/// Multiplies an RGB image by a single-channel weight (for the numerator above).
float4 rsWeight(sample_t img, sample_t weight) {
    return float4(img.rgb * weight.r, 1.0);
}

}
}
