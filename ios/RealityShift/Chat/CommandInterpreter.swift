import Foundation
import RSCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Turns a chat message into edit commands, given the current state (for context such as
/// "encore plus foncé", "remets les cheveux d'avant").
protocol CommandInterpreter: Sendable {
    var name: String { get }
    func interpret(_ text: String, state: AppearanceState) async -> ParseResult
}

/// Deterministic, offline, instant. Always available; also the safety net for the LLM path.
struct RuleInterpreter: CommandInterpreter {
    let parser = RuleBasedParser()
    var name: String { "Règles locales" }
    func interpret(_ text: String, state: AppearanceState) async -> ParseResult { parser.parse(text) }
}

/// Picks the best available interpreter: Apple's on-device LLM (iOS 26+, Apple Intelligence
/// devices) with guided generation, falling back to rules when unavailable, failing, or when the
/// rules already understood everything (faster, no LLM call).
struct HybridInterpreter: CommandInterpreter {
    let rules = RuleInterpreter()
    let useLLM: Bool
    var name: String { "Hybride" }

    func interpret(_ text: String, state: AppearanceState) async -> ParseResult {
        let ruleResult = await rules.interpret(text, state: state)
        if !useLLM || (ruleResult.unparsed.isEmpty && !ruleResult.commands.isEmpty) { return ruleResult }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), FoundationModelsInterpreter.isAvailable {
            let llm = await FoundationModelsInterpreter().interpret(text, state: state)
            if !llm.commands.isEmpty { return llm }
        }
        #endif
        return ruleResult
    }
}

#if canImport(FoundationModels)
/// On-device Apple Foundation Model with guided generation (@Generable): the model can only output
/// a valid `TransformationPlan`, which is then mapped to the same `EditCommand`s as the rules.
/// No network, no API key.
@available(iOS 26.0, *)
struct FoundationModelsInterpreter: CommandInterpreter {
    var name: String { "Apple Intelligence (sur l'appareil)" }

    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    @Generable
    struct TransformationPlan {
        @Guide(description: "true if the user wants to undo the last change")
        var undo: Bool
        @Guide(description: "true if the user wants to go back to their original appearance")
        var resetAll: Bool
        @Guide(description: "feminine, masculine, androgynous, or empty if unchanged")
        var gender: String
        @Guide(description: "target apparent age in years, 0 if unchanged")
        var age: Int
        @Guide(description: "relative age change in years (e.g. 15 for older, -10 for younger), 0 if unchanged")
        var ageShift: Int
        @Guide(description: "target skin tone on the 1 (very fair) to 10 (very deep) scale, 0 if unchanged")
        var skinTone: Int
        @Guide(description: "relative skin tone change in steps: positive darker, negative lighter, 0 if unchanged")
        var skinShift: Int
        @Guide(description: "hair color in English (e.g. 'blonde', 'auburn red'), empty if unchanged")
        var hairColor: String
        @Guide(description: "buzz, short, medium, long, or empty")
        var hairLength: String
        @Guide(description: "straight, wavy, curly, coily, or empty")
        var hairTexture: String
        @Guide(description: "none, stubble, full beard, mustache, goatee, or empty if unchanged")
        var facialHair: String
        @Guide(description: "none, subtle, glam, or empty if unchanged")
        var makeup: String
        @Guide(description: "clothing changes")
        var clothing: [Garment]
        @Guide(description: "accessories to add, among: glasses, sunglasses, earrings, necklace, watch, bracelet, ring, scarf, tie, headphones")
        var addAccessories: [String]
        @Guide(description: "accessories to remove, same vocabulary")
        var removeAccessories: [String]
        @Guide(description: "replace, remove, add, recolor, or empty if the held object is not mentioned")
        var handAction: String
        @Guide(description: "the object currently held, in English, or empty")
        var handSource: String
        @Guide(description: "the new object in English (for replace/add), or empty")
        var handTarget: String
        @Guide(description: "new color in English for recolor, or empty")
        var handColor: String
    }

    @Generable
    struct Garment {
        @Guide(description: "top, bottom, outerwear, outfit, shoes, or headwear")
        var slot: String
        @Guide(description: "garment in English, e.g. 'sweater', 'suit', or empty to only recolor")
        var item: String
        @Guide(description: "color in English or empty")
        var color: String
        @Guide(description: "true if the garment should be removed")
        var remove: Bool
    }

    func interpret(_ text: String, state: AppearanceState) async -> ParseResult {
        let stateJSON = (try? String(data: JSONEncoder().encode(state), encoding: .utf8)) ?? "{}"
        let session = LanguageModelSession(instructions: """
            You control a live camera app that changes the user's OWN appearance. Convert the user's \
            request (often in French) into a TransformationPlan. Only fill fields the user asks to \
            change; leave others empty/0/false. Current appearance state (JSON): \(stateJSON)
            """)
        do {
            let response = try await session.respond(to: text, generating: TransformationPlan.self)
            return ParseResult(commands: Self.commands(from: response.content), unparsed: [])
        } catch {
            return ParseResult()
        }
    }

    static func commands(from p: TransformationPlan) -> [EditCommand] {
        if p.resetAll { return [.reset] }
        if p.undo { return [.undo] }
        var c: [EditCommand] = []
        func nonEmpty(_ s: String) -> String? { let t = s.trimmingCharacters(in: .whitespaces).lowercased(); return t.isEmpty ? nil : t }
        if let g = nonEmpty(p.gender), ["feminine", "masculine", "androgynous"].contains(g) { c.append(.setGender(g)) }
        if p.age > 0 { c.append(.setAge(years: min(100, p.age))) } else if p.ageShift != 0 { c.append(.shiftAge(years: p.ageShift)) }
        if (1...10).contains(p.skinTone) { c.append(.setSkinTone(tone: p.skinTone)) } else if p.skinShift != 0 { c.append(.shiftSkinTone(steps: p.skinShift)) }
        if let v = nonEmpty(p.hairColor) { c.append(.setHairColor(v)) }
        if let v = nonEmpty(p.hairLength), ["buzz", "short", "medium", "long"].contains(v) { c.append(.setHairLength(v)) }
        if let v = nonEmpty(p.hairTexture), ["straight", "wavy", "curly", "coily"].contains(v) { c.append(.setHairTexture(v)) }
        if let v = nonEmpty(p.facialHair) { c.append(.setFacialHair(v)) }
        if let v = nonEmpty(p.makeup), ["none", "subtle", "glam"].contains(v) { c.append(.setMakeup(v)) }
        let slots: Set = ["top", "bottom", "outerwear", "outfit", "shoes", "headwear"]
        for g in p.clothing {
            guard let slot = nonEmpty(g.slot), slots.contains(slot) else { continue }
            if g.remove { c.append(.removeClothing(slot: slot)); continue }
            let item = nonEmpty(g.item)
            c.append(.setClothing(slot: slot, item: item ?? slot, color: nonEmpty(g.color), mode: item == nil ? "recolor" : "replace"))
        }
        p.addAccessories.compactMap(nonEmpty).forEach { c.append(.addAccessory(kind: $0)) }
        p.removeAccessories.compactMap(nonEmpty).forEach { c.append(.removeAccessory(kind: $0)) }
        if let a = nonEmpty(p.handAction).flatMap(HandObjectAction.init(rawValue:)) {
            c.append(.setHandObject(action: a, source: nonEmpty(p.handSource), target: nonEmpty(p.handTarget), color: nonEmpty(p.handColor)))
        }
        return c
    }
}
#endif
