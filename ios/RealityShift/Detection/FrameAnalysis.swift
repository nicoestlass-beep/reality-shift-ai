import CoreGraphics
import CoreImage
import Vision

/// Everything the renderer needs about one frame. All points are in Core Image space:
/// pixels, origin bottom-left (same convention as Vision's normalized coordinates).
struct FrameAnalysis {
    struct Face {
        var bounds: CGRect
        var leftEye: [CGPoint] = []
        var rightEye: [CGPoint] = []
        var leftPupil: CGPoint?
        var rightPupil: CGPoint?
        var leftBrow: [CGPoint] = []
        var rightBrow: [CGPoint] = []
        var nose: [CGPoint] = []
        var outerLips: [CGPoint] = []
        var innerLips: [CGPoint] = []
        var contour: [CGPoint] = []     // jaw line, ear to ear
        var roll: CGFloat = 0           // radians, from the eye line

        var allPoints: [CGPoint] {
            leftEye + rightEye + [leftPupil, rightPupil].compactMap { $0 } + leftBrow + rightBrow + nose + outerLips + innerLips + contour
        }
    }

    struct Hand {
        var joints: [VNHumanHandPoseObservation.JointName: CGPoint]
        var confidence: Float
        var chirality: VNChirality

        /// Approximate palm centre: mean of wrist and the four MCP joints.
        var palmCenter: CGPoint? {
            let keys: [VNHumanHandPoseObservation.JointName] = [.wrist, .indexMCP, .middleMCP, .ringMCP, .littleMCP]
            let pts = keys.compactMap { joints[$0] }
            guard pts.count >= 3 else { return nil }
            return CGPoint(x: pts.map(\.x).reduce(0, +) / CGFloat(pts.count), y: pts.map(\.y).reduce(0, +) / CGFloat(pts.count))
        }
        /// Hand scale in pixels: wrist -> middle MCP distance.
        var size: CGFloat? {
            guard let w = joints[.wrist], let m = joints[.middleMCP] else { return nil }
            return hypot(m.x - w.x, m.y - w.y)
        }
        /// Direction wrist -> fingers, radians.
        var angle: CGFloat? {
            guard let w = joints[.wrist], let m = joints[.middleMCP] else { return nil }
            return atan2(m.y - w.y, m.x - w.x)
        }
        /// Centre of the grip: between thumb tip and index/middle PIP, where held objects sit.
        var gripCenter: CGPoint? {
            let keys: [VNHumanHandPoseObservation.JointName] = [.thumbTip, .indexPIP, .middlePIP, .indexTip]
            let pts = keys.compactMap { joints[$0] }
            guard pts.count >= 2 else { return palmCenter }
            return CGPoint(x: pts.map(\.x).reduce(0, +) / CGFloat(pts.count), y: pts.map(\.y).reduce(0, +) / CGFloat(pts.count))
        }
    }

    /// Masks: single-channel CIImages at frame size (white = class present), feathered.
    struct Masks {
        var person: CIImage?
        var hair: CIImage?
        var faceSkin: CIImage?
        var bodySkin: CIImage?
        var clothes: CIImage?
        var others: CIImage?
        var heldObject: CIImage?

        var skin: CIImage? {
            switch (faceSkin, bodySkin) {
            case let (f?, b?): return f.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: b])
            case let (f?, nil): return f
            case let (nil, b?): return b
            default: return nil
            }
        }
    }

    var size: CGSize
    var timestamp: Double
    var face: Face?
    var hands: [Hand] = []
    var masks = Masks()
    var timings: [String: Double] = [:]   // stage -> milliseconds (measured on device)
}

/// What detections the current render plan needs; detection skips everything else.
struct DetectionNeeds: Equatable {
    var face = false
    var hands = false
    var personMask = false
    var multiclass = false
    var heldObject = false

    var isEmpty: Bool { !(face || hands || personMask || multiclass || heldObject) }
}
