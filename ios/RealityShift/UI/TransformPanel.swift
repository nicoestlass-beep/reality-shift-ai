import RSCore
import SwiftUI

/// Touch controls. Every control emits the same `EditCommand`s as the chat, so touch and chat
/// edits share one history and can be combined freely. Controls whose realistic rendering needs
/// the cloud tier carry a "Studio IA" tag: they still update the session (and the Studio prompt),
/// and the live view renders what the iPhone can do alone.
struct TransformPanel: View {
    enum Tab: String, CaseIterable, Identifiable {
        case body = "Physique", face = "Visage & cheveux", clothes = "Vêtements", hands = "Objets & mains"
        var id: String { rawValue }
    }
    @State private var tab: Tab = .face

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Section", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).padding()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        switch tab {
                        case .body: BodySection()
                        case .face: FaceSection()
                        case .clothes: ClothesSection()
                        case .hands: HandsSection()
                        }
                    }
                    .padding(.horizontal).padding(.bottom, 30)
                }
            }
            .navigationTitle("Transformations").navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Building blocks

struct SectionTitle: View {
    let title: String
    var cloud = false
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.headline)
            if cloud {
                Label("Studio IA", systemImage: "sparkles").labelStyle(.titleAndIcon)
                    .font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.purple.opacity(0.25), in: Capsule())
            }
        }
    }
}

struct ChipRow: View {
    let options: [(label: String, value: String)]
    let selected: String?
    let onSelect: (String) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.value) { o in
                    Button(o.label) { onSelect(o.value) }
                        .font(.subheadline)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(selected == o.value ? Color.accentColor : Color.white.opacity(0.1), in: Capsule())
                        .foregroundStyle(.white)
                }
            }
        }
    }
}

struct SwatchRow: View {
    let colors: [(name: String, hex: String)]
    let selected: String?
    let onSelect: (String) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(colors, id: \.name) { c in
                    Button { onSelect(c.name) } label: {
                        Circle().fill(Color(hex: c.hex)).frame(width: 36, height: 36)
                            .overlay(Circle().stroke(selected == c.name ? Color.white : .clear, lineWidth: 3))
                    }
                    .accessibilityLabel(c.name)
                }
            }
            .padding(.vertical, 2)
        }
    }
}

struct FeatureSlider: View {
    let label: String
    let value: Double
    let onCommit: (Double) -> Void
    @State private var local: Double = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(label).font(.subheadline); Spacer(); Text(String(format: "%+.1f", local)).font(.caption.monospacedDigit()) }
            Slider(value: $local, in: -1...1, step: 0.1) { editing in if !editing { onCommit(local) } }
        }
        .onAppear { local = value }
        .onChange(of: value) { _, v in local = v }
    }
}

extension Color {
    init(hex: String) {
        let rgb = RGB(hex: hex) ?? RGB(r: 0.5, g: 0.5, b: 0.5)
        self.init(red: rgb.r, green: rgb.g, blue: rgb.b)
    }
}

// MARK: - Sections

struct BodySection: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let s = model.state
        SectionTitle(title: "Identité", cloud: true)
        ChipRow(options: [("Féminine", "feminine"), ("Masculine", "masculine"), ("Androgyne", "androgynous")], selected: s.gender) {
            model.apply([.setGender($0)], label: "Apparence \($0)")
        }
        SectionTitle(title: "Âge apparent", cloud: true)
        ChipRow(options: [("20 ans", "20"), ("30 ans", "30"), ("45 ans", "45"), ("60 ans", "60"), ("75 ans", "75")],
                selected: s.age.flatMap { $0.mode == .absolute ? String($0.years) : nil }) {
            model.apply([.setAge(years: Int($0) ?? 30)], label: "Âge \($0) ans")
        }
        SectionTitle(title: "Silhouette", cloud: true)
        ForEach([("shoulders", "Épaules"), ("weight", "Corpulence"), ("muscle", "Musculature")], id: \.0) { item in
            let key = item.0, label = item.1
            FeatureSlider(label: label, value: s.body[key] ?? 0) { v in
                model.apply([.adjustBody(feature: key, delta: v - (s.body[key] ?? 0))], label: label)
            }
        }
    }
}

