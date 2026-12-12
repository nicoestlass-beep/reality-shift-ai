import CoreGraphics
import CoreImage
import RSCore

/// 2D overlays anchored on stabilized face landmarks. Drawn with Core Graphics into a small
/// canvas around the face only (not the full frame), then placed with Core Image.
enum Overlays {
    private static func canvas(around face: FrameAnalysis.Face, extent: CGRect, scale: CGFloat = 1.6) -> CGRect {
        let b = face.bounds
        let w = b.width * scale, h = b.height * scale
        return CGRect(x: b.midX - w / 2, y: b.midY - h / 2, width: w, height: h).integral.intersection(extent)
    }

    private static func draw(_ rect: CGRect, gray: Bool, _ body: (CGContext) -> Void) -> CIImage? {
        guard rect.width >= 4, rect.height >= 4 else { return nil }
        let w = Int(rect.width), h = Int(rect.height)
        let space = gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
        let info = gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: info) else { return nil }
        // CG and CI share a bottom-left origin: only translate.
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        body(ctx)
        guard let cg = ctx.makeImage() else { return nil }
        return CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
    }

    private static func path(_ pts: [CGPoint]) -> CGPath? {
        guard pts.count >= 3 else { return nil }
        let p = CGMutablePath()
        p.addLines(between: pts)
        p.closeSubpath()
        return p
    }

    static func centroid(_ pts: [CGPoint]) -> CGPoint? {
        guard !pts.isEmpty else { return nil }
        return CGPoint(x: pts.map(\.x).reduce(0, +) / CGFloat(pts.count), y: pts.map(\.y).reduce(0, +) / CGFloat(pts.count))
    }

    // MARK: Lips (mask = outer lips minus inner mouth opening)
    static func lipsMask(face: FrameAnalysis.Face, extent: CGRect) -> CIImage? {
        guard let outer = path(face.outerLips) else { return nil }
        let rect = canvas(around: face, extent: extent)
        let full = CIImage(color: .black).cropped(to: extent)
        guard let mask = draw(rect, gray: true, { ctx in
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.addPath(outer); ctx.fillPath()
            if let inner = path(face.innerLips) { ctx.setFillColor(gray: 0, alpha: 1); ctx.addPath(inner); ctx.fillPath() }
        }) else { return nil }
        return mask.applyingGaussianBlur(sigma: 1.5).composited(over: full).cropped(to: extent)
    }

    // MARK: Blush + eyeliner
    static func makeupOverlay(face: FrameAnalysis.Face, makeup: LocalRenderPlan.Makeup, extent: CGRect) -> CIImage? {
        let rect = canvas(around: face, extent: extent)
        let fw = face.bounds.width, fh = face.bounds.height
        let center = CGPoint(x: face.bounds.midX, y: face.bounds.midY)
        return draw(rect, gray: false) { ctx in
            if makeup.blushOpacity > 0 {
                for eye in [face.leftEye, face.rightEye] {
                    guard let c = centroid(eye) else { continue }
                    let outward: CGFloat = c.x < center.x ? -1 : 1
                    let cheek = CGPoint(x: c.x + outward * fw * 0.06, y: c.y - fh * 0.22)
                    let colors = [CGColor(red: 0.93, green: 0.42, blue: 0.48, alpha: makeup.blushOpacity),
                                  CGColor(red: 0.93, green: 0.42, blue: 0.48, alpha: 0)] as CFArray
                    if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                        ctx.drawRadialGradient(g, startCenter: cheek, startRadius: 0, endCenter: cheek, endRadius: fw * 0.14, options: [])
                    }
                }
            }
            if makeup.eyelinerOpacity > 0 {
                ctx.setStrokeColor(CGColor(red: 0.12, green: 0.07, blue: 0.05, alpha: makeup.eyelinerOpacity))
                ctx.setLineWidth(max(1.5, fw * 0.008)); ctx.setLineCap(.round); ctx.setLineJoin(.round)
                for eye in [face.leftEye, face.rightEye] {
                    guard let c = centroid(eye) else { continue }
                    let upper = eye.filter { $0.y >= c.y }.sorted { $0.x < $1.x }
                    guard upper.count >= 2 else { continue }
                    ctx.addLines(between: upper); ctx.strokePath()
                }
            }
        }
    }

    // MARK: Glasses / sunglasses
    static func eyewear(kind: String, face: FrameAnalysis.Face, extent: CGRect) -> CIImage? {
        guard let l = face.leftPupil ?? centroid(face.leftEye), let r = face.rightPupil ?? centroid(face.rightEye) else { return nil }
        let ipd = hypot(r.x - l.x, r.y - l.y)
        guard ipd > 8 else { return nil }
        let rect = canvas(around: face, extent: extent, scale: 1.8)
        let sun = kind == "sunglasses"
        return draw(rect, gray: false) { ctx in
            let mid = CGPoint(x: (l.x + r.x) / 2, y: (l.y + r.y) / 2)
            ctx.translateBy(x: mid.x, y: mid.y)
            ctx.rotate(by: face.roll)
            let lw = ipd * 0.82, lh = ipd * (sun ? 0.6 : 0.5)
            let lenses = [CGRect(x: -ipd / 2 - lw / 2, y: -lh / 2, width: lw, height: lh),
                          CGRect(x: ipd / 2 - lw / 2, y: -lh / 2, width: lw, height: lh)]
            for lens in lenses {
                let p = CGPath(roundedRect: lens, cornerWidth: lh * 0.35, cornerHeight: lh * 0.35, transform: nil)
                if sun {
                    ctx.setFillColor(CGColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 0.82))
                    ctx.addPath(p); ctx.fillPath()
                    // soft reflection
                    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.10))
                    ctx.fill(CGRect(x: lens.minX + lw * 0.15, y: lens.midY, width: lw * 0.3, height: lh * 0.25))
                } else {
                    ctx.setFillColor(CGColor(red: 0.9, green: 0.95, blue: 1, alpha: 0.06))
                    ctx.addPath(p); ctx.fillPath()
                }
                ctx.setStrokeColor(CGColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 0.95))
                ctx.setLineWidth(max(2, ipd * 0.055))
                ctx.addPath(p); ctx.strokePath()
            }
            // bridge + temples
            ctx.setLineWidth(max(2, ipd * 0.05))
            ctx.move(to: CGPoint(x: -ipd / 2 + lw / 2, y: lh * 0.15)); ctx.addLine(to: CGPoint(x: ipd / 2 - lw / 2, y: lh * 0.15))
            ctx.move(to: CGPoint(x: -ipd / 2 - lw / 2, y: lh * 0.2)); ctx.addLine(to: CGPoint(x: -ipd * 1.15, y: lh * 0.25))
            ctx.move(to: CGPoint(x: ipd / 2 + lw / 2, y: lh * 0.2)); ctx.addLine(to: CGPoint(x: ipd * 1.15, y: lh * 0.25))
            ctx.strokePath()
        }
    }
}

