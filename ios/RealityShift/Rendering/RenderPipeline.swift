import CoreImage
import CoreMedia
import Metal
import QuartzCore
import RSCore

/// Live local pipeline: camera frame -> detection (only what the plan needs) -> local render ->
/// preview (+ recorder). Runs on the camera queue; never blocks the main thread.
final class RenderPipeline: @unchecked Sendable {
    let device: MTLDevice
    let ciContext: CIContext
    let preview: MetalPreviewView
    let detection = DetectionEngine()
    let renderer: LocalRenderer
    let perf = PerformanceMonitor()

    private let lock = NSLock()
    private var _plan = LocalRenderPlan()
    private var _needs = DetectionNeeds()
    private var lastAnalysis: FrameAnalysis?
    private var frameCount = 0
    private var _latest: CIImage?

    /// Set from the main thread when the session state changes.
    var plan: LocalRenderPlan {
        get { lock.withLock { _plan } }
        set { lock.withLock { _plan = newValue; _needs = Self.needs(for: newValue) } }
    }
    var recorder: MediaRecorder? {
        get { lock.withLock { _recorder } }
        set { lock.withLock { _recorder = newValue } }
    }
    private var _recorder: MediaRecorder?

    /// Last rendered frame (for photo capture).
    var latestImage: CIImage? { lock.withLock { _latest } }

    @MainActor init() {
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal is required") }
        self.device = device
        self.ciContext = CIContext(mtlDevice: device, options: [.cacheIntermediates: false, .name: "rsai"])
        self.preview = MetalPreviewView(device: device, context: ciContext)
        self.renderer = LocalRenderer(context: ciContext)
    }

    static func needs(for plan: LocalRenderPlan) -> DetectionNeeds {
        var n = DetectionNeeds()
        n.face = plan.makeup != nil || !plan.faceWarps.isEmpty || plan.eyewear != nil
        n.multiclass = plan.skin != nil || plan.hairColor != nil || plan.clothesColor != nil || plan.handObject != nil
        n.hands = plan.handObject != nil
        n.heldObject = plan.handObject.map { $0.action != .add } ?? false
        return n
    }

    func process(_ pixelBuffer: CVPixelBuffer, time: CMTime) {
        let t0 = CACurrentMediaTime()
        let (plan, needs, recorder) = lock.withLock { (_plan, _needs, _recorder) }
        frameCount += 1
        let ts = CMTimeGetSeconds(time)

        // Under thermal pressure, detect every other frame and reuse the previous analysis.
        let thermal = ProcessInfo.processInfo.thermalState
        let skipDetection = (thermal == .serious || thermal == .critical) && frameCount % 2 == 1 && lastAnalysis != nil
        let analysis: FrameAnalysis
        if skipDetection, var reused = lastAnalysis {
            reused.timestamp = ts
            analysis = reused
        } else {
            analysis = detection.analyze(pixelBuffer, timestamp: ts, needs: needs)
            lastAnalysis = analysis
        }
        let t1 = CACurrentMediaTime()
        let output = renderer.render(CIImage(cvPixelBuffer: pixelBuffer), analysis: analysis, plan: plan)
        lock.withLock { _latest = output }
        preview.display(output)
        recorder?.append(output, at: time)
        let t2 = CACurrentMediaTime()
        perf.record(total: (t2 - t0) * 1000, detection: (t1 - t0) * 1000, render: (t2 - t1) * 1000,
                    stages: analysis.timings, thermal: thermal)
    }
}

/// Real on-device measurements, shown in the HUD (Paramètres > Afficher les mesures).
final class PerformanceMonitor: @unchecked Sendable {
    struct Snapshot: Equatable {
        var fps: Double = 0
        var totalMs: Double = 0
        var detectionMs: Double = 0
        var renderMs: Double = 0
        var stages: [String: Double] = [:]
        var thermal: String = "nominal"
    }
    private let lock = NSLock()
    private var snap = Snapshot()
    private var lastFrame: CFTimeInterval = 0
    var onUpdate: ((Snapshot) -> Void)?
    private var lastPublish: CFTimeInterval = 0

    func record(total: Double, detection: Double, render: Double, stages: [String: Double], thermal: ProcessInfo.ThermalState) {
        let now = CACurrentMediaTime()
        let s: Snapshot? = lock.withLock {
            func ema(_ old: Double, _ new: Double) -> Double { old == 0 ? new : old * 0.9 + new * 0.1 }
            if lastFrame > 0 { snap.fps = ema(snap.fps, 1 / max(0.001, now - lastFrame)) }
            lastFrame = now
            snap.totalMs = ema(snap.totalMs, total)
            snap.detectionMs = ema(snap.detectionMs, detection)
            // Note: Core Image is lazy; renderMs is graph build time, GPU time lands in the next frame's fps.
            snap.renderMs = ema(snap.renderMs, render)
            for (k, v) in stages { snap.stages[k] = ema(snap.stages[k] ?? 0, v) }
            snap.thermal = ["nominal", "fair", "serious", "critical"][min(3, thermal.rawValue)]
            if now - lastPublish > 0.5 { lastPublish = now; return snap }
            return nil
        }
        if let s, let cb = onUpdate { DispatchQueue.main.async { cb(s) } }
    }
}