struct FaceSection: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let s = model.state
        SectionTitle(title: "Carnation")
        SwatchRow(colors: LocalRenderPlan.monkScale.enumerated().map { (name: "\($0.offset + 1)", hex: $0.element) },
                  selected: s.skin?.tone.map(String.init)) { model.apply([.setSkinTone(tone: Int($0) ?? 5)], label: "Carnation \($0)/10") }
        HStack {
            Button("Plus claire") { model.apply([.shiftSkinTone(steps: -1)], label: "Peau plus claire") }
            Button("Plus foncée") { model.apply([.shiftSkinTone(steps: 1)], label: "Peau plus foncée") }
        }.buttonStyle(.bordered)

        SectionTitle(title: "Couleur des cheveux")
        SwatchRow(colors: [("black", "#141414"), ("dark brown", "#3B2A20"), ("chestnut brown", "#6B4A2F"), ("auburn red", "#A0442A"),
                           ("blonde", "#D9B26A"), ("platinum blonde", "#E8E2D0"), ("silver grey", "#B9B9B9"), ("pink", "#F06292"), ("blue", "#1E4FD8")],
                  selected: s.hair.color) { model.apply([.setHairColor($0)], label: "Cheveux \($0)") }
        SectionTitle(title: "Longueur et texture", cloud: true)
        ChipRow(options: [("Très courts", "buzz"), ("Courts", "short"), ("Mi-longs", "medium"), ("Longs", "long")], selected: s.hair.length) {
            model.apply([.setHairLength($0)], label: "Cheveux \($0)")
        }
        ChipRow(options: [("Lisses", "straight"), ("Ondulés", "wavy"), ("Bouclés", "curly"), ("Crépus", "coily")], selected: s.hair.texture) {
            model.apply([.setHairTexture($0)], label: "Cheveux \($0)")
        }
        SectionTitle(title: "Barbe et moustache", cloud: true)
        ChipRow(options: [("Rasé", "none"), ("3 jours", "stubble"), ("Barbe", "full beard"), ("Moustache", "mustache"), ("Bouc", "goatee")], selected: s.facialHair) {
            model.apply([.setFacialHair($0)], label: "Pilosité \($0)")
        }
        SectionTitle(title: "Maquillage")
        ChipRow(options: [("Aucun", "none"), ("Discret", "subtle"), ("Prononcé", "glam")], selected: s.makeup) {
            model.apply([.setMakeup($0)], label: "Maquillage \($0)")
        }
        SectionTitle(title: "Traits du visage")
        ForEach([("eyes", "Yeux"), ("nose", "Nez"), ("lips", "Lèvres"), ("jaw", "Mâchoire"), ("cheekbones", "Pommettes"), ("faceWidth", "Largeur du visage")], id: \.0) { item in
            let key = item.0, label = item.1
            FeatureSlider(label: label, value: s.face[key] ?? 0) { v in
                model.apply([.adjustFace(feature: key, delta: v - (s.face[key] ?? 0))], label: label)
            }
        }
    }
}

