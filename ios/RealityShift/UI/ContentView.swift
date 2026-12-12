import RSCore
import SwiftUI

enum Sheet: String, Identifiable {
    case transform, chat, gallery, settings, history, cloudNotice
    var id: String { rawValue }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var sheet: Sheet?

    var body: some View {
        ZStack {
            cameraLayer.ignoresSafeArea()
            VStack(spacing: 0) {
                TopBar(sheet: $sheet)
                if model.settings.showPerformanceHUD { PerformanceHUD().padding(.top, 6) }
                Spacer()
                ChatPeek(sheet: $sheet)
                ControlBar(sheet: $sheet)
            }
            .padding(.horizontal, 16)
            if let toast = model.toast {
                Toast(text: toast).task {
                    try? await Task.sleep(for: .seconds(2.5))
                    model.toast = nil
                }
            }
        }
        .task { await model.startCamera() }
        .sheet(item: $sheet) { s in
            switch s {
            case .transform: TransformPanel().presentationDetents([.medium, .large]).presentationBackgroundInteraction(.enabled(upThrough: .medium))
            case .chat: ChatView().presentationDetents([.medium, .large]).presentationBackgroundInteraction(.enabled(upThrough: .medium))
            case .gallery: GalleryView()
            case .settings: SettingsView()
            case .history: HistoryView().presentationDetents([.medium])
            case .cloudNotice: CloudNoticeView().presentationDetents([.medium])
            }
        }
        .alert("Reality Shift", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("Fermer", role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
    }

    @ViewBuilder private var cameraLayer: some View {
        switch model.mode {
        case .local:
            if model.cameraRunning {
                MetalPreview(view: model.pipeline.preview)
            } else {
                CameraOffView()
            }
        case .studio:
            ZStack {
                model.generative.makeView()
                if model.generativeState != .live {
                    VStack(spacing: 12) {
                        ProgressView().tint(.white)
                        Text(statusText).font(.footnote).foregroundStyle(.white.opacity(0.8))
                    }
                }
            }
            .background(Color.black)
        }
    }

    private var statusText: String {
        switch model.generativeState {
        case .connecting: return "Connexion au Studio IA…"
        case .reconnecting: return "Reconnexion…"
        case .failed(let m): return m
        default: return ""
        }
    }
}

struct CameraOffView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ZStack {
            Color.black
            VStack(spacing: 14) {
                Image(systemName: "video.slash").font(.system(size: 40, weight: .light))
                Text("Caméra désactivée").font(.headline)
                Button { Task { await model.startCamera() } } label: {
                    Label("Activer la caméra", systemImage: "video.fill").padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
            }
            .foregroundStyle(.white)
        }
    }
}

struct TopBar: View {
    @Environment(AppModel.self) private var model
    @Binding var sheet: Sheet?

    var body: some View {
        HStack(spacing: 10) {
            Menu {
                Button { Task { await model.leaveStudio() } } label: {
                    Label("Direct (sur l'iPhone)", systemImage: model.mode == .local ? "checkmark" : "iphone")
                }
                Button {
                    if model.settings.hasAcknowledgedCloudNotice { Task { await model.enterStudio() } } else { sheet = .cloudNotice }
                } label: {
                    Label("Studio IA (cloud)", systemImage: model.mode == .studio ? "checkmark" : "sparkles")
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: model.mode == .local ? "iphone" : "sparkles")
                    Text(model.mode == .local ? "Direct" : "Studio IA").font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
            }
            .accessibilityLabel("Mode de rendu")

            if model.mode == .studio && model.generativeState == .live {
                Label("Vidéo envoyée au cloud", systemImage: "icloud.and.arrow.up")
                    .font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color.red.opacity(0.85), in: Capsule())
            } else if !model.state.isInitial {
                Text("Modifié par IA").font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            Spacer()
            RoundIcon(system: "arrow.triangle.2.circlepath.camera", label: "Changer de caméra") { Task { await model.switchCamera() } }
            RoundIcon(system: "gearshape", label: "Paramètres") { sheet = .settings }
        }
        .padding(.top, 4)
    }
}

struct PerformanceHUD: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let p = model.perf
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                if model.mode == .local {
                    Text(String(format: "%.0f ips · %.1f ms (détection %.1f)", p.fps, p.totalMs, p.detectionMs))
                    Text(p.stages.sorted { $0.key < $1.key }.map { String(format: "%@ %.1f", $0.key, $0.value) }.joined(separator: " · "))
                    Text("thermique : \(p.thermal)")
                } else {
                    Text("Studio IA : rendu serveur (latence mesurée côté fournisseur)")
                }
            }
            .font(.system(size: 10, design: .monospaced))
            .padding(6)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
            Spacer()
        }
    }
}

struct ChatPeek: View {
    @Environment(AppModel.self) private var model
    @Binding var sheet: Sheet?
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let last = model.chat.last(where: { $0.role == .assistant }) {
                Text(last.text).font(.footnote).lineLimit(3)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .onTapGesture { sheet = .chat }
            }
            HStack(spacing: 8) {
                TextField("Décrivez une transformation…", text: $draft, axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .submitLabel(.send)
                    .onSubmit(send)
                Button(action: send) {
                    Image(systemName: model.isThinking ? "ellipsis" : "arrow.up")
                        .font(.body.weight(.bold)).frame(width: 40, height: 40)
                        .background(Color.accentColor, in: Circle()).foregroundStyle(.white)
                }
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || model.isThinking)
                .accessibilityLabel("Envoyer")
            }
        }
        .padding(.bottom, 10)
    }

    private func send() {
        let text = draft
        draft = ""
        Task { await model.send(text) }
    }
}

struct ControlBar: View {
    @Environment(AppModel.self) private var model
    @Binding var sheet: Sheet?

    var body: some View {
        HStack(alignment: .center) {
            VStack(spacing: 14) {
                RoundIcon(system: "slider.horizontal.3", label: "Transformations") { sheet = .transform }
                RoundIcon(system: "clock.arrow.circlepath", label: "Historique") { sheet = .history }
            }
            Spacer()
            RoundIcon(system: "arrow.uturn.backward", label: "Annuler") { model.undo() }
                .disabled(!model.session.canUndo())
            Spacer()
            Button { model.capturePhoto() } label: {
                ZStack {
                    Circle().stroke(.white, lineWidth: 4).frame(width: 74, height: 74)
                    Circle().fill(.white).frame(width: 60, height: 60)
                }
            }
            .accessibilityLabel("Prendre une photo")
            Spacer()
            Button { Task { await model.toggleRecording() } } label: {
                ZStack {
                    Circle().fill(.ultraThinMaterial).frame(width: 52, height: 52)
                    RoundedRectangle(cornerRadius: model.isRecording ? 4 : 11)
                        .fill(.red).frame(width: 22, height: 22)
                }
            }
            .accessibilityLabel(model.isRecording ? "Arrêter l'enregistrement" : "Enregistrer une vidéo")
            Spacer()
            VStack(spacing: 14) {
                RoundIcon(system: "photo.on.rectangle", label: "Galerie") { sheet = .gallery }
                RoundIcon(system: "person.crop.circle.badge.arrow.backward", label: "Apparence initiale") { model.reset() }
                    .disabled(model.state.isInitial)
            }
        }
        .padding(.bottom, 8)
    }
}

struct RoundIcon: View {
    let system: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: system).font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel(label)
        .foregroundStyle(.white)
    }
}

struct Toast: View {
    let text: String
    var body: some View {
        VStack {
            Text(text).font(.footnote.weight(.semibold))
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.top, 60)
            Spacer()
        }
        .transition(.opacity)
    }
}
