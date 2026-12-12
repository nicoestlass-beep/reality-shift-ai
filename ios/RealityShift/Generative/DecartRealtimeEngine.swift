#if canImport(DecartSDK) && canImport(LiveKit)
import CoreImage
import DecartSDK
import LiveKit
import SwiftUI

/// Decart realtime video-to-video (Lucy models, WebRTC via LiveKit, ~30 fps 720p server side).
///
/// ⚠️ Written against the Decart Swift SDK docs (docs.platform.decart.ai/sdks/swift-realtime,
/// SDK ≥ 0.7.4) WITHOUT compiling it here (no Mac in the build environment). Identifiers come from
/// the official examples; if the SDK renamed something, this file is the only place to adjust.
@MainActor
final class DecartRealtimeEngine: GenerativeEngine {
    private(set) var state: GenerativeState = .idle { didSet { onStateChange?(state) } }
    var onStateChange: ((GenerativeState) -> Void)?

    private var manager: RealtimeManager?
    private var localTrack: LocalVideoTrack?
    private let renderView = RemoteVideoHost()

    func makeView() -> AnyView { AnyView(RemoteVideoRepresentable(host: renderView)) }

    func connect(token: String, model modelName: String, prompt: String, useFrontCamera: Bool) async throws {
        await disconnect()
        state = .connecting
        do {
            let model = Models.realtime(Self.resolve(modelName))
            let client = DecartClient(decartConfiguration: DecartConfiguration(apiKey: token))
            let manager = try client.createRealtimeManager(options: RealtimeConfiguration(
                model: model,
                initialPrompt: DecartPrompt(text: prompt, enrich: true)))
            // Portrait capture: width/height swapped relative to the model's landscape size.
            let capture = CameraCaptureOptions(
                position: useFrontCamera ? .front : .back,
                dimensions: Dimensions(width: Int32(model.height), height: Int32(model.width)),
                fps: model.fps)
            let track = LocalVideoTrack.createCameraTrack(name: "rsai-camera", options: capture,
                                                          processor: MirroringVideoProcessor(mode: .auto))
            let remote = try await manager.connect(localStream: RealtimeMediaStream(videoTrack: track, id: .localStream))
            self.manager = manager
            self.localTrack = track
            renderView.attach(remote.videoTrack)
            state = .live
        } catch {
            state = .failed(error.localizedDescription)
            await disconnect(keepState: true)
            throw error
        }
    }

    func updatePrompt(_ prompt: String) async {
        guard let manager else { return }
        try? await manager.setPrompt(DecartPrompt(text: prompt, enrich: true))
    }

    func disconnect() async { await disconnect(keepState: false) }

    private func disconnect(keepState: Bool) async {
        renderView.detach()
        try? await localTrack?.stop()      // stop the track first, then leave the room (SDK guidance)
        await manager?.disconnect()
        localTrack = nil
        manager = nil
        if !keepState { state = .idle }
    }

    func snapshot() -> UIImage? { renderView.lastFrameImage() }

    /// Maps our settings string to the SDK model identifier.
    private static func resolve(_ name: String) -> RealtimeModel {
        switch name {
        // Add cases here as the SDK exposes them (e.g. lucy-2.6 / lucy-latest).
        default: return .lucy2_5
        }
    }
}

/// Hosts LiveKit's VideoView and keeps the last decoded frame for photo capture.
@MainActor
final class RemoteVideoHost: NSObject, VideoRenderer {
    let view: VideoView = {
        let v = VideoView()
        v.layoutMode = .fill
        return v
    }()
    private weak var track: VideoTrack?
    nonisolated(unsafe) private var lastFrame: VideoFrame?
    private let ci = CIContext()

    func attach(_ track: VideoTrack?) {
        self.track = track
        view.track = track
        track?.add(videoRenderer: self)
    }
    func detach() {
        track?.remove(videoRenderer: self)
        view.track = nil
        track = nil
    }

    // VideoRenderer
    nonisolated var isAdaptiveStreamEnabled: Bool { false }
    nonisolated var adaptiveStreamSize: CGSize { .zero }
    nonisolated func render(frame: VideoFrame) { lastFrame = frame }

    func lastFrameImage() -> UIImage? {
        guard let pb = lastFrame?.toCVPixelBuffer() else { return nil }
        let image = CIImage(cvPixelBuffer: pb)
        guard let cg = ci.createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct RemoteVideoRepresentable: UIViewRepresentable {
    let host: RemoteVideoHost
    func makeUIView(context: Context) -> VideoView { host.view }
    func updateUIView(_ uiView: VideoView, context: Context) {}
}
#endif
