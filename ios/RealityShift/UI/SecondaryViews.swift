import AVKit
import RSCore
import SwiftUI

// MARK: - Chat

struct ChatView: View {
    @Environment(AppModel.self) private var model
    @State private var draft = ""
    private let suggestions = ["Fais-moi une apparence féminine", "Rends ma peau plus foncée", "Cheveux roux",
                               "Ajoute des lunettes de soleil", "Remplace l'objet dans ma main par un bouquet de fleurs",
                               "Annule la dernière modification", "Reviens à mon apparence initiale"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(model.chat) { m in
                                HStack {
                                    if m.role == .user { Spacer(minLength: 40) }
                                    Text(m.text).font(.callout).padding(10)
                                        .background(m.role == .user ? Color.accentColor : Color.white.opacity(0.1),
                                                    in: RoundedRectangle(cornerRadius: 14))
                                        .textSelection(.enabled)
                                    if m.role == .assistant { Spacer(minLength: 40) }
                                }
                                .id(m.id)
                            }
                            if model.isThinking { ProgressView().frame(maxWidth: .infinity, alignment: .leading) }
                        }
                        .padding()
                    }
                    .onChange(of: model.chat.count) { _, _ in
                        if let last = model.chat.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(suggestions, id: \.self) { s in
                        Button(s) { Task { await model.send(s) } }.font(.caption).buttonStyle(.bordered)
                    } }.padding(.horizontal)
                }
                HStack {
                    TextField("Votre instruction…", text: $draft, axis: .vertical).lineLimit(1...4)
                        .textFieldStyle(.roundedBorder).onSubmit(send)
                    Button("Envoyer", action: send).buttonStyle(.borderedProminent)
                        .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || model.isThinking)
                }
                .padding()
            }
            .navigationTitle("Discussion").navigationBarTitleDisplayMode(.inline)
        }
    }

    private func send() { let t = draft; draft = ""; Task { await model.send(t) } }
}

// MARK: - History

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        NavigationStack {
            List {
                Section("État actuel") {
                    Text(summary(model.state)).font(.footnote)
                }
                Section("Modifications (plus récentes en haut)") {
                    if model.session.history.isEmpty { Text("Aucune modification").foregroundStyle(.secondary) }
                    ForEach(Array(model.historyLabels.enumerated()), id: \.offset) { pair in
                        let entry = pair.element
                        VStack(alignment: .leading) {
                            Text(entry.label.isEmpty ? "Modification" : entry.label)
                            Text(entry.date, style: .time).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Annuler la dernière") { model.undo() }.disabled(!model.session.canUndo()) }
                ToolbarItem(placement: .topBarTrailing) { Button("Tout réinitialiser", role: .destructive) { model.reset() } }
            }
            .navigationTitle("Historique").navigationBarTitleDisplayMode(.inline)
        }
    }

    private func summary(_ s: AppearanceState) -> String {
        s.isInitial ? "Apparence d'origine" : PromptComposer.prompt(for: s)
    }
}

// MARK: - Gallery

struct GalleryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var items: [URL] = []
    @State private var selected: URL?
    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 4)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if items.isEmpty {
                    ContentUnavailableView("Galerie vide", systemImage: "photo",
                                           description: Text("Vos captures et vidéos apparaîtront ici. Elles restent sur l'iPhone."))
                        .padding(.top, 80)
                }
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(items, id: \.self) { url in
                        Button { selected = url } label: { Thumbnail(url: url) }
                    }
                }
            }
            .navigationTitle("Galerie")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Fermer") { dismiss() } } }
            .onAppear { items = Gallery.items() }
            .sheet(item: $selected) { url in MediaDetail(url: url) { items = Gallery.items() } }
        }
    }
}

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }

struct Thumbnail: View {
    let url: URL
    var body: some View {
        ZStack {
            if url.pathExtension == "jpg", let img = UIImage(contentsOfFile: url.path) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Color.white.opacity(0.08)
                Image(systemName: "play.circle.fill").font(.largeTitle)
            }
        }
        .frame(height: 150).clipped()
    }
}

struct MediaDetail: View {
    let url: URL
    let onChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var saved = false

