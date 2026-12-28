import Foundation
import PtyProtocol

/// PS-03b: a barrack missing from the list (unmounted disk, damaged registry,
/// "목록에서 제거") lost its place in the saved layout at one launch, and the
/// next launch ended its running agents as orphans.
@MainActor
enum AwayBarrackTests {
    static func run() async -> TestResult {
        let start = ContinuousClock.now
        // Not $TMPDIR: a socket path has about 100 bytes.
        let directory = URL(fileURLWithPath: "/tmp").appendingPathComponent("aibcc-away-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: directory) }
        let failures = await failures(in: directory)
        return .make("PS-03b", "목록에서 빠진 배럭: 두 번 다시 켜도 세션 유지·알림, 돌아오면 재부착, 데몬에 없는 세션은 버림",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    private static func failures(in directory: URL) async -> [String] {
        let here = Barrack(name: "here", path: directory.appendingPathComponent("here").path, description: nil)
        let away = Barrack(name: "away", path: directory.appendingPathComponent("away").path, description: nil)
        for barrack in [here, away] { try? FileManager.default.createDirectory(at: barrack.url, withIntermediateDirectories: true) }
        guard let daemon = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(AppConstants.Daemon.executableName)
        else { return ["no bundle"] }
        let backend = DaemonBackend(socketPath: directory.appendingPathComponent("d.sock").path, executable: daemon)
        let (running, ended) = (UUID(), UUID())
        guard backend.ensureRunning(), create(running, in: away, backend) else { return ["setup"] }
        defer { backend.shutdownSessions() }
        SessionStore.save(SavedWorkspace(selectedBarrackID: away.id, grids: [away.id: .init(
            layout: 1, splitX: 0.5, splitY: 0.5, panes: [running, ended].map { .init(session: $0, title: "agent") })]), to: backend.sessionStoreURL)
        var failures: [String] = []
        for launch in 1 ... 2 {
            let model = WorkspaceModel(barracks: [here], daemon: backend)
            // An orphan's KILL is not answered; give it time to land.
            try? await Task.sleep(for: .milliseconds(500))
            if model.keptSessions != .away([away.id: 1]) { failures.append("launch \(launch) told \(model.keptSessions)") }
            if !isAlive(running, backend) { failures.append("launch \(launch) ended the session") }
            let saved = SessionStore.load(from: backend.sessionStoreURL)?.grids[away.id]?.panes.map(\.session) ?? []
            if saved != [running] { failures.append("launch \(launch) saved \(saved.count) panes") }
        }
        let back = WorkspaceModel(barracks: [here, away], daemon: backend)
        if back.liveTerminalCount(of: away.id) != 1 || back.keptSessions != .none { failures.append("not reattached: \(back.restoreSummary)") }
        return failures
    }

    private static func create(_ session: UUID, in barrack: Barrack, _ backend: DaemonBackend) -> Bool {
        let request = DaemonLaunch.request(command: "exec sleep 600", workingDirectory: barrack.path, environment: [:])
        return FrameRequest.send(Frame(.create, session: session, payload: PtyProtocol.json(request)),
                                 to: backend.socketPath, expecting: .created) != nil
    }

    private static func isAlive(_ session: UUID, _ backend: DaemonBackend) -> Bool {
        backend.listSessions()?.contains { $0.id == session && $0.alive } == true
    }
}
