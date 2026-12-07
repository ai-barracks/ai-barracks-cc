import Foundation

/// WK-02 (2026-12-07, user: "히스토리탭에 세션 검색기능 넣은것처럼 위키 탭에도
/// 검색기능이 필요해! 그리고 정렬기능도 … 이름/날짜 오름/내림차순"). The Wiki
/// list finds topics by every word and orders them by Index, name or date.
enum WikiSearchTests {
    static func run() -> [TestResult] { [search(), sorting()] }

    private static let root = URL(fileURLWithPath: "/w/wiki")
    private static let index = root.appendingPathComponent("Index.md")

    private static func topic(_ name: String) -> URL { root.appendingPathComponent("topics/\(name)") }

    private static func names(_ files: [URL]) -> [String] { files.map(\.lastPathComponent) }

    /// Every word (any case) in the topic's name, file name, summary, date
    /// or body; Index.md only by its own name (its body lists every topic).
    /// A word the row does not show is pointed at by its body line.
    static func search() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let wiki = WikiIndex(topics: [
            WikiTopicEntry(name: "Beta", file: "topics/b.md", updated: "2026-11-08", summary: "ClickHouse 튜닝"),
            WikiTopicEntry(name: "Alpha", file: "topics/a.md", updated: "2026-10-01", summary: "**굵게** 요약"),
        ], recentChanges: [])
        let files = [index, topic("b.md"), topic("a.md"), topic("c.md")]
        let texts: [URL: String] = [
            index: "| Beta | freehand |",
            topic("a.md"): "# Alpha\n\n- [2026-10-01] 로그인 버그 원인은 세션 만료\n",
            topic("b.md"): "# Beta\n<!-- needle in a comment -->\n본문 needle 한 줄\n## needle 제목\n",
            topic("c.md"): "freehand 하네스",
        ]
        let found = { (query: String) in names(WikiSearch.arrange(files, wiki: wiki, texts: texts, query: query, sort: .index)) }
        let all = names(files)
        let cases: [(String, [String])] = [
            ("", all), ("  ", all), ("alpha", ["a.md"]), ("a.md", ["a.md"]), ("clickhouse", ["b.md"]),
            ("로그인 세션", ["a.md"]), ("로그인 없는말", []), ("2026-11", ["b.md"]), ("freehand", ["c.md"]),
            ("INDEX", ["Index.md"]), ("needle", ["b.md"]), ("없는말", []),
        ]
        for (query, want) in cases where found(query) != want { failures.append("'\(query)' → \(found(query))") }
        let snippet = { (file: URL, query: String) in WikiSearch.snippet(for: file, wiki: wiki, text: texts[file], query: query) }
        let snippets: [(URL, String, String?)] = [
            (topic("b.md"), "needle", "본문 needle 한 줄"), (topic("a.md"), "로그인", "[2026-10-01] 로그인 버그 원인은 세션 만료"),
            (topic("a.md"), "alpha", nil), (topic("b.md"), "clickhouse", nil), (topic("b.md"), "", nil),
            (topic("c.md"), "하네스", "freehand 하네스"),
        ]
        for (file, query, want) in snippets where snippet(file, query) != want {
            failures.append("snippet \(file.lastPathComponent)/'\(query)' → \(snippet(file, query) ?? "nil")")
        }
        let heading = WikiSearch.snippet(for: topic("x.md"), wiki: wiki, text: "intro\n## needle 제목\n", query: "needle")
        if heading != "needle 제목" { failures.append("heading \(heading ?? "nil")") }
        let long = WikiSearch.snippet(for: topic("x.md"), wiki: wiki, text: String(repeating: "가", count: 200) + " needle", query: "needle")
        if let long, !long.hasPrefix("…") || !long.contains("needle") { failures.append("long \(long.prefix(20))") }
        if long == nil { failures.append("long nil") }
        if WikiSearch.topicCount(files) != 3 { failures.append("count \(WikiSearch.topicCount(files))") }
        return .make("WK-02a", "Wiki 검색 = 모든 단어가 이름·파일 이름·요약·날짜·본문에 있는 토픽(대소문자 무시, Index.md는 이름만), 보이지 않는 단어는 본문 줄 표시",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// Index order as the Index lists it; name ascending/descending as
    /// Finder sorts (any case, 9 before 10); newest/oldest by the Index
    /// date, same day by name, no date last. Index.md stays on top.
    static func sorting() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let wiki = WikiIndex(topics: [
            WikiTopicEntry(name: "beta", file: "topics/b.md", updated: "2026-11-08", summary: ""),
            WikiTopicEntry(name: "Alpha", file: "topics/a.md", updated: "2026-10-01 (추가)", summary: ""),
            WikiTopicEntry(name: "Gamma 10", file: "topics/g10.md", updated: "2026-11-08", summary: ""),
            WikiTopicEntry(name: "Gamma 9", file: "topics/g9.md", updated: "-", summary: ""),
        ], recentChanges: [])
        let files = [index, topic("b.md"), topic("a.md"), topic("g10.md"), topic("g9.md"), topic("zeta.md")]
        let sorted = { (sort: WikiSort, query: String) in
            names(WikiSearch.arrange(files, wiki: wiki, texts: [:], query: query, sort: sort))
        }
        let cases: [(WikiSort, String, [String])] = [
            (.index, "", ["Index.md", "b.md", "a.md", "g10.md", "g9.md", "zeta.md"]),
            (.nameAscending, "", ["Index.md", "a.md", "b.md", "g9.md", "g10.md", "zeta.md"]),
            (.nameDescending, "", ["Index.md", "zeta.md", "g10.md", "g9.md", "b.md", "a.md"]),
            (.newest, "", ["Index.md", "b.md", "g10.md", "a.md", "g9.md", "zeta.md"]),
            (.oldest, "", ["Index.md", "a.md", "b.md", "g10.md", "g9.md", "zeta.md"]),
            (.nameDescending, "gamma", ["g10.md", "g9.md"]),
        ]
        for (sort, query, want) in cases where sorted(sort, query) != want {
            failures.append("\(sort.rawValue)/'\(query)' → \(sorted(sort, query))")
        }
        let korean = WikiIndex(topics: [
            WikiTopicEntry(name: "나무", file: "topics/n.md", updated: "", summary: ""),
            WikiTopicEntry(name: "가방", file: "topics/g.md", updated: "", summary: ""),
        ], recentChanges: [])
        let hangul = names(WikiSearch.arrange([topic("n.md"), topic("g.md")], wiki: korean, texts: [:], query: "", sort: .nameAscending))
        if hangul != ["g.md", "n.md"] { failures.append("hangul \(hangul)") }
        let days: [(String, String?)] = [("2026-11-08", "2026-11-08"), ("2026-12-07 (추가)", "2026-12-07"), ("-", nil), ("12/07", nil), ("", nil)]
        for (updated, want) in days where WikiSearch.day(updated) != want { failures.append("day '\(updated)' → \(WikiSearch.day(updated) ?? "nil")") }
        if WikiSort.allCases.map(\.rawValue) != ["index", "nameAscending", "nameDescending", "newest", "oldest"] {
            failures.append("stored names")
        }
        return .make("WK-02b", "Wiki 정렬 = Index 순서·이름 오름/내림차순(대소문자 무시, 숫자는 크기대로)·날짜 최신/오래된순(같은 날은 이름, 날짜 없으면 맨 뒤), Index.md는 맨 위",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }
}
