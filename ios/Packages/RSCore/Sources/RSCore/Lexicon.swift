import Foundation

/// Typed view of `lexicon.json` (canonical copy: `shared/lexicon.json`, synced by
/// `scripts/sync_shared.sh`). Dictionaries are iterated through `sortedEntries` so that results
/// never depend on hash ordering and match the Python reference implementation exactly.
public struct Lexicon: Decodable, Sendable {
    public struct Age: Decodable, Sendable {
        public struct Relative: Decodable, Sendable { public let words: [String]; public let years: Int }
        public let unitWords: [String]
        public let decades: [String: Int]
        public let relative: [Relative]
    }
    public struct Skin: Decodable, Sendable {
        public let nouns: [String]
        public let personNouns: [String]
        public let tones: [String: Int]
        public let darker: [String]
        public let lighter: [String]
        public let step: Int
    }
    public struct Hair: Decodable, Sendable {
        public let nouns: [String]
        public let length: [String: [String]]
        public let texture: [String: [String]]
        public let bald: [String]
        public let colors: [String: [String]]
    }
    public struct Makeup: Decodable, Sendable {
        public let nouns: [String]
        public let styles: [String: [String]]
        public let `default`: String
    }
    public struct Face: Decodable, Sendable {
        public let features: [String: [String]]
        public let increase: [String]
        public let decrease: [String]
        public let step: Double
    }
    public struct Body: Decodable, Sendable {
        public let phrases: [String: [String]]
        public let step: Double
    }
    public struct Clothing: Decodable, Sendable {
        public let slots: [String: [String]]
        public let allClothes: [String]
        public let recolor: [String]
        public let translations: [String: String]
    }
    public struct ColorSpec: Decodable, Sendable { public let words: [String]; public let hex: String }
    public struct ObjectSpec: Decodable, Sendable { public let words: [String]; public let emoji: String }

    public let version: Int
    public let undo: [String]
    public let reset: [String]
    public let removal: [String]
    public let sentenceSeparators: [String]
    public let clauseSeparators: [String]
    public let gender: [String: [String]]
    public let age: Age
    public let skin: Skin
    public let hair: Hair
    public let facialHair: [String: [String]]
    public let makeup: Makeup
    public let face: Face
    public let body: Body
    public let clothing: Clothing
    public let accessories: [String: [String]]
    public let colors: [String: ColorSpec]
    public let objects: [String: ObjectSpec]
    public let handCues: [String]
    public let replaceVerbs: [String]
    public let replaceSeparators: [String]
    public let addVerbs: [String]
    public let recolorVerbs: [String]
    public let determiners: [String]
    public let fillers: [String]

    /// Lexicon bundled with the package.
    public static let bundled: Lexicon = {
        guard let url = Bundle.module.url(forResource: "lexicon", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let lex = try? JSONDecoder().decode(Lexicon.self, from: data) else {
            fatalError("RSCore: lexicon.json missing or invalid in bundle")
        }
        return lex
    }()

    public func hex(forColor name: String) -> String? { colors[name]?.hex }
    public func emoji(forObject name: String) -> String? { objects[name]?.emoji }
}

extension Dictionary where Key == String {
    /// Entries sorted by key (deterministic, mirrors Python `items()` helper).
    var sortedEntries: [(key: String, value: Value)] { sorted { $0.key < $1.key } }
}

extension Dictionary where Key == String, Value == [String] {
    /// Entries whose longest phrase is longest first; ties by key (mirrors `items_longest_first`).
    var longestFirstEntries: [(key: String, value: [String])] {
        sorted { a, b in
            let la = a.value.map(\.count).max() ?? 0
            let lb = b.value.map(\.count).max() ?? 0
            return la != lb ? la > lb : a.key < b.key
        }
    }
}
