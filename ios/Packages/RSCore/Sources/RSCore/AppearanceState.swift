import Foundation

/// Complete description of the requested transformation. Each field is an independent layer, so
/// one element can change without resetting the others. Mirrors `initial_state()` in Python.
public struct AppearanceState: Codable, Equatable, Sendable {
    public struct Age: Codable, Equatable, Sendable {
        public enum Mode: String, Codable, Sendable { case absolute, relative }
        public var mode: Mode
        public var years: Int
    }
    public struct Skin: Codable, Equatable, Sendable {
        public var tone: Int?     // 1...10 absolute target
        public var shift: Int     // relative steps when no absolute tone is set
    }
    public struct Hair: Codable, Equatable, Sendable {
        public var color: String?
        public var length: String?
        public var texture: String?
        public var bald: Bool = false
    }
    public struct Garment: Codable, Equatable, Sendable {
        public var item: String
        public var color: String?
        public var mode: String   // replace | recolor
    }
    public struct HandObject: Codable, Equatable, Sendable {
        public var action: HandObjectAction
        public var source: String?
        public var target: String?
        public var color: String?
    }

    public var gender: String?
    public var age: Age?
    public var skin: Skin?
    public var hair = Hair()
    public var facialHair: String?
    public var makeup: String?
    public var face: [String: Double] = [:]
    public var body: [String: Double] = [:]
    public var clothing: [String: Garment] = [:]
    public var accessories: [String] = []
    public var handObject: HandObject?

    public init() {}

    public static let initial = AppearanceState()
    public var isInitial: Bool { self == .initial }

    /// Pure application of one non-control command.
    public func applying(_ command: EditCommand) -> AppearanceState {
        var s = self
        switch command {
        case .setGender(let g): s.gender = g
        case .setAge(let y): s.age = Age(mode: .absolute, years: y)
        case .shiftAge(let y):
            if let cur = s.age, cur.mode == .absolute {
                s.age = Age(mode: .absolute, years: clamp(cur.years + y, 3, 100))
            } else {
                s.age = Age(mode: .relative, years: clamp((s.age?.years ?? 0) + y, -60, 60))
            }
        case .setSkinTone(let t): s.skin = Skin(tone: clamp(t, 1, 10), shift: 0)
        case .shiftSkinTone(let steps):
            let cur = s.skin ?? Skin(tone: nil, shift: 0)
            if let tone = cur.tone {
                s.skin = Skin(tone: clamp(tone + steps, 1, 10), shift: 0)
            } else {
                s.skin = Skin(tone: nil, shift: clamp(cur.shift + steps, -9, 9))
            }
        case .setHairColor(let c): s.hair.color = c; s.hair.bald = false
        case .setHairLength(let l): s.hair.length = l; s.hair.bald = false
        case .setHairTexture(let t): s.hair.texture = t; s.hair.bald = false
        case .setBald(let b):
            s.hair.bald = b
            if b { s.hair.color = nil; s.hair.length = nil; s.hair.texture = nil }
        case .setFacialHair(let f): s.facialHair = f
        case .setMakeup(let m): s.makeup = m
        case .adjustFace(let f, let d): s.face = adjusted(s.face, f, d)
        case .adjustBody(let f, let d): s.body = adjusted(s.body, f, d)
        case .setClothing(let slot, let item, let color, let mode):
            if mode == "recolor", s.clothing[slot] != nil {
                s.clothing[slot]?.color = color
            } else {
                if slot == "outfit" {
                    ["top", "bottom", "outerwear"].forEach { s.clothing.removeValue(forKey: $0) }
                } else if slot == "top" || slot == "bottom" {
                    s.clothing.removeValue(forKey: "outfit")
                }
                s.clothing[slot] = Garment(item: item, color: color, mode: mode)
            }
        case .removeClothing(let slot):
            if slot == "all" { s.clothing = [:] } else { s.clothing.removeValue(forKey: slot) }
        case .addAccessory(let k):
            if !s.accessories.contains(k) { s.accessories = (s.accessories + [k]).sorted() }
        case .removeAccessory(let k): s.accessories.removeAll { $0 == k }
        case .setHandObject(let a, let src, let tgt, let col):
            s.handObject = HandObject(action: a, source: src, target: tgt, color: col)
        case .clearHandObject: s.handObject = nil
        case .undo, .reset: break // handled by TransformationSession
        }
        return s
    }

    private func adjusted(_ dict: [String: Double], _ key: String, _ delta: Double) -> [String: Double] {
        var d = dict
        let v = ((min(1, max(-1, (d[key] ?? 0) + delta))) * 1000).rounded() / 1000
        if v == 0 { d.removeValue(forKey: key) } else { d[key] = v }
        return d
    }
}

@inline(__always) func clamp(_ v: Int, _ lo: Int, _ hi: Int) -> Int { max(lo, min(hi, v)) }
