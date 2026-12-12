import AVFoundation
import Observation
import RSCore
import SwiftUI

struct ChatMessage: Identifiable, Equatable, Codable {
    enum Role: String, Codable { case user, assistant }
    var id = UUID()
    var role: Role
    var text: String
    var date = Date()
}

enum RenderMode: String, CaseIterable, Identifiable {
    case local = "Direct (sur l'iPhone)"
    case studio = "Studio IA (cloud)"
    var id: String { rawValue }
}

/// Persists the session (state + history + chat) on device only.
enum SessionStore {
    struct Payload: Codable { var session: TransformationSession.Snapshot; var chat: [ChatMessage] }
    static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("session.json")
    }
    static func save(_ p: Payload) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(p) { try? d.write(to: url, options: [.atomic, .completeFileProtection]) }
    }
    static func load() -> Payload? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Payload.self, from: $0) } }
    static func delete() { try? FileManager.default.removeItem(at: url) }
}

@MainActor @Observable
final class AppModel {
    let settings = AppSettings()
    let session = TransformationSession()
    @ObservationIgnored let pipeline = RenderPipeline()
    @ObservationIgnored let camera = CameraEngine()
    @ObservationIgnored let generative: GenerativeEngine = makeGenerativeEngine()

    private(set) var state = AppearanceState()
    private(set) var plan = LocalRenderPlan()
    var mode: RenderMode = .local
    var chat: [ChatMessage] = []
    var perf = PerformanceMonitor.Snapshot()
    var generativeState: GenerativeState = .idle
    var cameraRunning = false
    var isRecording = false
    var isThinking = false
    var errorMessage: String?
    var toast: String?
    var usingFrontCamera = true

    var multiclassAvailable: Bool { pipeline.detection.multiclassAvailable }
    var historyLabels: [TransformationSession.HistoryEntry] { session.history.reversed() }

    init() {
        if let saved = SessionStore.load() {
            session.restore(saved.session)
            chat = saved.chat
        }
        if chat.isEmpty {
            chat = [ChatMessage(role: .assistant, text: "Bonjour ! Décrivez la transformation voulue, par exemple : « Rends ma peau plus foncée et mes cheveux roux » ou « Remplace le téléphone que je tiens par un verre ».")]
        }
        camera.onFrame = { [pipeline] pb, time in pipeline.process(pb, time: time) }
        pipeline.perf.onUpdate = { [weak self] s in self?.perf = s }
        pipeline.detection.maskSmoothing = settings.maskSmoothing
        generative.onStateChange = { [weak self] s in self?.generativeState = s }
        syncState()
    }

    // MARK: Camera