struct ClothesSection: View {
    @Environment(AppModel.self) private var model
    private let palette: [(name: String, hex: String)] = [("black", "#1C1C1E"), ("white", "#F2F2F2"), ("red", "#C62828"), ("blue", "#1E4FD8"),
                                               ("navy", "#1B2A4A"), ("green", "#2E7D32"), ("yellow", "#F9D423"), ("pink", "#F06292"),
                                               ("purple", "#7B1FA2"), ("beige", "#D8C3A5"), ("grey", "#8A8A8A"), ("burgundy", "#6D1A2A")]
    var body: some View {
        let s = model.state
        SectionTitle(title: "Couleur des vêtements portés")
        SwatchRow(colors: palette, selected: (s.clothing["outfit"] ?? s.clothing["top"])?.color) { c in
            let slot = s.clothing["outfit"] != nil ? "outfit" : "top"
            model.apply([.setClothing(slot: slot, item: s.clothing[slot]?.item ?? "top", color: c, mode: "recolor")], label: "Vêtements \(c)")
        }
        SectionTitle(title: "Remplacer la tenue", cloud: true)
        ChipRow(options: [("Costume", "outfit:suit"), ("Chemise", "top:shirt"), ("Pull", "top:sweater"), ("Veste", "outerwear:jacket"),
                          ("Uniforme", "outfit:uniform"), ("Robe", "outfit:dress"), ("Tee-shirt", "top:t-shirt")], selected: nil) { v in
            let parts = v.split(separator: ":").map(String.init)
            model.apply([.setClothing(slot: parts[0], item: parts[1], color: nil, mode: "replace")], label: "Tenue \(parts[1])")
        }
        SectionTitle(title: "Accessoires")
        let acc: [(String, String, Bool)] = [("glasses", "Lunettes", false), ("sunglasses", "Lunettes de soleil", false),
                                             ("earrings", "Boucles d'oreilles", true), ("necklace", "Collier", true), ("watch", "Montre", true)]
        ForEach(acc, id: \.0) { item in
            let kind = item.0, label = item.1, cloud = item.2
            Toggle(isOn: Binding(get: { s.accessories.contains(kind) },
                                 set: { on in model.apply([on ? .addAccessory(kind: kind) : .removeAccessory(kind: kind)], label: label) })) {
                HStack { Text(label); if cloud { Image(systemName: "sparkles").font(.caption).foregroundStyle(.purple) } }
            }
        }
        Button("Retirer toutes les modifications de vêtements") { model.apply([.removeClothing(slot: "all")], label: "Vêtements d'origine") }
            .font(.footnote)
    }
}

struct HandsSection: View {
    @Environment(AppModel.self) private var model
    @State private var target = "glass of cola"
    @State private var color = "red"
    private let objects: [(String, String)] = [("glass of cola", "Verre de cola 🥤"), ("bottle", "Bouteille 🍾"), ("bouquet of flowers", "Bouquet 💐"),
                                               ("pen", "Stylo 🖊️"), ("cup of coffee", "Tasse ☕"), ("smartphone", "Téléphone 📱"),
                                               ("apple", "Pomme 🍎"), ("microphone", "Micro 🎤"), ("book", "Livre 📖")]
    var body: some View {
        let ho = model.state.handObject
        Text("Tenez l'objet bien visible, main face à la caméra. En mode Direct, le remplacement est une incrustation 2D suivie par la main ; le rendu photoréaliste (perspective, ombres) passe par le Studio IA.")
            .font(.footnote).foregroundStyle(.secondary)
        SectionTitle(title: "Remplacer ou ajouter un objet")
        Picker("Objet", selection: $target) { ForEach(objects, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.wheel).frame(height: 110)
        HStack {
            Button("Remplacer l'objet tenu") { model.apply([.setHandObject(action: .replace, source: nil, target: target, color: nil)], label: "Objet → \(target)") }
            Button("Ajouter en main") { model.apply([.setHandObject(action: .add, source: nil, target: target, color: nil)], label: "Ajout \(target)") }
        }.buttonStyle(.borderedProminent)
        SectionTitle(title: "Modifier l'objet tenu")
        SwatchRow(colors: [("red", "#C62828"), ("blue", "#1E4FD8"), ("green", "#2E7D32"), ("gold", "#C9A227"), ("pink", "#F06292"), ("black", "#1C1C1E"), ("white", "#F2F2F2")],
                  selected: ho?.action == .recolor ? ho?.color : nil) { c in
            model.apply([.setHandObject(action: .recolor, source: nil, target: nil, color: c)], label: "Objet \(c)")
        }
        HStack {
            Button("Supprimer l'objet", role: .destructive) { model.apply([.setHandObject(action: .remove, source: nil, target: nil, color: nil)], label: "Objet supprimé") }
            Button("Restaurer") { model.apply([.clearHandObject], label: "Objet restauré") }.disabled(ho == nil)
        }.buttonStyle(.bordered)
    }
}
