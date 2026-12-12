import Foundation

public struct ParseResult: Equatable, Sendable {
    public var commands: [EditCommand] = []
    /// Clauses that produced no command (shown to the user as "pas compris").
    public var unparsed: [String] = []
    public init(commands: [EditCommand] = [], unparsed: [String] = []) {
        self.commands = commands
        self.unparsed = unparsed
    }
}

/// Deterministic French/English command parser driven by `lexicon.json`.
/// Line-by-line port of `RuleBasedParser` in `backend/rsai_backend/engine.py`; both pass
/// `shared/fixtures/commands.json`. Used offline, and as fallback when Apple Foundation Models is
/// unavailable (device without Apple Intelligence) or fails.
public struct RuleBasedParser: Sendable {
    public let lex: Lexicon
    public init(lexicon: Lexicon = .bundled) { self.lex = lexicon }

    typealias T = TextMatching

    // MARK: lookups (longest match wins, ties by sorted key)
    func color(_ text: String) -> (name: String, phrase: String)? {
        var best: (name: String, phrase: String)?
        for (name, spec) in lex.colors.sortedEntries {
            if let m = T.findAny(text, spec.words), m.count > (best?.phrase.count ?? 0) { best = (name: name, phrase: m) }
        }
        return best
    }

    func object(_ text: String) -> (name: String, phrase: String)? {
        var best: (name: String, phrase: String)?
        for (name, spec) in lex.objects.sortedEntries {
            if let m = T.findAny(text, spec.words), m.count > (best?.phrase.count ?? 0) { best = (name: name, phrase: m) }
        }
        return best
    }

    func clothingSlot(_ text: String) -> (slot: String, noun: String)? {
        var best: (slot: String, noun: String)?
        for (slot, words) in lex.clothing.slots.sortedEntries {
            if let m = T.findAny(text, words), m.count > (best?.noun.count ?? 0) { best = (slot: slot, noun: m) }
        }
        return best
    }

    // MARK: public
    public func parse(_ raw: String) -> ParseResult {
        let text = T.normalize(raw)
        var result = ParseResult()
        guard !text.isEmpty else { return result }
        if T.findAny(text, lex.reset) != nil { result.commands = [.reset]; return result }
        if T.findAny(text, lex.undo) != nil { result.commands = [.undo]; return result }
        for sentence in T.split([text], by: lex.sentenceSeparators) {
            parseSentence(sentence, &result)
        }
        return result
    }

    private func parseSentence(_ sentence: String, _ result: inout ParseResult) {
        guard let remainder = parseReplace(sentence, &result) else { return }
        var topic: String?
        for clause in T.split([remainder], by: lex.clauseSeparators) {
            let before = result.commands.count
            topic = parseClause(clause, topic, &result)
            if result.commands.count == before && !isFiller(clause) {
                result.unparsed.append(clause)
            }
        }
    }

    private func isFiller(_ clause: String) -> Bool {
        var rest = clause
        let words = (lex.fillers + lex.determiners).enumerated().sorted { a, b in
            a.element.count != b.element.count ? a.element.count > b.element.count : a.offset < b.offset
        }.map(\.element)
        for f in words { while T.contains(rest, f) { rest = T.consume(rest, f) } }
        return rest.isEmpty
    }

    // MARK: "remplace X par Y"
    private func parseReplace(_ sentence: String, _ result: inout ParseResult) -> String? {
        let padded = " \(sentence) "
        var verbRange: Range<String.Index>?
        for v in lex.replaceVerbs.sorted(by: { $0.count > $1.count }) {
            if let r = padded.range(of: " \(v) "), verbRange == nil || r.lowerBound < verbRange!.lowerBound {
                verbRange = r
            }
        }
        guard let vr = verbRange else { return sentence }
        let afterVerb = String(padded[vr.upperBound...])
        let head = String(padded[..<vr.lowerBound]).trimmingCharacters(in: .whitespaces)
        let paddedAfter = " \(afterVerb) "
        for sep in lex.replaceSeparators {
            guard let sr = paddedAfter.range(of: sep) else { continue }
            let source = String(paddedAfter[..<sr.lowerBound]).trimmingCharacters(in: .whitespaces)
            let target = String(paddedAfter[sr.upperBound...]).trimmingCharacters(in: .whitespaces)
            if source.isEmpty || target.isEmpty { continue }

            let allClothes = T.findAny(source, lex.clothing.allClothes)
            let srcSlot = clothingSlot(source)
            if allClothes != nil || srcSlot != nil {
                guard let tgtSlot = clothingSlot(target) else { continue }
                if allClothes != nil && srcSlot == nil {
                    result.commands.append(.removeClothing(slot: "all"))
                } else if let srcSlot, tgtSlot.slot != srcSlot.slot {
                    result.commands.append(.removeClothing(slot: srcSlot.slot))
                }
                return [head, target].filter { !$0.isEmpty }.joined(separator: " ")
            }

            let objSrc = object(source)
            let cue = T.findAny(source, lex.handCues)
            if objSrc != nil || cue != nil {
                if sep == " en ", let c = color(target), object(target) == nil {
                    result.commands.append(.setHandObject(action: .recolor, source: objSrc?.name, target: nil, color: c.name))
                    return head
                }
                let objTgt = object(target)
                let targetText = T.stripDeterminers(target, lex.determiners)
                result.commands.append(.setHandObject(action: .replace, source: objSrc?.name,
                                                      target: objTgt?.name ?? targetText, color: nil))
                return head
            }
        }
        return sentence
    }

