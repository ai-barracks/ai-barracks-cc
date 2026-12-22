import Foundation

/// What the window shows, worked out from aib's report and from what the user
/// has already looked at. Pure: the same input gives the same board.
struct Board: Equatable, Sendable {
    /// Something only the user can settle.
    struct Decision: Equatable, Sendable, Identifiable {
        let id: String
        let barrack: String
        let path: String
        /// nil: the agent is waiting for input, and wrote no question.
        let record: Item.Record?
        /// The item the question belongs to, when it is not the question itself.
        let about: String?
        let session: SessionReport?
        let text: String
        let at: Date?
        /// The session is waiting for input right now.
        let waiting: Bool
    }

    /// Something that is different from the last time the user looked.
    struct Change: Equatable, Sendable, Identifiable {
        enum Kind: Equatable, Sendable { case result, answered, stopped, gap, session }
        let id, revision: String
        let barrack, path: String
        let kind: Kind
        let title: String
        /// What came after it: the newest line of the item, or of the session.
        let latest: String?
        let gaps: [String]
        let item: Item?
        let session: SessionReport?
        let at: Date?
    }

    struct Activity: Equatable, Sendable, Identifiable {
        enum State: Int, Sendable { case waiting, working, quiet }
        let id: String
        let barrack, path: String
        let state: State
        let session: SessionReport
        let since: Date?
    }

    struct Problem: Equatable, Sendable, Identifiable {
        let barrack, text: String
        var id: String { barrack + text }
    }

    var decisions: [Decision] = []
    /// Questions nobody answered for a long time: folded, not dropped.
    var oldDecisions: [Decision] = []
    var changes: [Change] = []
    /// Already looked at, still in the report.
    var looked: [Change] = []
    var activity: [Activity] = []
    var problems: [Problem] = []

    static func key(_ path: String, _ id: String) -> String { path + "#" + id }

    static func make(_ report: ItemsReport, seen: SeenState, now: Date) -> Board {
        var board = Board()
        for barrack in report.barracks {
            if let error = barrack.error { board.problems.append(Problem(barrack: barrack.name, text: "읽지 못했습니다: \(error)")); continue }
            board.problems += barrack.issues.map { Problem(barrack: barrack.name, text: "\($0.source) — \($0.reason)") }
            board.add(barrack, seen: seen, now: now)
        }
        let newest: (Date?, String, Date?, String) -> Bool = { a, ida, b, idb in
            let (x, y) = (a ?? .distantPast, b ?? .distantPast)
            return x == y ? ida < idb : x > y
        }
        // Waiting right now first; then the oldest question first, so that none sinks.
        board.decisions.sort { $0.waiting != $1.waiting ? $0.waiting : newest($1.at, $1.id, $0.at, $0.id) }
        board.oldDecisions.sort { newest($0.at, $0.id, $1.at, $1.id) }
        board.changes.sort { newest($0.at, $0.id, $1.at, $1.id) }
        board.looked.sort { newest($0.at, $0.id, $1.at, $1.id) }
        board.activity.sort { $0.state != $1.state ? $0.state.rawValue < $1.state.rawValue : newest($0.since, $0.id, $1.since, $1.id) }
        return board
    }

    private mutating func add(_ barrack: BarrackReport, seen: SeenState, now: Date) {
        let sessions = Dictionary(barrack.sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let live = Dictionary(barrack.sessions.compactMap { s in Self.state(of: s, now: now).map { (s.id, $0) } }, uniquingKeysWith: { a, _ in a })
        var asked: Set<String> = []
        for item in barrack.items {
            for id in item.openAsks {
                guard let record = item.records.first(where: { $0.id == id }) else { continue }
                asked.insert(record.session)
                let at = When.date(record.at), waiting = live[record.session] == .waiting
                let decision = Decision(id: Self.key(barrack.path, id), barrack: barrack.name, path: barrack.path, record: record,
                                        about: item.id == id ? nil : item.records.first { $0.id == item.id }?.text,
                                        session: sessions[record.session], text: record.text, at: at, waiting: waiting)
                if !waiting, let at, now.timeIntervalSince(at) > TowerInfo.oldQuestion { oldDecisions.append(decision) } else { decisions.append(decision) }
            }
            if item.state != .ask { place(Self.change(item, in: barrack, sessions: sessions), seen: seen, now: now) }
        }
        let marked = Set(barrack.items.flatMap { $0.records.map(\.session) })
        for session in barrack.sessions {
            if let state = live[session.id] {
                activity.append(Activity(id: Self.key(barrack.path, session.id), barrack: barrack.name, path: barrack.path, state: state,
                                         session: session, since: session.live?.ts.map { Date(timeIntervalSince1970: $0) }))
                if state == .waiting, !asked.contains(session.id) {
                    decisions.append(Decision(id: Self.key(barrack.path, session.id), barrack: barrack.name, path: barrack.path, record: nil, about: nil,
                                              session: session, text: session.task ?? session.last?.text ?? session.id,
                                              at: session.live?.ts.map { Date(timeIntervalSince1970: $0) }, waiting: true))
                }
            }
            // A session with marked lines speaks through them; the others by their
            // last line — unless it is already above, waiting for the user.
            if !marked.contains(session.id), live[session.id] != .waiting, let change = Self.change(session, in: barrack) { place(change, seen: seen, now: now) }
        }
    }

    private mutating func place(_ change: Change, seen: SeenState, now: Date) {
        if seen.isNew(change, now: now) { changes.append(change) } else { looked.append(change) }
    }

    private static func change(_ item: Item, in barrack: BarrackReport, sessions: [String: SessionReport]) -> Change {
        let root = item.records.first { $0.id == item.id }
        let latest = item.records.last { $0.kind != .gap && $0.id != item.id }
        let kind: Change.Kind = switch item.state {
        case .answered: .answered
        case .stopped: .stopped
        case .gap: .gap
        case .result, .ask: .result
        }
        return Change(id: key(barrack.path, item.id), revision: item.revision, barrack: barrack.name, path: barrack.path, kind: kind,
                      title: root?.text ?? item.text, latest: latest?.text,
                      gaps: item.records.filter { item.openGaps.contains($0.id) && $0.id != item.id }.map(\.text),
                      item: item, session: sessions[item.records.last?.session ?? item.session], at: When.date(item.at))
    }

    private static func change(_ session: SessionReport, in barrack: BarrackReport) -> Change? {
        guard session.last != nil || session.check != nil else { return nil }   // nothing written yet
        return Change(id: key(barrack.path, session.id), revision: session.revision, barrack: barrack.name, path: barrack.path, kind: .session,
                      title: session.task ?? session.id, latest: session.last?.text, gaps: [], item: nil, session: session,
                      at: When.date(session.last?.at) ?? When.date(session.changed))
    }

    static func state(of session: SessionReport, now: Date) -> Activity.State? {
        guard let live = session.live, live.running else { return nil }
        switch live.state {
        case "blocked": return .waiting
        case "working": return live.ts.map { now.timeIntervalSince1970 - $0 <= TowerInfo.workingFresh } == true ? .working : .quiet
        default: return .quiet
        }
    }
}
