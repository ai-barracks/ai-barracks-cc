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
        enum Kind: Equatable, Sendable { case result, answered, stopped, gap, session, checkFailed, reviewed }
        let id, revision: String
        let barrack, path: String
        let kind: Kind
        /// Who says so.
        let origin: Origin
        let title: String
        /// The answer to a question, what a newer result follows, or the
        /// session's last line.
        let detail: String?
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
    /// Barracks that could not be read now (what they had before is kept).
    var unread: [Problem] = []
    /// Lines aib could not join or read.
    var problems: [Problem] = []

    static func key(_ path: String, _ id: String) -> String { path + "#" + id }

    static func make(_ report: ItemsReport, seen: SeenState, now: Date) -> Board {
        var board = Board()
        for barrack in report.barracks {
            if let error = barrack.error { board.unread.append(Problem(barrack: barrack.name, text: error)) }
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
            if let change = Self.change(item, in: barrack, sessions: sessions) { place(change, seen: seen, now: now) }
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
            for failure in Self.failures(session, in: barrack) { place(failure, seen: seen, now: now) }
            if !marked.contains(session.id), live[session.id] != .waiting, let change = Self.change(session, in: barrack) { place(change, seen: seen, now: now) }
        }
    }

    private mutating func place(_ change: Change, seen: SeenState, now: Date) {
        if seen.isNew(change, now: now) { changes.append(change) } else { looked.append(change) }
    }

    /// Everything of the item but its questions, which are listed on their own.
    private static func change(_ item: Item, in barrack: BarrackReport, sessions: [String: SessionReport]) -> Change? {
        let told = item.records.filter { $0.kind != .ask }
        guard let last = told.last, let root = item.records.first(where: { $0.id == item.id }) else { return nil }
        let main = told.last { $0.kind != .gap }
        let kind: Change.Kind = switch main?.kind {
        case .answer?: .answered
        case .stop?: .stopped
        case .result?: .result
        default: .gap
        }
        let title: String, detail: String?
        if root.kind == .ask {
            (title, detail) = (root.text, main?.text)
        } else {
            title = main?.text ?? root.text
            detail = main == nil || main?.id == root.id ? nil : "앞서: \(root.text)"
        }
        return Change(id: key(barrack.path, item.id), revision: told.map(\.id).joined(separator: "."), barrack: barrack.name, path: barrack.path,
                      kind: kind, origin: .agent, title: title, detail: detail,
                      gaps: told.filter { item.openGaps.contains($0.id) && $0.text != title }.map(\.text),
                      item: item, session: sessions[last.session], at: When.date(last.at))
    }

    private static func change(_ session: SessionReport, in barrack: BarrackReport) -> Change? {
        guard session.last != nil || session.check != nil else { return nil }   // nothing written yet
        return Change(id: key(barrack.path, session.id), revision: session.revision, barrack: barrack.name, path: barrack.path, kind: .session,
                      origin: session.last == nil ? session.check?.origin ?? .agent : .agent,
                      title: session.task ?? session.id, detail: session.last?.text ?? session.check?.text, gaps: [], item: nil, session: session,
                      at: When.date(session.last?.at) ?? When.date(session.changed))
    }

    /// What aib or another model saw go wrong. An ended session's record does
    /// not change for it, so it would show nowhere else.
    private static func failures(_ session: SessionReport, in barrack: BarrackReport) -> [Change] {
        func row(_ suffix: String, _ revision: String, _ kind: Change.Kind, _ origin: Origin, _ title: String, _ at: String?) -> Change {
            Change(id: key(barrack.path, session.id) + suffix, revision: revision, barrack: barrack.name, path: barrack.path, kind: kind, origin: origin,
                   title: title, detail: session.task.map { "세션: \($0)" }, gaps: [], item: nil, session: session, at: When.date(at))
        }
        var rows: [Change] = []
        if let run = session.run, run.result != "pass" {
            rows.append(row("!run", "\(run.at ?? "")|\(run.result)|\(run.command)", .checkFailed, run.origin,
                            "확인 명령 \(run.result == "timeout" ? "시간 초과" : "실패"): \(run.command)", run.at))
        }
        if let cross = session.cross, cross.verdict == "not_met", !cross.stale {
            rows.append(row("!cross", "\(cross.at)|\(cross.verdict)", .reviewed, cross.origin, "완료 기준 미충족: \(cross.summary)", cross.at))
        }
        return rows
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
