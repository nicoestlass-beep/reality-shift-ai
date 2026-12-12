import Foundation

public struct RGB: Equatable, Sendable, Codable {
    public var r: Double, g: Double, b: Double   // 0...1, sRGB
    public init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }
    public init?(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        r = Double((v >> 16) & 0xFF) / 255; g = Double((v >> 8) & 0xFF) / 255; b = Double(v & 0xFF) / 255
    }
    /// Rec. 709 relative luminance (gamma-encoded approximation, good enough for exposure matching).
    public var luma: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }
}

/// What the ON-DEVICE renderer must draw for a given state. Pure data, unit-tested; the Metal /
/// Core Image renderer in the app only executes it. Anything not representable here is listed in
/// `requiresGenerative` and surfaced in the UI ("disponible en mode Studio IA").
public struct LocalRenderPlan: Equatable, Sendable {
    public enum SkinTarget: Equatable, Sendable {
        case absolute(level: Int, color: RGB)   // Monk Skin Tone level 1...10
        case relative(steps: Int)               // renderer measures the current tone, then shifts
    }
    public struct Makeup: Equatable, Sendable {
        public var lipColor: RGB
        public var lipOpacity: Double
        public var blushOpacity: Double
        public var eyelinerOpacity: Double
    }
    public struct HandObjectPlan: Equatable, Sendable {
        public var action: HandObjectAction
        public var color: RGB?
        public var emoji: String?       // 2D stand-in for replace/add in local mode
        public var label: String?
    }

    public var skin: SkinTarget?
    public var hairColor: RGB?
    public var clothesColor: RGB?        // MediaPipe multiclass seg has ONE clothes class
    public var makeup: Makeup?
    public var removeMakeupSmoothing: Double = 0  // "sans maquillage": light skin smoothing off
    public var faceWarps: [String: Double] = [:]  // feature -> -1...1
    public var eyewear: String?                    // glasses | sunglasses
    public var handObject: HandObjectPlan?
    public var requiresGenerative: [String] = []

    public init() {}

    public var isEmpty: Bool {
        skin == nil && hairColor == nil && clothesColor == nil && makeup == nil && faceWarps.isEmpty
            && eyewear == nil && handObject == nil
    }

    /// Monk Skin Tone scale (Google, CC BY 4.0), levels 1...10.
    public static let monkScale: [String] = [
        "#F6EDE4", "#F3E7DB", "#F7EAD0", "#EADABA", "#D7BD96",
        "#A07E56", "#825C43", "#604134", "#3A312A", "#292420",
    ]

    public static func make(from s: AppearanceState, lexicon: Lexicon = .bundled) -> LocalRenderPlan {
        var plan = LocalRenderPlan()
        if let skin = s.skin {
            if let tone = skin.tone, let c = RGB(hex: monkScale[clamp(tone, 1, 10) - 1]) {
                plan.skin = .absolute(level: tone, color: c)
            } else if skin.shift != 0 {
                plan.skin = .relative(steps: skin.shift)
            }
        }
        if let hc = s.hair.color, !s.hair.bald {
            plan.hairColor = hairHex[hc].flatMap(RGB.init(hex:)) ?? lexicon.hex(forColor: hc).flatMap(RGB.init(hex:))
        }
        let garment = s.clothing["outfit"] ?? s.clothing["top"] ?? s.clothing["outerwear"]
        if let name = garment?.color { plan.clothesColor = lexicon.hex(forColor: name).flatMap(RGB.init(hex:)) }
        switch s.makeup {
        case "subtle": plan.makeup = Makeup(lipColor: RGB(hex: "#B5555F")!, lipOpacity: 0.28, blushOpacity: 0.12, eyelinerOpacity: 0.15)
        case "glam": plan.makeup = Makeup(lipColor: RGB(hex: "#9E1B32")!, lipOpacity: 0.6, blushOpacity: 0.22, eyelinerOpacity: 0.55)
        default: break
        }
        plan.faceWarps = s.face
        plan.eyewear = s.accessories.first { PromptComposer.locallyRenderedAccessories.contains($0) }
        if let h = s.handObject {
            plan.handObject = HandObjectPlan(
                action: h.action,
                color: h.color.flatMap { lexicon.hex(forColor: $0) }.flatMap(RGB.init(hex:)),
                emoji: h.target.flatMap { lexicon.emoji(forObject: $0) },
                label: h.target)
        }
        plan.requiresGenerative = PromptComposer.generativeEdits(s)
        return plan
    }

    static let hairHex: [String: String] = [
        "blonde": "#D9B26A", "platinum blonde": "#E8E2D0", "auburn red": "#A0442A",
        "chestnut brown": "#6B4A2F", "dark brown": "#3B2A20", "silver grey": "#B9B9B9", "black": "#141414",
    ]
}
