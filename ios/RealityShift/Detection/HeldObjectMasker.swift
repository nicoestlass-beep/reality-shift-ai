import CoreImage
import CoreVideo
import Vision

/// Estimates the mask of the object held in a hand.
///
/// Default path (any iOS 17+ device, real time):
///   object ≈ (Vision person mask ∪ MediaPipe "others") − skin − hair − clothes, restricted to a disk
///   around the grip point given by the hand skeleton. Rationale: Vision's person segmentation
///   usually includes held items, while MediaPipe tells skin/hair/clothes apart, so what remains
///   near the fingers is the object. Works best for compact objects (phone, glass, bottle, can).
///
/// iOS 27 path (compile flag RSAI_IOS27_SEGMENTATION, see project.yml): Vision tap-to-segment
/// (`GenerateIterativeSegmentationRequest`, WWDC26 session 237) seeded at the grip point, refreshed
/// asynchronously every few frames; the default path fills the gaps. API names follow Apple's
/// session code and are UNVERIFIED until built with the iOS 27 SDK.
final class HeldObjectMasker: @unchecked Sendable {
    private var cachedSeededMask: CIImage?
    private var frameCounter = 0
    private var inFlight = false

    func mask(for hand: FrameAnalysis.Hand, masks: FrameAnalysis.Masks, pixelBuffer: CVPixelBuffer, size: CGSize) -> CIImage? {
        guard let grip = hand.gripCenter, let handSize = hand.size, handSize > 4 else { return nil }
        let extent = CGRect(origin: .zero, size: size)
        let r = handSize * 1.7
        let region = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(cgPoint: grip),
            "inputRadius0": r * 0.8, "inputRadius1": r,
            "inputColor0": CIColor.white, "inputColor1": CIColor.black,
        ])?.outputImage?.cropped(to: extent)

        refreshSeededMaskIfPossible(pixelBuffer: pixelBuffer, grip: grip, size: size)

        var base: CIImage? = cachedSeededMask
        if base == nil {
            var candidate = masks.person
            if let others = masks.others {
                candidate = candidate.map { max($0, others) } ?? others
            }
            guard var c = candidate else { return nil }
            for exclude in [masks.skin, masks.hair, masks.clothes].compactMap({ $0 }) {
                c = multiply(c, invert(exclude))
            }
            base = c
        }
        guard let b = base, let region else { return nil }
        // Threshold-ish contrast boost so partial memberships do not ghost.
        return multiply(b, region)
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.6])
            .cropped(to: extent)
    }

    private func refreshSeededMaskIfPossible(pixelBuffer: CVPixelBuffer, grip: CGPoint, size: CGSize) {
        #if RSAI_IOS27_SEGMENTATION
        if #available(iOS 27.0, *) {
            frameCounter += 1
            guard !inFlight, frameCounter % 4 == 0 else { return }
            inFlight = true
            let seed = CGPoint(x: grip.x / size.width, y: grip.y / size.height)   // normalized, lower-left origin
            let image = CIImage(cvPixelBuffer: pixelBuffer)
            Task.detached(priority: .userInitiated) { [weak self] in
                defer { self?.inFlight = false }
                do {
                    let handler = ImageRequestHandler(image)
                    let request = GenerateIterativeSegmentationRequest(seed: seed)
                    let observation = try await handler.perform(request)
                    if let pb = observation?.pixelBuffer {
                        let m = CIImage(cvPixelBuffer: pb)
                        let sx = size.width / m.extent.width, sy = size.height / m.extent.height
                        self?.cachedSeededMask = m.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
                    }
                } catch {
                    self?.cachedSeededMask = nil
                }
            }
        }
        #endif
    }

    private func invert(_ i: CIImage) -> CIImage { i.applyingFilter("CIColorInvert") }
    private func multiply(_ a: CIImage, _ b: CIImage) -> CIImage {
        a.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: b])
    }
    private func max(_ a: CIImage, _ b: CIImage) -> CIImage {
        a.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: b])
    }
}
