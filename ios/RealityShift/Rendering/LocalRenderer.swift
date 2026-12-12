import CoreImage
import QuartzCore
import RSCore
import UIKit

/// Executes a `LocalRenderPlan` on one camera frame, entirely on device (GPU via Core Image).
/// Order: colour edits (skin, hair, clothes, makeup) -> held object -> geometry warps -> overlays.
final class LocalRenderer: @unchecked Sendable {
    let context: CIContext
    private var meters: [String: (luma: Double, frame: Int)] = [:]
    private var frameIndex = 0
    private let spriteCache = NSCache<NSString, CIImage>()

    init(context: CIContext) { self.context = context }

    func render(_ frame: CIImage, analysis a: FrameAnalysis, plan: LocalRenderPlan) -> CIImage {
        frameIndex += 1
        guard !plan.isEmpty else { return frame }
        var img = frame
        let extent = frame.extent

        // 1. Skin tone (face + body skin; falls back to nothing without the multiclass model)
        if let skinMask = a.masks.skin, let target = skinTarget(plan.skin, image: frame, mask: skinMask) {
            let mean = meanLuma("skin", image: frame, mask: skinMask)
            img = Kernels.recolor(img, mask: skinMask, target: target, meanLuma: mean, strength: 0.9)
        }
        // 2. Hair colour
        if let c = plan.hairColor, let m = a.masks.hair {
            img = Kernels.recolor(img, mask: m, target: c, meanLuma: meanLuma("hair", image: frame, mask: m), strength: 0.85)
        }
        // 3. Clothes colour
        if let c = plan.clothesColor, let m = a.masks.clothes {
            img = Kernels.recolor(img, mask: m, target: c, meanLuma: meanLuma("clothes", image: frame, mask: m), strength: 0.9)
        }
        // 4. Makeup (lips recolor + blush/eyeliner overlay)
        if let mk = plan.makeup, let face = a.face {
            if let lips = Overlays.lipsMask(face: face, extent: extent) {
                img = Kernels.recolor(img, mask: lips, target: mk.lipColor,
                                      meanLuma: max(0.02, mk.lipColor.linear.luma), strength: mk.lipOpacity)
            }
            if let overlay = Overlays.makeupOverlay(face: face, makeup: mk, extent: extent) {
                img = overlay.composited(over: img)
            }
        }
        // 5. Held object
        if let ho = plan.handObject, let hand = a.hands.first, let objMask = a.masks.heldObject {
            img = renderHandObject(ho, image: img, original: frame, hand: hand, objectMask: objMask, masks: a.masks)
        } else if let ho = plan.handObject, ho.action == .add, let hand = a.hands.first {
            img = renderHandObject(ho, image: img, original: frame, hand: hand, objectMask: nil, masks: a.masks)
        }
        // 6. Face geometry (simple radial warps; a mesh warp is on the roadmap)
        if !plan.faceWarps.isEmpty, let face = a.face {
            img = Warps.apply(plan.faceWarps, face: face, to: img)
        }
        // 7. Eyewear
        if let kind = plan.eyewear, let face = a.face, let overlay = Overlays.eyewear(kind: kind, face: face, extent: extent) {
            img = overlay.composited(over: img)
        }
        return img.cropped(to: extent)
    }

    // MARK: - Hand object

    private func renderHandObject(_ ho: LocalRenderPlan.HandObjectPlan, image: CIImage, original: CIImage,
                                  hand: FrameAnalysis.Hand, objectMask: CIImage?, masks: FrameAnalysis.Masks) -> CIImage {
        var img = image
        let extent = image.extent
        switch ho.action {
        case .recolor:
            if let c = ho.color, let m = objectMask {
                img = Kernels.recolor(img, mask: m, target: c, meanLuma: meanLuma("object", image: original, mask: m), strength: 1)
            }
            return img
        case .remove, .replace:
            if let m = objectMask {
                let grown = m.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 6]).cropped(to: extent)
                img = Kernels.fill(img, mask: grown, radius: max(12, Double(hand.size ?? 40) * 0.6))
            }
        case .add:
            break
        }
        guard ho.action != .remove, let emoji = ho.emoji, let grip = hand.gripCenter, let size = hand.size,
              let sprite = sprite(for: emoji) else { return img }
        // Upright object, slightly following the hand's tilt, scaled to the hand.
        let height = size * 2.0
        let scale = height / sprite.extent.height
        let tilt = ((hand.angle ?? .pi / 2) - .pi / 2) * 0.35
        let placed = sprite
            .transformed(by: CGAffineTransform(translationX: -sprite.extent.midX, y: -sprite.extent.midY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(rotationAngle: tilt))
            .transformed(by: CGAffineTransform(translationX: grip.x, y: grip.y))
        img = placed.composited(over: img)
        // Fingers back in front of the inserted object: original skin pixels near the hand.
        if let skin = masks.bodySkin {
            let region = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(cgPoint: grip), "inputRadius0": size * 1.6, "inputRadius1": size * 1.9,
                "inputColor0": CIColor.white, "inputColor1": CIColor.black,
            ])?.outputImage?.cropped(to: extent)
            if let region {
                let fingers = skin.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: region])
                img = original.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: fingers,
                ])
            }
        }
        return img
    }

    private func sprite(for emoji: String) -> CIImage? {
        if let cached = spriteCache.object(forKey: emoji as NSString) { return cached }
        let side: CGFloat = 256
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let ui = renderer.image { _ in
            (emoji as NSString).draw(in: CGRect(x: 0, y: 8, width: side, height: side),
                                     withAttributes: [.font: UIFont.systemFont(ofSize: side * 0.85)])
        }
        guard let cg = ui.cgImage else { return nil }
        let ci = CIImage(cgImage: cg)
        spriteCache.setObject(ci, forKey: emoji as NSString)
        return ci
    }

    // MARK: - Measurements (GPU readback every 15 frames per region, cached in between)

    private func meanLuma(_ key: String, image: CIImage, mask: CIImage) -> Double {
        if let m = meters[key], frameIndex - m.frame < 15 { return m.luma }
        let masked = image.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: mask])
        let num = average(masked)
        let den = average(mask)
        let luma = den > 0.01 ? max(0.02, num / den) : 0.5
        meters[key] = (luma, frameIndex)
        return luma
    }

    private func average(_ image: CIImage) -> Double {
        guard let avg = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: image, kCIInputExtentKey: CIVector(cgRect: image.extent),
        ])?.outputImage else { return 0 }
        var px = [Float](repeating: 0, count: 4)
        context.render(avg, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBAf, colorSpace: nil)
        return Double(0.2126 * px[0] + 0.7152 * px[1] + 0.0722 * px[2])
    }

    private func skinTarget(_ target: LocalRenderPlan.SkinTarget?, image: CIImage, mask: CIImage) -> RGB? {
        switch target {
        case .absolute(_, let color): return color
        case .relative(let steps):
            // Estimate the current Monk level from measured luminance, then shift.
            let current = meanLuma("skin", image: image, mask: mask)
            let scale = LocalRenderPlan.monkScale.compactMap(RGB.init(hex:))
            let nearest = scale.enumerated().min { abs($0.element.linear.luma - current) < abs($1.element.linear.luma - current) }?.offset ?? 4
            let idx = max(0, min(9, nearest + steps))
            return scale[idx]
        case nil: return nil
        }
    }
}