/// Radial geometry warps around landmarks (CIBumpDistortion). Intentionally conservative.
enum Warps {
    static func apply(_ warps: [String: Double], face: FrameAnalysis.Face, to image: CIImage) -> CIImage {
        var img = image
        let fw = face.bounds.width
        func bump(_ c: CGPoint, radius: CGFloat, scale: Double) {
            guard radius > 2, abs(scale) > 0.01 else { return }
            img = img.applyingFilter("CIBumpDistortion", parameters: [
                kCIInputCenterKey: CIVector(cgPoint: c), kCIInputRadiusKey: radius, kCIInputScaleKey: scale,
            ])
        }
        for (feature, v) in warps {
            switch feature {
            case "eyes":
                for p in [face.leftPupil, face.rightPupil].compactMap({ $0 }) { bump(p, radius: fw * 0.14, scale: 0.35 * v) }
            case "nose":
                if let c = Overlays.centroid(face.nose) { bump(c, radius: fw * 0.16, scale: 0.45 * v) }
            case "lips":
                if let c = Overlays.centroid(face.outerLips) { bump(c, radius: fw * 0.2, scale: 0.3 * v) }
            case "jaw", "faceWidth":
                let n = face.contour.count
                if n >= 6 {
                    for idx in [n / 5, n - 1 - n / 5] { bump(face.contour[idx], radius: fw * 0.3, scale: (feature == "jaw" ? 0.3 : 0.4) * v) }
                }
            case "cheekbones":
                for eye in [face.leftEye, face.rightEye] {
                    if let c = Overlays.centroid(eye) { bump(CGPoint(x: c.x, y: c.y - face.bounds.height * 0.15), radius: fw * 0.15, scale: 0.25 * v) }
                }
            default:
                break   // brows etc.: generative tier only
            }
        }
        return img.cropped(to: image.extent)
    }
}