    // MARK: clauses
    private func parseClause(_ clause: String, _ incomingTopic: String?, _ result: inout ParseResult) -> String? {
        var topic = incomingTopic
        var text = clause
        let removing = T.findAny(text, lex.removal) != nil

        // Hand object add / remove / recolor
        let cue = T.findAny(text, lex.handCues)
        let obj = object(text)
        if cue != nil || (obj != nil && clothingSlot(text) == nil) {
            if cue != nil, T.findAny(text, lex.addVerbs) != nil, let obj, !removing {
                result.commands.append(.setHandObject(action: .add, source: nil, target: obj.name, color: nil))
                return "hand"
            }
            if removing && (cue != nil || obj != nil) {
                result.commands.append(.setHandObject(action: .remove, source: obj?.name, target: nil, color: nil))
                return "hand"
            }
            if let c = color(text),
               T.findAny(text, lex.recolorVerbs) != nil || T.findAny(text, lex.clothing.recolor) != nil,
               cue != nil || obj != nil {
                result.commands.append(.setHandObject(action: .recolor, source: obj?.name, target: nil, color: c.name))
                return "hand"
            }
        }

        // Accessories
        for (kind, words) in lex.accessories.longestFirstEntries {
            if let m = T.findAny(text, words) {
                result.commands.append(removing ? .removeAccessory(kind: kind) : .addAccessory(kind: kind))
                text = T.consume(text, m)
                topic = "accessory"
            }
        }

        // Facial hair
        for (style, words) in lex.facialHair.longestFirstEntries {
            if let m = T.findAny(text, words) {
                result.commands.append(.setFacialHair(removing ? "none" : style))
                text = T.consume(text, m)
                topic = "facialHair"
                break
            }
        }

        // Clothing
        var slot = clothingSlot(text)
        if let s = slot, T.findAny(text, lex.hair.nouns) != nil,
           lex.hair.length.values.contains(where: { $0.contains(s.noun) }) {
            slot = nil // "short hair" is a hair length, not shorts
        }
        if let found = slot {
            let slotName = found.slot, noun = found.noun
            if removing {
                result.commands.append(.removeClothing(slot: slotName))
            } else {
                let c = color(T.consume(text, noun))
                let mode = T.findAny(text, lex.clothing.recolor) != nil ? "recolor" : "replace"
                let item = lex.clothing.translations[noun] ?? noun
                result.commands.append(.setClothing(slot: slotName, item: item, color: c?.name, mode: mode))
                if let c { text = T.consume(text, c.phrase) }
            }
            text = T.consume(text, noun)
            topic = "clothing:\(slotName)"
        } else if let t = topic, t.hasPrefix("clothing:"), !removing {
            if let c = color(text), T.findAny(text, lex.hair.nouns) == nil {
                let wanted = String(t.dropFirst("clothing:".count))
                if let idx = result.commands.lastIndex(where: {
                    if case .setClothing(let s, _, _, _) = $0 { return s == wanted } else { return false }
                }), case .setClothing(let s, let item, _, let mode) = result.commands[idx] {
                    result.commands[idx] = .setClothing(slot: s, item: item, color: c.name, mode: mode)
                }
                text = T.consume(text, c.phrase)
            }
        }

        // Hair
        let hair = lex.hair
        let hairNoun = T.findAny(text, hair.nouns)
        if let bald = T.findAny(text, hair.bald) {
            result.commands.append(.setBald(!removing))
            text = T.consume(text, bald)
            topic = "hair"
        }
        if hairNoun != nil || topic == "hair" {
            var found = false
            for (length, words) in hair.length.longestFirstEntries {
                if let m = T.findAny(text, words) {
                    result.commands.append(.setHairLength(length))
                    text = T.consume(text, m); found = true
                    break
                }
            }
            for (texture, words) in hair.texture.sortedEntries {
                if let m = T.findAny(text, words) {
                    result.commands.append(.setHairTexture(texture))
                    text = T.consume(text, m); found = true
                    break
                }
            }
            var hairColor: (name: String, phrase: String)?
            for (name, words) in hair.colors.sortedEntries {
                if let m = T.findAny(text, words), m.count > (hairColor?.phrase.count ?? 0) { hairColor = (name: name, phrase: m) }
            }
            if hairColor == nil, let c = color(text) { hairColor = (name: c.name, phrase: c.phrase) }
            if let hc = hairColor {
                result.commands.append(.setHairColor(hc.name))
                text = T.consume(text, hc.phrase); found = true
            }
            if hairNoun != nil && removing && !found { result.commands.append(.setBald(true)) }
            if let hn = hairNoun { text = T.consume(text, hn); topic = "hair" } else if found { topic = "hair" }
        }

        // Makeup
        let mk = lex.makeup
        let mkNoun = T.findAny(text, mk.nouns)
        if mkNoun != nil || topic == "makeup" {
            var style: String?
            for (s, words) in mk.styles.sortedEntries where T.findAny(text, words) != nil { style = s; break }
            if mkNoun != nil || style != nil {
                result.commands.append(.setMakeup(removing ? "none" : (style ?? mk.default)))
                topic = "makeup"
            }
            if let n = mkNoun { text = T.consume(text, n) }
        }

        // Face features
        var faceHit = false
        for (feature, words) in lex.face.features.sortedEntries {
            guard let m = T.findAny(text, words) else { continue }
            let inc = T.findAny(text, lex.face.increase)
            let dec = T.findAny(text, lex.face.decrease)
            if inc != nil || dec != nil {
                let positive = inc != nil && (dec == nil || inc!.count >= dec!.count)
                result.commands.append(.adjustFace(feature: feature, delta: positive ? lex.face.step : -lex.face.step))
                text = T.consume(text, m)
                faceHit = true
                topic = "face"
            }
        }

        // Body
        if !faceHit {
            for (key, phrases) in lex.body.phrases.longestFirstEntries {
                if let m = T.findAny(text, phrases) {
                    let parts = key.split(separator: ":").map(String.init)
                    result.commands.append(.adjustBody(feature: parts[0], delta: parts[1] == "+" ? lex.body.step : -lex.body.step))
                    text = T.consume(text, m)
                    topic = "body"
                }
            }
        }

        // Skin tone
        let skin = lex.skin
        let darker = T.findAny(text, skin.darker)
        let lighter = T.findAny(text, skin.lighter)
        let skinNoun = T.findAny(text, skin.nouns)
        if skinNoun != nil, let rel = darker ?? lighter {
            result.commands.append(.shiftSkinTone(steps: darker != nil ? skin.step : -skin.step))
            text = T.consume(text, rel)
            topic = "skin"
        } else if let tone = skinTone(text, hasSkinNoun: skinNoun != nil) {
            result.commands.append(.setSkinTone(tone: tone.level))
            text = T.consume(text, tone.phrase)
            topic = "skin"
        }

        // Gender
        for (g, words) in lex.gender.sortedEntries where T.findAny(text, words) != nil {
            result.commands.append(.setGender(g))
            topic = "identity"
            break
        }

        // Age
        if let a = age(text) {
            result.commands.append(a)
            topic = "identity"
        }
        return topic
    }

