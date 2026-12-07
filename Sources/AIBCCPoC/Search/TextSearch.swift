import Foundation

/// The word search History and Wiki share (HS-02b, WK-02a): every
/// whitespace-separated word must appear somewhere (any case), and a word
/// the row does not show is pointed at by the line it was found on.
enum TextSearch {
    static func words(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Every term in at least one of the fields; no terms match everything.
    static func matchesAll(_ terms: [String], in fields: [String]) -> Bool {
        terms.allSatisfy { term in fields.contains { $0.range(of: term, options: .caseInsensitive) != nil } }
    }

    /// The terms none of the visible fields shows.
    static func hidden(_ terms: [String], visible: [String]) -> [String] {
        terms.filter { !matchesAll([$0], in: visible) }
    }

    /// The first line of `text` (trimmed, not empty, not skipped) whose
    /// stripped form holds one of `terms`, cut to start `lead` characters
    /// before the match.
    static func snippet(in text: String, terms: [String], lead: Int,
                        skip: (String) -> Bool, strip: (String) -> String) -> String? {
        guard !terms.isEmpty else { return nil }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || skip(line) { continue }
            let shown = strip(line)
            guard let found = terms.lazy.compactMap({ shown.range(of: $0, options: .caseInsensitive) }).first else { continue }
            let before = shown.distance(from: shown.startIndex, to: found.lowerBound)
            guard before > lead else { return shown }
            return "…" + String(shown.dropFirst(before - lead))
        }
        return nil
    }
}
