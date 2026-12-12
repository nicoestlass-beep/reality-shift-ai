import Foundation

/// Text helpers shared by the parser. Semantics mirror `backend/rsai_backend/engine.py`.
public enum TextMatching {
    /// lowercase, strip accents, every non-alphanumeric char -> space, collapse spaces.
    public static func normalize(_ text: String) -> String {
        let pre = text
            .replacingOccurrences(of: "œ", with: "oe").replacingOccurrences(of: "Œ", with: "oe")
            .replacingOccurrences(of: "æ", with: "ae")
            .lowercased()
            .decomposedStringWithCanonicalMapping
        var out = String.UnicodeScalarView()
        for scalar in pre.unicodeScalars {
            if scalar.properties.generalCategory == .nonspacingMark { continue }
            if CharacterSet.alphanumerics.contains(scalar) {
                out.append(scalar)
            } else {
                out.append(" ")
            }
        }
        return collapse(String(out))
    }

    static func collapse(_ s: String) -> String {
        s.split(whereSeparator: { $0 == " " }).joined(separator: " ")
    }

    static func contains(_ text: String, _ phrase: String) -> Bool {
        " \(text) ".contains(" \(phrase) ")
    }

    /// Longest phrase present (word boundary), or nil.
    static func findAny(_ text: String, _ phrases: [String]) -> String? {
        let ordered = phrases.enumerated().sorted { a, b in
            a.element.count != b.element.count ? a.element.count > b.element.count : a.offset < b.offset
        }
        for (_, p) in ordered where contains(text, p) { return p }
        return nil
    }

    /// Remove the first word-boundary occurrence of `phrase`.
    static func consume(_ text: String, _ phrase: String) -> String {
        var padded = " \(text) "
        if let r = padded.range(of: " \(phrase) ") {
            padded.replaceSubrange(r, with: " ")
        }
        return collapse(padded)
    }

    /// Python-like `" s ".split(sep)` applied to a list.
    static func split(_ parts: [String], by separators: [String]) -> [String] {
        var current = parts
        for sep in separators {
            current = current.flatMap { " \($0) ".components(separatedBy: sep) }
        }
        return current.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func stripDeterminers(_ text: String, _ determiners: [String]) -> String {
        var words = text.split(separator: " ").map(String.init)
        let set = Set(determiners)
        while let first = words.first, set.contains(first) { words.removeFirst() }
        return words.joined(separator: " ")
    }
}