    func startCamera() async {
        guard mode == .local else { return }
        do {
            try await camera.start(position: usingFrontCamera ? .front : .back)
            cameraRunning = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func stopCamera() { camera.stop(); cameraRunning = false }

    func toggleCamera() async { cameraRunning ? stopCamera() : await startCamera() }

    func switchCamera() async {
        usingFrontCamera.toggle()
        if mode == .local, cameraRunning { await startCamera() }
        if mode == .studio { await enterStudio() }
    }

    // MARK: Editing

    func send(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        chat.append(ChatMessage(role: .user, text: trimmed))
        isThinking = true
        let interpreter = HybridInterpreter(useLLM: settings.useOnDeviceLLM)
        let result = await interpreter.interpret(trimmed, state: state)
        isThinking = false
        apply(result.commands, label: trimmed)
        chat.append(ChatMessage(role: .assistant, text: reply(for: result)))
        persist()
    }

    func apply(_ commands: [EditCommand], label: String) {
        guard !commands.isEmpty else { return }
        session.apply(commands, label: label)
        syncState()
        persist()
    }

    func undo() { apply([.undo], label: "Annuler") }
    func reset() { apply([.reset], label: "Apparence initiale") }

    private func syncState() {
        state = session.state
        plan = LocalRenderPlan.make(from: state)
        pipeline.plan = plan
        if mode == .studio, generativeState == .live {
            let prompt = PromptComposer.prompt(for: state)
            Task { await generative.updatePrompt(prompt) }
        }
    }

    private func reply(for r: ParseResult) -> String {
        var lines: [String] = []
        if r.commands.isEmpty {
            lines.append("Je n'ai pas compris cette demande. Essayez par exemple « cheveux blonds », « ajoute des lunettes » ou « remplace l'objet dans ma main par une pomme ».")
        } else if r.commands == [.undo] {
            lines.append(session.canUndo() || !state.isInitial ? "Dernière modification annulée." : "Rien à annuler.")
        } else {
            lines.append("J'applique : " + r.commands.map(CommandDescriber.describe).joined(separator: " · "))
        }
        if !r.unparsed.isEmpty { lines.append("Pas compris : « \(r.unparsed.joined(separator: " », « ")) ».") }
        if mode == .local, !plan.requiresGenerative.isEmpty, !r.commands.isEmpty {
            lines.append("Rendu réaliste de : \(plan.requiresGenerative.map(Self.frenchEdit).joined(separator: ", ")) → disponible en mode Studio IA (cloud). En direct, j'applique ce que l'iPhone sait faire seul.")
        }
        if mode == .local, !multiclassAvailable, plan.skin != nil || plan.hairColor != nil || plan.clothesColor != nil {
            lines.append("Modèle de segmentation absent : peau, cheveux et vêtements ne peuvent pas être recolorés (voir Paramètres).")
        }
        return lines.joined(separator: "\n")
    }

    static func frenchEdit(_ key: String) -> String {
        if key.hasPrefix("clothing:") { return CommandDescriber.slotName(String(key.dropFirst(9))).lowercased() }
        if key.hasPrefix("accessory:") { return "accessoire \(key.dropFirst(10))" }
        return ["gender": "genre", "age": "âge", "hair shape": "coupe/longueur", "facial hair": "barbe/moustache",
                "body shape": "silhouette", "hand object": "objet en main (photoréaliste)"][key] ?? key
    }

    // MARK: Studio IA (generative, cloud)

    var studioRequirementsMet: Bool { settings.isBackendConfigured && settings.hasAcknowledgedCloudNotice }

    func enterStudio() async {
        guard settings.isBackendConfigured else {
            errorMessage = TokenService.TokenError.notConfigured.errorDescription
            mode = .local
            return
        }
        stopCamera()          // the provider's WebRTC track takes the camera
        mode = .studio
        do {
            let token = try await TokenService(baseURL: settings.backendURL, accessCode: settings.accessCode)
                .realtimeToken(model: settings.generativeModel)
            try await generative.connect(token: token.apiKey, model: token.model,
                                         prompt: PromptComposer.prompt(for: state), useFrontCamera: usingFrontCamera)
        } catch {
            errorMessage = error.localizedDescription
            await leaveStudio()
        }
    }

    func leaveStudio() async {
        await generative.disconnect()
        mode = .local
        await startCamera()
    }

    // MARK: Capture

    func capturePhoto() {
        switch mode {
        case .local:
            guard let img = pipeline.latestImage, PhotoCapture.save(img, context: pipeline.ciContext) != nil else {
                errorMessage = "Aucune image à capturer."; return
            }
            toast = "Photo enregistrée (galerie de l'app)"
        case .studio:
            guard let ui = generative.snapshot(), let cg = ui.cgImage,
                  PhotoCapture.save(CIImage(cgImage: cg), context: pipeline.ciContext) != nil else {
                errorMessage = "Capture du flux Studio IA indisponible avec cette version du SDK."; return
            }
            toast = "Photo enregistrée (galerie de l'app)"
        }
    }

    func toggleRecording() async {
        if isRecording {
            let rec = pipeline.recorder
            pipeline.recorder = nil
            isRecording = false
            if let url = await rec?.finish() { toast = "Vidéo enregistrée : \(url.lastPathComponent)" }
            else { errorMessage = "L'enregistrement a échoué." }
            return
        }
        guard mode == .local else {
            errorMessage = "L'enregistrement vidéo du mode Studio IA n'est pas encore disponible (voir TODO)."; return
        }
        guard let size = pipeline.latestImage?.extent.size else { errorMessage = "Activez la caméra d'abord."; return }
        do {
            pipeline.recorder = try MediaRecorder(size: size, context: pipeline.ciContext)
            isRecording = true
        } catch { errorMessage = "Impossible de démarrer l'enregistrement." }
    }

    private func persist() {
        SessionStore.save(.init(session: session.snapshot(), chat: Array(chat.suffix(200))))
    }

    func deleteAllData() {
        settings.deleteAllData()
        session.restore(.init(state: .initial, history: []))
        chat = []
        syncState()
        toast = "Toutes les données locales ont été supprimées."
    }
}
