import Foundation

/// Turns an `AppearanceState` into an English prompt for the generative (cloud) tier, and tells
/// which edits the on-device tier cannot render. Mirrors `compose_prompt` / `needs_generative`.
public enum PromptComposer {
    static let skinWords: [Int: String] = [
        1: "very fair porcelain", 2: "fair", 3: "light", 4: "light-medium", 5: "olive",
        6: "medium tan", 7: "medium brown", 8: "dark brown", 9: "deep dark brown", 10: "very deep ebony",
    ]
    static let featureWords: [String: (String, String)] = [
        "nose": ("a larger nose", "a smaller, finer nose"),
        "lips": ("fuller lips", "thinner lips"),
        "eyes": ("larger eyes", "smaller eyes"),
        "brows": ("thicker eyebrows", "thinner eyebrows"),
        "jaw": ("a strong, defined jawline", "a softer, slimmer jawline"),
        "cheekbones": ("high, prominent cheekbones", "softer cheekbones"),
        "faceWidth": ("a wider face", "a slimmer face"),
    ]
    static let bodyWords: [String: (String, String)] = [
        "shoulders": ("broad shoulders", "narrow shoulders"),
        "weight": ("a heavier, curvier build", "a slimmer build"),
        "muscle": ("a muscular, athletic build", "a less muscular build"),
    ]
    static let accessoryWords: [String: String] = [
        "sunglasses": "sunglasses", "glasses": "glasses", "earrings": "earrings", "necklace": "a necklace",
        "watch": "a wristwatch", "bracelet": "a bracelet", "ring": "a ring", "scarf": "a scarf",
        "tie": "a tie", "headphones": "headphones",
    ]
    /// Accessories the local renderer draws itself (anchored on face landmarks).
    public static let locallyRenderedAccessories: Set<String> = ["glasses", "sunglasses"]

    public static func generativeEdits(_ s: AppearanceState) -> [String] {
        var out: [String] = []
        if s.gender != nil { out.append("gender") }
        if s.age != nil { out.append("age") }
        if s.hair.length != nil || s.hair.texture != nil || s.hair.bald { out.append("hair shape") }
        if let f = s.facialHair, f != "none" { out.append("facial hair") }
        for (slot, g) in s.clothing.sortedEntries where g.mode != "recolor" { out.append("clothing:\(slot)") }
        if s.body.values.contains(where: { $0 != 0 }) { out.append("body shape") }
        if let h = s.handObject, h.action != .recolor { out.append("hand object") }
        for a in s.accessories where !locallyRenderedAccessories.contains(a) { out.append("accessory:\(a)") }
        return out
    }

    public static func prompt(for s: AppearanceState) -> String {
        var parts: [String] = []
        var who: String
        switch s.gender {
        case "feminine": who = "a woman"
        case "masculine": who = "a man"
        case "androgynous": who = "an androgynous person"
        default: who = "the person"
        }
        if let age = s.age {
            if age.mode == .absolute { who += " around \(age.years) years old" }
            else if age.years > 0 { who += " who looks about \(age.years) years older" }
            else if age.years < 0 { who += " who looks about \(-age.years) years younger" }
        }
        var details: [String] = []
        if let skin = s.skin {
            if let tone = skin.tone, let w = skinWords[tone] { details.append("\(w) skin") }
            else if skin.shift > 0 { details.append("noticeably darker skin") }
            else if skin.shift < 0 { details.append("noticeably lighter skin") }
        }
        if s.hair.bald {
            details.append("a shaved bald head")
        } else if s.hair.length != nil || s.hair.texture != nil || s.hair.color != nil {
            let lengthWord: String? = ["buzz": "very short buzz-cut", "short": "short", "medium": "shoulder-length", "long": "long"][s.hair.length ?? ""]
            let words = [lengthWord, s.hair.texture, s.hair.color].compactMap { $0 }
            details.append(words.joined(separator: " ") + " hair")
        }
        if let f = s.facialHair { details.append(f == "none" ? "a clean-shaven face" : "a \(f)") }
        switch s.makeup {
        case "subtle": details.append("subtle natural makeup")
        case "glam": details.append("bold glamorous makeup")
        case "none": details.append("no makeup")
        default: break
        }
        for (f, v) in s.face.sortedEntries { if let w = featureWords[f] { details.append(v > 0 ? w.0 : w.1) } }
        for (f, v) in s.body.sortedEntries { if let w = bodyWords[f] { details.append(v > 0 ? w.0 : w.1) } }

        var sentence = who == "the person" ? "Transform the person" : "Transform the person into \(who)"
        if !details.isEmpty { sentence += " with " + join(details) }
        parts.append(sentence + ".")

        var wearing: [String] = []
        for slot in ["outfit", "outerwear", "top", "bottom", "shoes", "headwear"] {
            if let g = s.clothing[slot] {
                let w = [g.color, g.item].compactMap { $0 }.joined(separator: " ")
                wearing.append(w.hasSuffix("s") ? w : "a \(w)")
            }
        }
        let acc = s.accessories.map { accessoryWords[$0] ?? $0 }
        if !wearing.isEmpty || !acc.isEmpty { parts.append("They are wearing " + join(wearing + acc) + ".") }

        if let h = s.handObject {
            let src = h.source ?? "object"
            switch h.action {
            case .replace: parts.append("The \(src) in their hand is replaced by a \(h.target ?? "different object"), held naturally with the same grip.")
            case .add: parts.append("They are holding a \(h.target ?? "object") in their hand.")
            case .remove: parts.append("Their hand is empty: the \(src) they were holding is gone.")
            case .recolor: parts.append("The \(src) in their hand is \(h.color ?? "a different color").")
            }
        }
        parts.append("Keep the same pose, motion, background, lighting and framing. Photorealistic.")
        return parts.joined(separator: " ")
    }

    static func join(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + items.last!
    }
}
