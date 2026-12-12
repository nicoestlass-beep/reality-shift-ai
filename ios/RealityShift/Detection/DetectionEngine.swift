import CoreImage
import QuartzCore
import RSCore
import Vision

/// Runs only the detectors the current render plan needs, on the camera queue, and stabilizes
/// the results over time (One Euro filter on landmarks, exponential smoothing on masks).
final class DetectionEngine: @unchecked Sendable {
    private let faceRequest = VNDetectFaceLandmarksRequest()
    private let handRequest: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 2
        return r
    }()
    private let personRequest: VNGeneratePersonSegmentationRequest = {
        let r = VNGeneratePersonSegmentationRequest()
        r.qualityLevel = .balanced            // .accurate is too slow for live video
        r.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return r
    }()
    private let multiclass = MultiClassSegmenter()
    private let objectMasker = HeldObjectMasker()

    private var faceFilter = PointSetFilter(minCutoff: 1.5, beta: 0.04)
    private var handFilters: [PointSetFilter] = [PointSetFilter(), PointSetFilter()]
    private let personEMA = MaskEMA()
    /// 0 = no temporal smoothing, 1 = frozen. 0.45 removes flicker without visible trailing at 30 fps.
    var maskSmoothing: Double = 0.45 {
        didSet { personEMA.retain = maskSmoothing; multiclass.smoothing = maskSmoothing }
    }

    var multiclassAvailable: Bool { multiclass.isAvailable }

    func analyze(_ pixelBuffer: CVPixelBuffer, timestamp: Double, needs: DetectionNeeds) -> FrameAnalysis {
        let size = CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
        var analysis = FrameAnalysis(size: size, timestamp: timestamp)
        guard !needs.isEmpty else { return analysis }

        var requests: [VNRequest] = []
        if needs.face { requests.append(faceRequest) }
        if needs.hands || needs.heldObject { requests.append(handRequest) }
        let wantsPerson = needs.personMask || needs.heldObject
        if wantsPerson { requests.append(personRequest) }

        let t0 = CACurrentMediaTime()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up)
        do { try handler.perform(requests) } catch { return analysis }
        analysis.timings["vision"] = (CACurrentMediaTime() - t0) * 1000

        if needs.face, let obs = faceRequest.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) {
            analysis.face = makeFace(obs, size: size, timestamp: timestamp)
        } else {
            faceFilter.reset()
        }
        if needs.hands || needs.heldObject {
            let hands = (handRequest.results ?? []).prefix(2)
            analysis.hands = hands.enumerated().compactMap { i, obs in makeHand(obs, index: i, size: size, timestamp: timestamp) }
            if analysis.hands.isEmpty { handFilters = [PointSetFilter(), PointSetFilter()] }
        }
        var masks = FrameAnalysis.Masks()
        if wantsPerson, let pb = personRequest.results?.first?.pixelBuffer,
           let smoothed = personEMA.update(pixelBuffer: pb) {
            masks.person = scale(smoothed, to: size)
        }
        if needs.multiclass || needs.heldObject, multiclass.isAvailable {
            let t1 = CACurrentMediaTime()
            if let classes = multiclass.segment(pixelBuffer, timestampMs: Int(timestamp * 1000)) {
                masks.hair = classes.hair.map { scale($0, to: size) }
                masks.faceSkin = classes.faceSkin.map { scale($0, to: size) }
                masks.bodySkin = classes.bodySkin.map { scale($0, to: size) }
                masks.clothes = classes.clothes.map { scale($0, to: size) }
                masks.others = classes.others.map { scale($0, to: size) }
            }
            analysis.timings["multiclass"] = (CACurrentMediaTime() - t1) * 1000
        }
        if needs.heldObject, let hand = analysis.hands.first {
            let t2 = CACurrentMediaTime()
            masks.heldObject = objectMasker.mask(for: hand, masks: masks, pixelBuffer: pixelBuffer, size: size)
            analysis.timings["object"] = (CACurrentMediaTime() - t2) * 1000
        }
        analysis.masks = masks
        return analysis
    }

    // MARK: - Builders

    private func makeFace(_ obs: VNFaceObservation, size: CGSize, timestamp: Double) -> FrameAnalysis.Face? {
        guard let lm = obs.landmarks else { return nil }
        func pts(_ r: VNFaceLandmarkRegion2D?) -> [CGPoint] { r?.pointsInImage(imageSize: size) ?? [] }
        let regions: [[CGPoint]] = [
            pts(lm.leftEye), pts(lm.rightEye), pts(lm.leftPupil), pts(lm.rightPupil), pts(lm.leftEyebrow),
            pts(lm.rightEyebrow), pts(lm.nose), pts(lm.outerLips), pts(lm.innerLips), pts(lm.faceContour),
        ]
        // Stabilize all points together (count is stable for a given Vision revision).
        let flat = regions.flatMap { $0 }.map { (x: Double($0.x), y: Double($0.y)) }
        let filtered = faceFilter.filter(flat, timestamp: timestamp).map { CGPoint(x: $0.x, y: $0.y) }
        var cursor = 0
        func take(_ n: Int) -> [CGPoint] { defer { cursor += n }; return Array(filtered[cursor..<cursor + n]) }
        let r = regions.map { take($0.count) }

        let bb = obs.boundingBox
        var face = FrameAnalysis.Face(bounds: CGRect(x: bb.minX * size.width, y: bb.minY * size.height,
                                                     width: bb.width * size.width, height: bb.height * size.height))
        face.leftEye = r[0]; face.rightEye = r[1]
        face.leftPupil = r[2].first; face.rightPupil = r[3].first
        face.leftBrow = r[4]; face.rightBrow = r[5]; face.nose = r[6]
        face.outerLips = r[7]; face.innerLips = r[8]; face.contour = r[9]
        if let l = face.leftPupil, let rt = face.rightPupil { face.roll = atan2(rt.y - l.y, rt.x - l.x) }
        return face
    }

    private func makeHand(_ obs: VNHumanHandPoseObservation, index: Int, size: CGSize, timestamp: Double) -> FrameAnalysis.Hand? {
        guard let points = try? obs.recognizedPoints(.all) else { return nil }
        // Keep all joints every frame (stable count for the filter); reject weak detections as a whole.
        guard points.values.filter({ $0.confidence > 0.3 }).count >= 8 else { return nil }
        let names = points.keys.sorted { $0.rawValue.rawValue < $1.rawValue.rawValue }
        let raw = names.map { (x: Double(points[$0]!.location.x * size.width), y: Double(points[$0]!.location.y * size.height)) }
        let filtered = handFilters[min(index, 1)].filter(raw, timestamp: timestamp)
        var joints: [VNHumanHandPoseObservation.JointName: CGPoint] = [:]
        for (i, n) in names.enumerated() { joints[n] = CGPoint(x: filtered[i].x, y: filtered[i].y) }
        return FrameAnalysis.Hand(joints: joints, confidence: obs.confidence, chirality: obs.chirality)
    }

    // MARK: - Masks

    private func scale(_ image: CIImage, to size: CGSize) -> CIImage {
        let sx = size.width / image.extent.width, sy = size.height / image.extent.height
        return image.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 2.0)              // feather edges
            .cropped(to: CGRect(origin: .zero, size: size))
    }
}
