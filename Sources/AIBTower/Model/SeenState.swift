import Foundation

/// What the user has looked at: a revision per item, not a time — a late line
/// in an old session, or a barrack that could not be read, must still show up.
struct SeenState: Codable, Equatable, Sendable {
    var schema = 1
    var checkedAt: Date?
    var revisions: [String: String] = [:]

    func isNew(_ change: Board.Change, now: Date) -> Bool {
        guard checkedAt != nil || !revisions.isEmpty else {
            return change.at.map { now.timeIntervalSince($0) <= TowerInfo.firstLook } ?? false
        }
        return revisions[change.id] != change.revision
    }

    /// The first "확인함" also settles what was not shown as new before it.
    func marking(_ changes: [Board.Change], in board: Board, now: Date) -> SeenState {
        var next = self
        if checkedAt == nil { board.looked.forEach { next.revisions[$0.id] = $0.revision } }
        changes.forEach { next.revisions[$0.id] = $0.revision }
        next.checkedAt = now
        return next
    }
}

struct SeenStore: Sendable {
    let url: URL

    static var standard: SeenStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return SeenStore(url: base.appendingPathComponent(TowerInfo.supportFolder).appendingPathComponent("seen.json"))
    }

    /// nil: there is a file, but it could not be read, or not by this version.
    /// It is then left alone; only a missing file means a new start.
    func load() -> SeenState? {
        let data: Data
        do { data = try Data(contentsOf: url) } catch CocoaError.fileReadNoSuchFile { return SeenState() } catch { return nil }
        guard let state = try? JSONDecoder().decode(SeenState.self, from: data), state.schema == 1 else { return nil }
        return state
    }

    /// Adds to what is on disk: another copy of the app may have written since.
    func save(_ state: SeenState) throws {
        guard let onDisk = load() else { throw CocoaError(.fileReadCorruptFile) }
        var state = state
        state.revisions.merge(onDisk.revisions) { mine, _ in mine }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: url, options: .atomic)
    }
}
