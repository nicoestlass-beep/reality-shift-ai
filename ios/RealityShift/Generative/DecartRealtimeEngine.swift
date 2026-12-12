#if canImport(DecartSDK) && canImport(LiveKit)
import CoreImage
import DecartSDK
import LiveKit
import SwiftUI

/// Decart realtime video-to-video (Lucy models, WebRTC via LiveKit, ~30 fps 720p server side).
///
/// API checked against the decart-ios sources (DecartRealtimeManager, createLocalCameraStream).
@MainActor
final class DecartRealtimeEngine: GenerativeEngine {
    private(set) var state: GenerativeState = .idle { didSet { onStateChange?(state) } }
    var onStateChange: ((GenerativeState) -> Void)?

    private var manager: DecartRealtimeManager?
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
            // SDK helper: LiveKit camera track at the model's size, mirrored for the front camera.
            let local = client.createLocalCameraStream(model: model, position: useFrontCamera ? .front : .back, mirror: .auto)
            let track = local.videoTrack as? LocalVideoTrack
            let remote = try await manager.connect(localStream: local)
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
        RealtimeModel(rawValue: name) ?? .lucy2_5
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
