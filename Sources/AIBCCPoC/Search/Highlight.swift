import SwiftUI

/// Where the list-search words and the ⌘F find text occur, and how a
/// SwiftUI text paints them (FD-01). The rendered Markdown does the same in
/// `Renderer/src/highlight.js`; keep the two in step.
///
/// The two never fight for one look: a word is underlined on a light teal
/// fill (why the list found this; while finding, the underline alone), the
/// find text is filled yellow, and the current place is orange and bold.
/// Where they overlap the fill is the find text's and the underline stays.
/// The places are the find text's, or the words' while it is blank (their
/// own ↑↓, `FindState.stepTerms`). Matching is literal here: SwiftUI shows
/// white space as it is, unlike HTML.
enum Highlight {
    typealias Fill = AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute
    typealias Underline = AttributeScopes.SwiftUIAttributes.UnderlineStyleAttribute
    typealias Ink = AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute

    static let termFill = Tokens.teal.opacity(0.18)
    static let findFill = Color(red: 1, green: 0.85, blue: 0.2).opacity(0.75)
    static let currentFill = Color(red: 1, green: 0.62, blue: 0.04)

    /// One painted piece of a text; pieces cover the text in order.
    struct Segment: Equatable {
        let range: Range<String.Index>
        let term: Bool
        let find: Bool
        /// The ⌘G place this piece belongs to, counted within the text.
        let target: Int?
    }

    /// A ⌘G place in a list of rows: the row and the place within it.
    struct Place: Equatable {
        let row: String
        let index: Int
    }

    static func isBlank(_ find: String) -> Bool {
        find.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Where `needle` occurs, any case, taken literally, not overlapping;
    /// nowhere for a blank needle.
    static func ranges(of needle: String, in text: String) -> [Range<String.Index>] {
        guard !isBlank(needle) else { return [] }
        var found: [Range<String.Index>] = []
        var from = text.startIndex
        while from < text.endIndex, let range = text.range(of: needle, options: .caseInsensitive, range: from ..< text.endIndex) {
            guard !range.isEmpty else { break }
            found.append(range)
            from = range.upperBound
        }
        return found
    }

    /// Where any of the words occurs; words that overlap or touch are one place.
    static func termRanges(_ terms: [String], in text: String) -> [Range<String.Index>] {
        let sorted = terms.flatMap { ranges(of: $0, in: text) }.sorted { $0.lowerBound < $1.lowerBound }
        return sorted.reduce(into: []) { merged, next in
            if let last = merged.last, next.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound ..< max(last.upperBound, next.upperBound)
            } else {
                merged.append(next)
            }
        }
    }

    /// The places ⌘G steps through: the find text, or the words while it is blank.
    static func targets(in text: String, terms: [String], find: String) -> [Range<String.Index>] {
        isBlank(find) ? termRanges(terms, in: text) : ranges(of: find, in: text)
    }

    /// The text cut at every edge of a word or find match.
    static func segments(of text: String, terms: [String], find: String) -> [Segment] {
        let words = termRanges(terms, in: text)
        let finds = ranges(of: find, in: text)
        let places = isBlank(find) ? words : finds
        let edges = Set([text.startIndex, text.endIndex] + (words + finds).flatMap { [$0.lowerBound, $0.upperBound] }).sorted()
        return zip(edges, edges.dropFirst()).compactMap { lower, upper in
            guard lower < upper else { return nil }
            let inside = { (range: Range<String.Index>) in range.lowerBound <= lower && upper <= range.upperBound }
            return Segment(range: lower ..< upper, term: words.contains(where: inside), find: finds.contains(where: inside),
                           target: places.firstIndex(where: inside))
        }
    }

    /// Every ⌘G place across rows, in row order.
    static func places(in rows: [(String, String)], terms: [String], find: String) -> [Place] {
        rows.flatMap { row, text in
            targets(in: text, terms: terms, find: find).indices.map { Place(row: row, index: $0) }
        }
    }

    /// The text painted: words underlined on teal, the find text yellow,
    /// the `current` place (counted within this text) orange.
    static func attributed(_ text: String, terms: [String], find: String, current: Int?) -> AttributedString {
        segments(of: text, terms: terms, find: find).reduce(into: AttributedString()) { painted, segment in
            var piece = AttributedString(text[segment.range])
            let isCurrent = current != nil && segment.target == current
            if segment.term {
                piece[Underline.self] = Text.LineStyle(pattern: .solid, color: Tokens.teal)
                // While finding, the words keep only their underline.
                if isBlank(find) { piece[Fill.self] = termFill }
            }
            if segment.find { piece[Fill.self] = findFill }
            if isCurrent {
                piece[Fill.self] = currentFill
                // Not by color alone.
                piece.inlinePresentationIntent = .stronglyEmphasized
            }
            // Dark text on the yellow and orange fills, in dark mode too.
            if segment.find || isCurrent { piece[Ink.self] = .black }
            painted.append(piece)
        }
    }
}