    var body: some View {
        NavigationStack {
            Group {
                if url.pathExtension == "jpg", let img = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: img).resizable().scaledToFit()
                } else {
                    VideoPlayer(player: AVPlayer(url: url))
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .bottomBar) {
                    // Share sheet: lets the user send the result to ChatGPT, Claude, Messages, etc.
                    ShareLink(item: url, message: Text(AINotice.text)) { Label("Partager", systemImage: "square.and.arrow.up") }
                    Button { Task { saved = await Gallery.saveToPhotos(url) } } label: {
                        Label(saved ? "Enregistré" : "Photos", systemImage: saved ? "checkmark" : "photo.badge.plus")
                    }
                    Button(role: .destructive) {
                        try? FileManager.default.removeItem(at: url); onChange(); dismiss()
                    } label: { Label("Supprimer", systemImage: "trash") }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Fermer") { dismiss() } }
            }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var accessCode = ""
    @State private var confirmDelete = false

    var body: some View {
        @Bindable var settings = model.settings
        NavigationStack {
            Form {
                Section("Studio IA (rendu génératif dans le cloud)") {
                    TextField("https://votre-serveur.exemple", text: $settings.backendURL)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Code d'accès du serveur", text: $accessCode)
                        .onSubmit { model.settings.accessCode = accessCode }
                    Picker("Modèle", selection: $settings.generativeModel) {
                        Text("Lucy 2.5 (édition temps réel)").tag("lucy-2.5")
                        Text("Lucy 2.6").tag("lucy-2.6")
                        Text("Lucy Restyle 2 (style global)").tag("lucy-restyle-2")
                    }
                    Text("La vidéo de la caméra est envoyée chiffrée au fournisseur (Decart) uniquement pendant une session Studio IA. Aucune clé secrète n'est stockée dans l'app : votre serveur délivre un jeton valable 2 minutes. Coût fournisseur indicatif : environ 1,20 $ par minute.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Rendu en direct") {
                    Toggle("Afficher les mesures de performance", isOn: $settings.showPerformanceHUD)
                    VStack(alignment: .leading) {
                        Text("Stabilisation des masques : \(Int(settings.maskSmoothing * 100)) %")
                        Slider(value: $settings.maskSmoothing, in: 0...0.8) { editing in
                            if !editing { model.pipeline.detection.maskSmoothing = settings.maskSmoothing }
                        }
                    }
                    LabeledContent("Segmentation cheveux/peau/vêtements", value: model.multiclassAvailable ? "MediaPipe actif" : "Modèle absent")
                    LabeledContent("Noyaux Metal", value: Kernels.available ? "OK" : "Indisponibles")
                }
                Section("Compréhension du langage") {
                    Toggle("Utiliser Apple Intelligence (sur l'appareil)", isOn: $settings.useOnDeviceLLM)
                    Text("Si l'appareil ne prend pas en charge Apple Intelligence, l'app utilise son analyseur local (français et anglais).")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Confidentialité") {
                    Text("Rien n'est enregistré sans votre action. Les captures restent dans l'app tant que vous ne les partagez pas ou ne les enregistrez pas dans Photos. Chaque capture porte la mention « Modifié par IA ».")
                        .font(.footnote)
                    Button("Supprimer toutes mes données", role: .destructive) { confirmDelete = true }
                }
            }
            .navigationTitle("Paramètres")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("OK") { model.settings.accessCode = accessCode.isEmpty ? model.settings.accessCode : accessCode; dismiss() } } }
            .onAppear { accessCode = model.settings.accessCode }
            .confirmationDialog("Supprimer la galerie, l'historique, les réglages et le code d'accès ?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Supprimer définitivement", role: .destructive) { model.deleteAllData(); accessCode = "" }
            }
        }
    }
}

// MARK: - Cloud notice (shown once before the first Studio IA session)

struct CloudNoticeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Studio IA utilise un traitement distant", systemImage: "icloud.and.arrow.up").font(.headline)
            Text("Pendant une session Studio IA, la vidéo de votre caméra est envoyée en direct (chiffrée) au service Decart pour générer la transformation photoréaliste, puis renvoyée à l'app. Un bandeau rouge reste visible tant que la vidéo est envoyée. Utilisez ce mode uniquement pour transformer votre propre apparence.")
                .font(.callout)
            HStack {
                Button("Annuler") { dismiss() }.buttonStyle(.bordered)
                Spacer()
                Button("J'ai compris, continuer") {
                    model.settings.hasAcknowledgedCloudNotice = true
                    dismiss()
                    Task { await model.enterStudio() }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
    }
}
