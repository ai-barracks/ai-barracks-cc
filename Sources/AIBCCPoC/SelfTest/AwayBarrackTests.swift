import Foundation
import PtyProtocol

/// PS-03b: a barrack missing from the list (unmounted disk, damaged registry,
/// "목록에서 제거") lost its place in the saved layout at one launch, and the
/// next launch ended its running agents as orphans. PS-03c: so did a session
/// whose pane could not connect at one launch.
@MainActor
enum AwayBarrackTests {
    static func run() async -> [TestResult] {
        [await test("PS-03b", "목록에서 빠진 배럭: 두 번 다시 켜도 세션 유지·알림, 돌아오면 재부착, 데몬에 없는 세션은 버림", awayTwice),
         await test("PS-03c", "재부착 연결 실패: 다음 실행을 위해 저장에 남김", unreachable)]
    }

    private static func test(_ id: String, _ title: String, _ body: (URL) async -> [String]) async -> TestResult {
        let start = ContinuousClock.now
        // Not $TMPDIR: a socket path has about 100 bytes.
        let directory = URL(fileURLWithPath: "/tmp").appendingPathComponent("aibcc-away-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: directory) }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let failures = await body(directory)
        return .make(id, title, status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    private static func awayTwice(in directory: URL) async -> [String] {
        let here = Barrack(name: "here", path: directory.appendingPathComponent("here").path, description: nil)
        let away = Barrack(name: "away", path: directory.appendingPathComponent("away").path, description: nil)
        for barrack in [here, away] { try? FileManager.default.createDirectory(at: barrack.url, withIntermediateDirectories: true) }
        guard let daemon = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(AppConstants.Daemon.executableName)
        else { return ["no bundle"] }
        let backend = DaemonBackend(socketPath: directory.appendingPathComponent("d.sock").path, executable: daemon)
        let (running, ended) = (UUID(), UUID())
        guard backend.ensureRunning() else { return ["no daemon"] }
        defer { backend.shutdownSessions() }
        guard create(running, in: away, backend), let process = info(running, backend)?.pid else { return ["setup"] }
        SessionStore.save(SavedWorkspace(selectedBarrackID: away.id, grids: [away.id: .init(
            layout: 1, splitX: 0.5, splitY: 0.5, panes: [running, ended].map { .init(session: $0, title: "agent") })]), to: backend.sessionStoreURL)
        var failures: [String] = []
        for launch in 1 ... 2 {
            let model = WorkspaceModel(barracks: [here], daemon: backend)
            // An orphan's KILL is not answered; give it time to land.
            try? await Task.sleep(for: .milliseconds(500))
            if model.keptSessions != .away([away.id: 1]) { failures.append("launch \(launch) kept \(model.keptSessions)") }
            if told(by: model) != 1 { failures.append("launch \(launch) posted \(told(by: model)) notices") }
            if info(running, backend)?.alive != true { failures.append("launch \(launch) ended the session") }
            let saved = SessionStore.load(from: backend.sessionStoreURL)?.grids[away.id]?.panes.map(\.session) ?? []
            if saved != [running] { failures.append("launch \(launch) saved \(saved.count) panes") }
        }
        let back = WorkspaceModel(barracks: [here, away], daemon: backend)
        let pane = back.grids[away.id]?.panes.first
        for _ in 0 ..< 50 where pane?.processID != process { try? await Task.sleep(for: .milliseconds(100)) }
        if pane?.remote?.id != running || pane?.processID != process || back.liveTerminalCount(of: away.id) != 1 {
            failures.append("not reattached: \(back.restoreSummary) pid \(pane?.processID ?? 0) for \(process)")
        }
        if back.keptSessions != .none || told(by: back) != 0 { failures.append("still told of a session that is back") }
        return failures
    }

    /// The daemon lists the session and is gone before the pane connects.
    private static func unreachable(in directory: URL) async -> [String] {
        let here = Barrack(name: "here", path: directory.path, description: nil)
        let backend = DaemonBackend(socketPath: directory.appendingPathComponent("d.sock").path,
                                    executable: URL(fileURLWithPath: "/usr/bin/false"))
        // One LIST for this test, one for the launch.
        let daemon = LegacyDaemon.start(at: backend.socketPath, alive: 1, ["--lists=2"])
        defer { LegacyDaemon.stop(daemon) }
        guard let session = backend.listSessions()?.first?.id else { return ["setup"] }
        SessionStore.save(SavedWorkspace(selectedBarrackID: here.id, grids: [here.id: .init(
            layout: 1, splitX: 0.5, splitY: 0.5, panes: [.init(session: session, title: "agent")])]), to: backend.sessionStoreURL)
        let model = WorkspaceModel(barracks: [here], daemon: backend)
        model.setLayout(.single)
        guard let pane = model.panes.first, pane.remote == nil else { return ["connected: \(model.restoreSummary)"] }
        let saved = SessionStore.load(from: backend.sessionStoreURL)?.grids[here.id]?.panes.map(\.session) ?? []
        return saved == [session] ? [] : ["saved \(saved.count) panes: the next launch ends the session"]
    }

    private static func told(by model: WorkspaceModel) -> Int {
        model.notices.notices.filter { $0.kind == .daemon }.count
    }

    private static func create(_ session: UUID, in barrack: Barrack, _ backend: DaemonBackend) -> Bool {
        let request = DaemonLaunch.request(command: "exec sleep 600", workingDirectory: barrack.path, environment: [:])
        return FrameRequest.send(Frame(.create, session: session, payload: PtyProtocol.json(request)),
                                 to: backend.socketPath, expecting: .created) != nil
    }

    private static func info(_ session: UUID, _ backend: DaemonBackend) -> SessionInfo? {
        backend.listSessions()?.first { $0.id == session }
    }
}
