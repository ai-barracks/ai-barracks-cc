import Foundation

/// `aib items --all --json` (aib 1.17, docs/rfcs/v1.17-items.md in ai-barracks).
/// aib reads the records and joins them; the app only decides what to show.
struct ItemsReport: Decodable, Equatable, Sendable {
    let schema: Int
    let barracks: [BarrackReport]

    /// A barrack that could not be read this time keeps what it had, with the
    /// error: a question must not vanish because of a failed read.
    func keeping(_ last: ItemsReport?) -> ItemsReport {
        guard let last else { return self }
        let old = Dictionary(last.barracks.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        return ItemsReport(schema: schema, barracks: barracks.map { now in
            guard let error = now.error, let before = old[now.path] else { return now }
            return BarrackReport(name: now.name, path: now.path, error: error, items: before.items, sessions: before.sessions, issues: before.issues)
        })
    }
}

struct BarrackReport: Decodable, Equatable, Sendable, Identifiable {
    let name, path: String
    /// Set when this barrack could not be read; the lists are then what was
    /// read before, or empty.
    let error: String?
    let items: [Item]
    let sessions: [SessionReport]
    let issues: [Issue]
    var id: String { path }

    struct Issue: Decodable, Equatable, Sendable { let source, reason: String }

    enum CodingKeys: String, CodingKey { case name, path, error, items, sessions, issues }

    init(name: String, path: String, error: String?, items: [Item] = [], sessions: [SessionReport] = [], issues: [Issue] = []) {
        (self.name, self.path, self.error, self.items, self.sessions, self.issues) = (name, path, error, items, sessions, issues)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        path = try c.decode(String.self, forKey: .path)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        items = try c.decodeIfPresent([Item].self, forKey: .items) ?? []
        sessions = try c.decodeIfPresent([SessionReport].self, forKey: .sessions) ?? []
        issues = try c.decodeIfPresent([Issue].self, forKey: .issues) ?? []
    }
}

/// Who said it. There is no "approved": the app cannot know that.
enum Origin: String, Decodable, Sendable {
    case agent, aibRun = "aib_run", hook, reviewer

    var label: String {
        switch self {
        case .agent: "에이전트 보고"
        case .aibRun: "aib가 실행"
        case .hook: "실시간 상태"
        case .reviewer: "다른 모델이 검토"
        }
    }
}

struct Item: Decodable, Equatable, Sendable, Identifiable {
    enum State: String, Decodable, Sendable { case ask, answered, result, gap, stopped }

    let id, revision: String
    let state: State
    let text: String
    let details: [String]
    let at: String?
    let session, source: String
    let openAsks, openGaps: [String]
    let records: [Record]

    enum CodingKeys: String, CodingKey {
        case id, revision, state, text, details, at, session, source, records
        case openAsks = "open_asks", openGaps = "open_gaps"
    }

    struct Record: Decodable, Equatable, Sendable, Identifiable {
        enum Kind: String, Decodable, Sendable { case ask, answer, result, gap, stop }
        let id: String
        let kind: Kind
        let text: String
        let details: [String]
        let at: String?
        let session, source: String
    }
}

struct SessionReport: Decodable, Equatable, Sendable, Identifiable {
    struct Line: Decodable, Equatable, Sendable { let text: String; let at: String? }
    struct Check: Decodable, Equatable, Sendable { let text: String; let result: String?; let origin: Origin }
    struct Run: Decodable, Equatable, Sendable { let origin: Origin; let at: String?; let command, result: String; let exit: Int?; let seconds: Double }
    struct Cross: Decodable, Equatable, Sendable { let origin: Origin; let by, at, verdict, summary: String; let stale: Bool }
    struct Live: Decodable, Equatable, Sendable { let state: String; let ts: Double?; let running: Bool }

    let id, source, revision: String
    let client, started, ended, status, task, done, changed: String?
    let last: Line?
    let check: Check?
    let run: Run?
    let cross: Cross?
    let live: Live?
}
