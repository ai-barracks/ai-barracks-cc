import Foundation

/// Which daemon sessions each barrack's grid shows, so a relaunched app
/// reattaches to the same shells in the same layout (daemon backend only).
struct SavedWorkspace: Codable, Sendable {
    struct Pane: Codable, Sendable {
        let session: UUID
        let title: String
        /// How it was started (absent in records written before them).
        var command: String?
        var directory: String?
        var agent: String?
        /// Seconds since 1970 it was first started (absent in older records).
        var created: Double?
    }

    struct Grid: Codable, Sendable {
        /// How many slots show; what builds before layout names read.
        let layout: Int
        /// `PaneLayout` by name (absent in older records).
        var layoutName: String?
        let splitX: Double
        let splitY: Double
        let panes: [Pane]
    }

    let selectedBarrackID: String?
    let grids: [String: Grid]
}

extension SavedWorkspace {
    /// The panes of `sessions`: those the daemon holds and this launch does not
    /// show, because the barrack is missing from the list (an unmounted disk, a
    /// damaged registry, "목록에서 제거") or the pane could not connect. Nil when
    /// there are none. A grid made with no barrack ("") is left out: nothing
    /// would bring it back.
    func only(_ sessions: Set<UUID>) -> SavedWorkspace? {
        let kept = grids.filter { !$0.key.isEmpty }.compactMapValues { grid -> Grid? in
            let panes = grid.panes.filter { sessions.contains($0.session) }
            guard !panes.isEmpty else { return nil }
            return Grid(layout: grid.layout, layoutName: grid.layoutName, splitX: grid.splitX, splitY: grid.splitY, panes: panes)
        }
        return kept.isEmpty ? nil : SavedWorkspace(selectedBarrackID: nil, grids: kept)
    }

    /// `current` plus every pane of `kept` it does not already name (a grid
    /// gets them after its own panes; a barrack it lacks gets kept's grid).
    static func keeping(_ kept: SavedWorkspace, in current: SavedWorkspace) -> SavedWorkspace {
        var grids = current.grids
        for (barrack, old) in kept.grids {
            guard let now = grids[barrack] else {
                grids[barrack] = old
                continue
            }
            let named = Set(now.panes.map(\.session))
            grids[barrack] = Grid(layout: now.layout, layoutName: now.layoutName, splitX: now.splitX, splitY: now.splitY,
                                  panes: now.panes + old.panes.filter { !named.contains($0.session) })
        }
        return SavedWorkspace(selectedBarrackID: current.selectedBarrackID, grids: grids)
    }
}

enum SessionStore {
    static func load(from url: URL) -> SavedWorkspace? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SavedWorkspace.self, from: data)
    }

    /// Atomic replace, owner-only: the file names live shell sessions.
    @discardableResult
    static func save(_ workspace: SavedWorkspace, to url: URL) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(workspace) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }
}
