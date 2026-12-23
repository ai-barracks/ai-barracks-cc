import Foundation
import Observation

/// Liveness of every barrack, refreshed on a short interval. Read-only:
/// acknowledging a `done` belongs to M3.
@MainActor
@Observable
final class LivenessStore {
    private(set) var sessions: [Barrack.ID: [LiveSession]] = [:]
    /// Sessions whose Claude process went on to another one: old → new.
    private(set) var moved: [Barrack.ID: [String: String]] = [:]
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var barracks: [Barrack]
    @ObservationIgnored private var hasLooked = false
    /// Sessions that started needing the user since the last refresh.
    @ObservationIgnored var onNewAttention: (([LiveSession]) -> Void)?

    init(barracks: [Barrack]) {
        self.barracks = barracks
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: AppConstants.Liveness.refreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        var snapshot: [Barrack.ID: [LiveSession]] = [:], left: [Barrack.ID: [String: String]] = [:]
        for barrack in barracks {
            let all = LivenessReader.read(barrackPath: barrack.path)
            snapshot[barrack.id] = all.filter { $0.movedTo == nil }
            left[barrack.id] = Dictionary(all.compactMap { s in s.movedTo.map { (s.id, $0) } }, uniquingKeysWith: { a, _ in a })
        }
        if left != moved { moved = left }
        let fresh = HealthRules.newlyNeedingAttention(previous: hasLooked ? sessions : nil, current: snapshot)
        hasLooked = true
        if snapshot != sessions { sessions = snapshot }
        if !fresh.isEmpty { onNewAttention?(fresh) }
    }

    func update(barracks newBarracks: [Barrack]) {
        barracks = newBarracks
        refresh()
    }

    func barrackID(of session: LiveSession) -> Barrack.ID? {
        sessions.first { $0.value.contains { $0.id == session.id } }?.key
    }

    func sessions(of barrack: Barrack.ID) -> [LiveSession] { sessions[barrack] ?? [] }

    /// The state a barrack row shows: current attention first, then running.
    func headline(of barrack: Barrack.ID) -> Liveness {
        let all = sessions(of: barrack)
        let urgent = all.filter(\.needsAttention).map(\.state)
        for candidate: Liveness in [.blocked, .crashed, .done] where urgent.contains(candidate) { return candidate }
        let states = all.map(\.state)
        for candidate: Liveness in [.working, .workingStale] where states.contains(candidate) { return candidate }
        return .idle
    }

    var attentionCount: Int { sessions.values.flatMap { $0 }.filter(\.needsAttention).count }
    var runningCount: Int { sessions.values.flatMap { $0 }.filter { $0.state.isRunning }.count }
    /// Mid-reply and reporting: what "작업 중" counts. A session that said
    /// "working" and then went quiet for minutes (or a day) is not counted
    /// (2026-11-23: a day-old silent session showed as 작업 중 1).
    var workingCount: Int { sessions.values.flatMap { $0 }.filter { $0.state == .working }.count }
}
