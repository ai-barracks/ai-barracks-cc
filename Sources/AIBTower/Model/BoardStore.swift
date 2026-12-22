import AIBShared
import AppKit
import Observation

/// Reads aib on a timer and keeps the board. Writes one thing: what the user
/// has looked at (and, when asked to, aib's `items` switch).
@MainActor
@Observable
final class BoardStore {
    enum Phase: Equatable { case loading, ready, problem(AibItems.Failure) }

    private(set) var phase: Phase = .loading
    private(set) var board = Board()
    private(set) var seen = SeenState()
    private(set) var updatedAt: Date?
    private(set) var isRefreshing = false
    /// nil: not known (then nothing is said about it).
    private(set) var itemsOn: Bool?
    /// Shown until the next success: a refresh failed, or a file could not be written.
    private(set) var note: String?
    private(set) var barrackCount = 0

    private let store: SeenStore
    private let run: AibItems.Runner
    private var report: ItemsReport?
    private var canSave = true
    private var switches = 0
    private var loop: Task<Void, Never>?

    init(store: SeenStore = .standard, run: @escaping AibItems.Runner = AibItems.live) {
        self.store = store
        self.run = run
    }

    func start() {
        guard loop == nil else { return }
        if let state = store.load() { seen = state } else { canSave = false; note = "본 기록을 읽지 못해 이번에는 저장하지 않습니다: \(store.url.path)" }
        loop = Task { [weak self] in
            await UserShell.resolve()
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: NSApp.isActive ? TowerInfo.refreshActive : TowerInfo.refreshBackground)
            }
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let asked = switches
        let on = await AibItems.isOn(run)
        if asked == switches { itemsOn = on }   // turned on meanwhile: the older answer does not count
        switch await AibItems.read(run) {
        case let .success(fresh):
            report = fresh.keeping(report)
            barrackCount = fresh.barracks.count
            updatedAt = .now
            phase = .ready
            if canSave { note = nil }
            rebuild()
        case let .failure(failure):
            // The last good board stays; only its age tells.
            if report == nil { phase = .problem(failure) } else { note = "새로 읽지 못했습니다: \(failure.message)" }
        }
    }

    func markLooked(_ changes: [Board.Change]) {
        let next = seen.marking(changes, in: board, now: .now)
        do {
            if canSave { try store.save(next) }
            seen = next
            rebuild()
        } catch { note = "확인한 것을 저장하지 못했습니다: \(error.localizedDescription)" }
    }

    func turnItemsOn() async {
        if await AibItems.turnOn(run) { switches += 1; itemsOn = true } else { note = "표식을 켜지 못했습니다. 터미널에서: aib defaults set items on" }
    }

    private func rebuild() {
        guard let report else { return }
        board = Board.make(report, seen: seen, now: .now)
        NSApp.dockTile.badgeLabel = board.decisions.isEmpty ? nil : "\(board.decisions.count)"
    }
}

extension AibItems.Failure {
    var message: String {
        switch self {
        case .noAib: "aib를 찾지 못했습니다"
        case .tooOld: "aib \(TowerInfo.minimumAib) 이상이 필요합니다"
        case let .failed(text): text
        }
    }
}