    private func skinTone(_ text: String, hasSkinNoun: Bool) -> (level: Int, phrase: String)? {
        let tones = lex.skin.tones.sorted { a, b in a.key.count != b.key.count ? a.key.count > b.key.count : a.key < b.key }
        if hasSkinNoun {
            for (phrase, level) in tones where T.contains(text, phrase) { return (level, phrase) }
            return nil
        }
        for (phrase, level) in tones {
            for noun in lex.skin.personNouns {
                if T.contains(text, "\(noun) \(phrase)") || T.contains(text, "\(phrase) \(noun)") { return (level, phrase) }
            }
        }
        return nil
    }

    private func age(_ text: String) -> EditCommand? {
        let units = lex.age.unitWords.joined(separator: "|")
        if let re = try? NSRegularExpression(pattern: "\\b(\\d{1,3})\\s+(?:\(units))\\b"),
           let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let r = Range(m.range(at: 1), in: text), let years = Int(text[r]), (1...110).contains(years) {
            return .setAge(years: years)
        }
        for (word, years) in lex.age.decades.sortedEntries where T.contains(text, word) {
            return .setAge(years: years)
        }
        var best: (hit: String, years: Int)?
        for rule in lex.age.relative {
            if let hit = T.findAny(text, rule.words), hit.count > (best?.hit.count ?? 0) { best = (hit: hit, years: rule.years) }
        }
        if let best { return .shiftAge(years: best.years) }
        return nil
    }
}
