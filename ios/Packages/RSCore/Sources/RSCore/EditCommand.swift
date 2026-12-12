import Foundation

public enum HandObjectAction: String, Codable, Sendable, CaseIterable {
    case replace, remove, add, recolor
}

/// One atomic edit produced by the parser (rule-based or Foundation Models) or by the touch UI.
/// JSON form matches `shared/fixtures/commands.json`: `{"op": "...", ...}`.
public enum EditCommand: Equatable, Sendable {
    case setGender(String)                       // feminine | masculine | androgynous
    case setAge(years: Int)
    case shiftAge(years: Int)
    case setSkinTone(tone: Int)                  // 1 (very fair) ... 10 (very deep)
    case shiftSkinTone(steps: Int)
    case setHairColor(String)
    case setHairLength(String)                   // buzz | short | medium | long
    case setHairTexture(String)                  // straight | wavy | curly | coily
    case setBald(Bool)
    case setFacialHair(String)                   // none | stubble | full beard | mustache | goatee
    case setMakeup(String)                       // none | subtle | glam
    case adjustFace(feature: String, delta: Double)
    case adjustBody(feature: String, delta: Double)
    case setClothing(slot: String, item: String, color: String?, mode: String)
    case removeClothing(slot: String)            // slot or "all"
    case addAccessory(kind: String)
    case removeAccessory(kind: String)
    case setHandObject(action: HandObjectAction, source: String?, target: String?, color: String?)
    case clearHandObject
    case undo
    case reset

    public var isControl: Bool { self == .undo || self == .reset }
}

extension EditCommand: Codable {
    private enum K: String, CodingKey {
        case op, value, years, tone, steps, feature, delta, slot, item, color, mode, kind, action, source, target
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let op = try c.decode(String.self, forKey: .op)
        switch op {
        case "setGender": self = .setGender(try c.decode(String.self, forKey: .value))
        case "setAge": self = .setAge(years: try c.decode(Int.self, forKey: .years))
        case "shiftAge": self = .shiftAge(years: try c.decode(Int.self, forKey: .years))
        case "setSkinTone": self = .setSkinTone(tone: try c.decode(Int.self, forKey: .tone))
        case "shiftSkinTone": self = .shiftSkinTone(steps: try c.decode(Int.self, forKey: .steps))
        case "setHairColor": self = .setHairColor(try c.decode(String.self, forKey: .value))
        case "setHairLength": self = .setHairLength(try c.decode(String.self, forKey: .value))
        case "setHairTexture": self = .setHairTexture(try c.decode(String.self, forKey: .value))
        case "setBald": self = .setBald(try c.decode(Bool.self, forKey: .value))
        case "setFacialHair": self = .setFacialHair(try c.decode(String.self, forKey: .value))
        case "setMakeup": self = .setMakeup(try c.decode(String.self, forKey: .value))
        case "adjustFace": self = .adjustFace(feature: try c.decode(String.self, forKey: .feature), delta: try c.decode(Double.self, forKey: .delta))
        case "adjustBody": self = .adjustBody(feature: try c.decode(String.self, forKey: .feature), delta: try c.decode(Double.self, forKey: .delta))
        case "setClothing":
            self = .setClothing(slot: try c.decode(String.self, forKey: .slot), item: try c.decode(String.self, forKey: .item),
                                color: try c.decodeIfPresent(String.self, forKey: .color), mode: try c.decodeIfPresent(String.self, forKey: .mode) ?? "replace")
        case "removeClothing": self = .removeClothing(slot: try c.decode(String.self, forKey: .slot))
        case "addAccessory": self = .addAccessory(kind: try c.decode(String.self, forKey: .kind))
        case "removeAccessory": self = .removeAccessory(kind: try c.decode(String.self, forKey: .kind))
        case "setHandObject":
            self = .setHandObject(action: try c.decode(HandObjectAction.self, forKey: .action),
                                  source: try c.decodeIfPresent(String.self, forKey: .source),
                                  target: try c.decodeIfPresent(String.self, forKey: .target),
                                  color: try c.decodeIfPresent(String.self, forKey: .color))
        case "clearHandObject": self = .clearHandObject
        case "undo": self = .undo
        case "reset": self = .reset
        default:
            throw DecodingError.dataCorruptedError(forKey: .op, in: c, debugDescription: "unknown op \(op)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        switch self {
        case .setGender(let v): try c.encode("setGender", forKey: .op); try c.encode(v, forKey: .value)
        case .setAge(let y): try c.encode("setAge", forKey: .op); try c.encode(y, forKey: .years)
        case .shiftAge(let y): try c.encode("shiftAge", forKey: .op); try c.encode(y, forKey: .years)
        case .setSkinTone(let t): try c.encode("setSkinTone", forKey: .op); try c.encode(t, forKey: .tone)
        case .shiftSkinTone(let s): try c.encode("shiftSkinTone", forKey: .op); try c.encode(s, forKey: .steps)
        case .setHairColor(let v): try c.encode("setHairColor", forKey: .op); try c.encode(v, forKey: .value)
        case .setHairLength(let v): try c.encode("setHairLength", forKey: .op); try c.encode(v, forKey: .value)
        case .setHairTexture(let v): try c.encode("setHairTexture", forKey: .op); try c.encode(v, forKey: .value)
        case .setBald(let v): try c.encode("setBald", forKey: .op); try c.encode(v, forKey: .value)
        case .setFacialHair(let v): try c.encode("setFacialHair", forKey: .op); try c.encode(v, forKey: .value)
        case .setMakeup(let v): try c.encode("setMakeup", forKey: .op); try c.encode(v, forKey: .value)
        case .adjustFace(let f, let d): try c.encode("adjustFace", forKey: .op); try c.encode(f, forKey: .feature); try c.encode(d, forKey: .delta)
        case .adjustBody(let f, let d): try c.encode("adjustBody", forKey: .op); try c.encode(f, forKey: .feature); try c.encode(d, forKey: .delta)
        case .setClothing(let slot, let item, let color, let mode):
            try c.encode("setClothing", forKey: .op); try c.encode(slot, forKey: .slot); try c.encode(item, forKey: .item)
            try c.encode(color, forKey: .color); try c.encode(mode, forKey: .mode)
        case .removeClothing(let slot): try c.encode("removeClothing", forKey: .op); try c.encode(slot, forKey: .slot)
        case .addAccessory(let k): try c.encode("addAccessory", forKey: .op); try c.encode(k, forKey: .kind)
        case .removeAccessory(let k): try c.encode("removeAccessory", forKey: .op); try c.encode(k, forKey: .kind)
        case .setHandObject(let a, let s, let t, let col):
            try c.encode("setHandObject", forKey: .op); try c.encode(a, forKey: .action)
            try c.encode(s, forKey: .source); try c.encode(t, forKey: .target); try c.encode(col, forKey: .color)
        case .clearHandObject: try c.encode("clearHandObject", forKey: .op)
        case .undo: try c.encode("undo", forKey: .op)
        case .reset: try c.encode("reset", forKey: .op)
        }
    }
}
