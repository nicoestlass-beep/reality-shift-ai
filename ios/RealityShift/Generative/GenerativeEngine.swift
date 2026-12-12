import Foundation
import SwiftUI

/// The generative ("Studio IA") tier: photorealistic identity / clothes / object changes that no
/// on-device model can do in real time today. Camera frames go to the provider over WebRTC,
/// encrypted (DTLS-SRTP). The UI must show a visible "cloud" indicator while connected.
enum GenerativeState: Equatable {
    case idle, connecting, live, reconnecting, failed(String)
}

@MainActor
protocol GenerativeEngine: AnyObject {
    var state: GenerativeState { get }
    var onStateChange: ((GenerativeState) -> Void)? { get set }
    /// SwiftUI view rendering the transformed remote stream.
    func makeView() -> AnyView
    func connect(token: String, model: String, prompt: String, useFrontCamera: Bool) async throws
    func updatePrompt(_ prompt: String) async
    func disconnect() async
    /// Last remote frame as an image, for capture (nil if unsupported).
    func snapshot() -> UIImage?
}

/// Used when the Decart SDK is not linked: reports clearly instead of faking a stream.
@MainActor
final class UnavailableGenerativeEngine: GenerativeEngine {
    var state: GenerativeState = .failed("SDK génératif non intégré à cette build.")
    var onStateChange: ((GenerativeState) -> Void)?
    func makeView() -> AnyView { AnyView(Color.black) }
    func connect(token: String, model: String, prompt: String, useFrontCamera: Bool) async throws {
        throw NSError(domain: "rsai", code: 1, userInfo: [NSLocalizedDescriptionKey: "Le SDK Decart n'est pas lié au projet (voir docs/BUILD_AND_DEPLOY.md)."])
    }
    func updatePrompt(_ prompt: String) async {}
    func disconnect() async {}
    func snapshot() -> UIImage? { nil }
}

@MainActor
func makeGenerativeEngine() -> GenerativeEngine {
    #if canImport(DecartSDK) && canImport(LiveKit)
    return DecartRealtimeEngine()
    #else
    return UnavailableGenerativeEngine()
    #endif
}
