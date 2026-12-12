import CoreImage
import RSCore

/// Swift wrappers around RSKernels.ci.metal.
enum Kernels {
    private static let library: Data? = {
        guard let url = Bundle.main.url(forResource: "default", withExtension: "metallib") else { return nil }
        return try? Data(contentsOf: url)
    }()
    private static func kernel(_ name: String) -> CIColorKernel? {
        guard let data = library else { return nil }
        return try? CIColorKernel(functionName: name, fromMetalLibraryData: data)
    }
    static let recolorKernel = kernel("rsRecolor")
    static let fillKernel = kernel("rsNormalizedFill")
    static let weightKernel = kernel("rsWeight")

    static var available: Bool { recolorKernel != nil && fillKernel != nil && weightKernel != nil }

    static func recolor(_ image: CIImage, mask: CIImage, target: RGB, meanLuma: Double, strength: Double) -> CIImage {
        guard let k = recolorKernel else { return image }
        let t = target.linear   // Core Image works in linear light; palette values are sRGB-encoded
        return k.apply(extent: image.extent, arguments: [
            image, mask, CIVector(x: t.r, y: t.g, z: t.b), Float(meanLuma), Float(strength),
        ]) ?? image
    }

    /// Removes the masked region by filling it from its surroundings.
    static func fill(_ image: CIImage, mask: CIImage, radius: Double) -> CIImage {
        guard let fk = fillKernel, let wk = weightKernel else { return image }
        let keep = mask.applyingFilter("CIColorInvert")
        guard let weighted = wk.apply(extent: image.extent, arguments: [image, keep]) else { return image }
        let num = weighted.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: image.extent)
        let den = keep.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: image.extent)
        guard let filled = fk.apply(extent: image.extent, arguments: [num, den]) else { return image }
        return filled.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: mask,
        ])
    }
}

extension RGB {
    /// sRGB transfer function decoded (Core Image's default working space is linear).
    var linear: RGB {
        func f(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return RGB(r: f(r), g: f(g), b: f(b))
    }
}
