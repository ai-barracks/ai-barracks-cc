import Foundation

/// How the Wiki list is ordered (WK-02b, 2026-12-07).
enum WikiSort: String, CaseIterable, Identifiable, Sendable {
    case index, nameAscending, nameDescending, newest, oldest

    var id: String { rawValue }

    var label: String {
        switch self {
        case .index: "Index 순서"
        case .nameAscending: "이름 오름차순"
        case .nameDescending: "이름 내림차순"
        case .newest: "날짜 최신순"
        case .oldest: "날짜 오래된순"
        }
    }
}

/// Search and order for the Wiki list (WK-02, 2026-12-07, user: "히스토리탭에
/// 세션 검색기능 넣은것처럼 위키 탭에도 검색기능이 필요해! … 이름/날짜 오름/내림차순").
/// A topic matches when every word is in its Index name, file name,
/// summary, date or body; Index.md only by its own name, since its body
/// lists every topic. Index.md stays on top whatever the order.
enum WikiSearch {
    private struct Row {
        let file: URL
        let name: String
        let summary: String
        let updated: String
        let isIndex: Bool
    }

    /// `files` in Index order (as DocumentView lists them) → the files to show.
    static func arrange(_ files: [URL], wiki: WikiIndex, texts: [URL: String], query: String, sort: WikiSort) -> [URL] {
        let terms = TextSearch.words(query)
        let kept = files.map { row($0, wiki: wiki) }.filter { TextSearch.matchesAll(terms, in: fields($0, texts: texts)) }
        return (kept.filter(\.isIndex) + ordered(kept.filter { !$0.isIndex }, by: sort)).map(\.file)
    }

    /// The body line a search word was found on when the row's name,
    /// summary and date do not show it.
    static func snippet(for file: URL, wiki: WikiIndex, text: String?, query: String) -> String? {
        guard let text else { return nil }
        let row = row(file, wiki: wiki)
        return TextSearch.snippet(in: text, terms: TextSearch.hidden(TextSearch.words(query), visible: [row.name, row.summary, row.updated]),
                                  lead: AppConstants.Wiki.snippetLead,
                                  skip: { $0.hasPrefix("<!--") },
                                  strip: strip)
    }

    /// The first `yyyy-MM-dd` in an Index date cell; nil when there is none.
    static func day(_ updated: String) -> String? {
        guard let range = updated.range(of: "[0-9]{4}-[0-9]{2}-[0-9]{2}", options: .regularExpression) else { return nil }
        return String(updated[range])
    }

    /// Topic files only (Index.md is not a topic).
    static func topicCount(_ files: [URL]) -> Int {
        files.filter { !isIndex($0) }.count
    }

    /// Topic bodies for the search; Index.md and unreadable files left out.
    static func texts(of files: [URL]) -> [URL: String] {
        let read = files.filter { !isIndex($0) }.compactMap { file in
            (try? String(contentsOf: file, encoding: .utf8)).map { (file, $0) }
        }
        return Dictionary(read, uniquingKeysWith: { first, _ in first })
    }

    static func isIndex(_ file: URL) -> Bool {
        file.lastPathComponent == "Index.md" && file.deletingLastPathComponent().lastPathComponent == "wiki"
    }

    private static func row(_ file: URL, wiki: WikiIndex) -> Row {
        let entry = isIndex(file) ? nil : wiki.entry(for: file)
        return Row(file: file, name: entry?.name ?? file.deletingPathExtension().lastPathComponent,
                   summary: entry?.summary ?? "", updated: entry?.updated ?? "", isIndex: isIndex(file))
    }

    private static func fields(_ row: Row, texts: [URL: String]) -> [String] {
        if row.isIndex { return [row.name, row.file.lastPathComponent] }
        return [row.name, row.file.lastPathComponent, row.summary, row.updated, texts[row.file] ?? ""]
    }

    private static func ordered(_ rows: [Row], by sort: WikiSort) -> [Row] {
        switch sort {
        case .index: rows
        case .nameAscending: rows.sorted { byName($0, $1) == .orderedAscending }
        case .nameDescending: rows.sorted { byName($0, $1) == .orderedDescending }
        case .newest: rows.sorted { byDay($0, $1, newestFirst: true) }
        case .oldest: rows.sorted { byDay($0, $1, newestFirst: false) }
        }
    }

    /// As Finder sorts names (any case, 9 before 10), then by file name.
    private static func byName(_ left: Row, _ right: Row) -> ComparisonResult {
        let names = left.name.localizedStandardCompare(right.name)
        return names != .orderedSame ? names : left.file.lastPathComponent.localizedStandardCompare(right.file.lastPathComponent)
    }

    /// Dated rows first in the asked direction; same day or no date by name.
    private static func byDay(_ left: Row, _ right: Row, newestFirst: Bool) -> Bool {
        switch (day(left.updated), day(right.updated)) {
        case let (l?, r?) where l != r: newestFirst ? l > r : l < r
        case (.some, nil): true
        case (nil, .some): false
        default: byName(left, right) == .orderedAscending
        }
    }

    /// A list item or heading shows without its marker.
    private static func strip(_ line: String) -> String {
        if line.hasPrefix("- ") { return String(line.dropFirst(2)) }
        if line.hasPrefix("#") { return String(line.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces) }
        return line
    }
}
