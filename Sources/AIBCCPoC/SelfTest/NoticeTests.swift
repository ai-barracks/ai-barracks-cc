import Foundation
import PtyProtocol
import UserNotifications

/// NC-02: a notification says what the session is on, and a click on it goes
/// there. AT-02: ⌘⇧A takes the first of the 주의 list, and never gets stuck
/// on a session the user already looks at.
@MainActor
enum NoticeTests {
    static func run() async -> [TestResult] {
        [await test("NC-02a", "알림 본문은 작업 이름(60자), 없거나 (pending)이면 세션 ID, 설정으로 끔(기본 켬)", body),
         await test("NC-02b", "알림을 누르면 그 배럭과 세션으로, 끝난 세션·빠진 배럭이면 화면을 옮기지 않음, 편집 중이면 먼저 물음", click),
         await test("NC-02c", "알림으로 앱이 켜져도 복원된 터미널로 감", clickAtLaunch),
         await test("AT-02a", "⌘⇧A는 주의 목록의 첫 세션, 이미 보고 있으면 그다음", nextAttention)]
    }

    static func test(_ id: String, _ title: String, _ body: (URL) async -> [String]) async -> TestResult {
        let start = ContinuousClock.now
        // Not $TMPDIR: a socket path has about 100 bytes.
        let directory = URL(fileURLWithPath: "/tmp").appendingPathComponent("aibcc-notice-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: directory) }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let failures = await body(directory)
        return .make(id, title, status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    // MARK: - Fixtures

    static func barrack(_ name: String, in directory: URL) -> Barrack {
        let folder = directory.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent("sessions/.live"), withIntermediateDirectories: true)
        return Barrack(name: name, path: folder.path, description: nil)
    }

    /// aib's live file for a session.
    static func live(_ id: String, _ state: String, age: Int = 5, pid: Int32 = ProcessInfo.processInfo.processIdentifier, source: String = "", in barrack: Barrack) {
        let body: [String: Any] = ["session_id": id, "state": state, "ts": Int(Date().timeIntervalSince1970) - age, "pid": Int(pid), "run_id": "r-\(id)", "source": source]
        let file = barrack.url.appendingPathComponent("sessions/.live/\(id).status")
        try? JSONSerialization.data(withJSONObject: body).write(to: file)
    }

    static func record(_ id: String, task: String, in barrack: Barrack) {
        try? Data("# Session: \(id)\n\n- **Client**: Claude Code\n- **Status**: active\n- **Task**: \(task)\n".utf8)
            .write(to: barrack.url.appendingPathComponent("sessions/\(id).md"))
    }

    /// The number of a process that is gone.
    static func endedProcess() -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try? process.run()
        process.waitUntilExit()
        return process.processIdentifier
    }

    // MARK: - NC-02a

    private static func body(_ directory: URL) async -> [String] {
        let here = barrack("here", in: directory)
        let long = String(repeating: "가나다라마 ", count: 20)
        for (id, task) in [("s-named", "결제 화면 고치기"), ("s-long", long), ("s-pending", "(pending)"), ("s-empty", "")] { record(id, task: task, in: here) }
        let shown = { (id: String, on: Bool) in AttentionNotice.body(sessionID: id, barrackPath: here.path, showsTask: on) }
        var failures: [String] = []
        for (id, expected) in [("s-named", "결제 화면 고치기"), ("s-pending", "s-pending"), ("s-empty", "s-empty"), ("s-absent", "s-absent"), ("../s-named", "../s-named")]
        where shown(id, true) != expected { failures.append("\(id) → \(shown(id, true))") }
        let cut = shown("s-long", true)
        if !cut.hasPrefix("가나다라마 가나다라마") || !cut.hasSuffix("…") || cut.count > 61 { failures.append("long: \(cut.count) characters") }
        if shown("s-named", false) != "s-named" { failures.append("name shown with the setting off") }
        let suite = "aibcc-notice-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return failures + ["no scratch defaults"] }
        defer { defaults.removePersistentDomain(forName: suite) }
        if !AppSettings.showsTaskInNotices(defaults) { failures.append("off by default") }
        defaults.set(false, forKey: AppSettings.noticeTaskKey)
        if AppSettings.showsTaskInNotices(defaults) { failures.append("the setting is not read") }
        live("s-named", "blocked", in: here)
        defaults.removeObject(forKey: AppSettings.noticeTaskKey)
        let model = WorkspaceModel(barracks: [here], daemon: nil)
        model.notices.defaults = defaults
        model.announce(model.liveness.sessions(of: here.id).map { NewAttention(barrackID: here.id, session: $0) })
        guard let notice = model.notices.notices.last else { return failures + ["no notice"] }
        if notice.body != "결제 화면 고치기" || notice.title != "here: 입력 대기" { failures.append("notice \(notice.title) / \(notice.body)") }
        let wanted = NoticeTarget(barrackID: here.id, sessionID: "s-named", wasRunning: true)
        if notice.target != wanted || NoticeTarget(userInfo: wanted.userInfo) != wanted { failures.append("target \(String(describing: notice.target))") }
        if NoticeTarget(userInfo: [:]) != nil { failures.append("a notification without a session has a target") }
        return failures
    }

    // MARK: - NC-02b

    private static func click(_ directory: URL) async -> [String] {
        let (here, there) = (barrack("here", in: directory), barrack("there", in: directory))
        let gone = endedProcess()
        live("s-waiting", "blocked", in: there)
        live("s-closed", "done", pid: gone, in: there)
        live("s-crashed", "blocked", pid: gone, in: there)
        // One Claude window: /clear went on to another session.
        live("s-before", "done", age: 60, source: "claude_hook", in: there)
        live("s-after", "blocked", age: 10, source: "claude_hook", in: there)
        let model = WorkspaceModel(barracks: [here, there], daemon: nil)
        var failures: [String] = []
        /// Where the click led, from the first barrack's Files.
        func follow(_ barrack: String, _ id: String, wasRunning: Bool = true) async -> String {
            (model.selectedBarrackID, model.destination, model.pendingSessionID) = (here.id, .files, nil)
            await model.follow(NoticeTarget(barrackID: barrack, sessionID: id, wasRunning: wasRunning))
            return model.selectedBarrackID == here.id && model.destination == .files ? "stayed" : "\(model.selectedBarrack?.name ?? "") \(model.destination) \(model.pendingSessionID ?? "")"
        }
        let cases: [(String, String, String, Bool, String)] = [
            ("waiting", there.id, "s-waiting", true, "there history s-waiting"),
            ("ended since", there.id, "s-closed", true, "stayed"), ("terminal closed since", there.id, "s-crashed", true, "stayed"),
            ("told as crashed", there.id, "s-crashed", false, "there history s-crashed"),
            ("window went on to another session", there.id, "s-before", true, "there history s-after"),
            ("no such session", there.id, "s-none", true, "stayed"), ("barrack off the list", "/nowhere", "s-waiting", true, "stayed"),
        ]
        for (what, barrack, id, wasRunning, expected) in cases {
            let led = await follow(barrack, id, wasRunning: wasRunning)
            if led != expected { failures.append("\(what): \(led)") }
        }
        // A session that ended after the last look at the live files.
        try? FileManager.default.removeItem(at: there.url.appendingPathComponent("sessions/.live/s-waiting.status"))
        let late = await follow(there.id, "s-waiting")
        if late != "stayed" { failures.append("just ended: \(late)") }
        live("s-waiting", "blocked", in: there)
        model.editInProgress = true
        let asked = await follow(there.id, "s-waiting")
        if asked != "stayed" || !model.isConfirmingNavigation { failures.append("left an open edit: \(asked)") }
        return failures
    }

    // MARK: - NC-02c

    /// The click that started the app arrives when the layout is back but its
    /// terminals do not know their processes yet.
    private static func clickAtLaunch(_ directory: URL) async -> [String] {
        guard let launch = Launch(in: directory) else { return ["setup"] }
        defer { launch.backend.shutdownSessions() }
        let model = launch.model
        await model.follow(launch.target)
        if model.selectedBarrackID == launch.there.id, model.destination == .sessions, model.panes.first?.remote?.id == launch.agent { return [] }
        return ["led to \(model.selectedBarrack?.name ?? "") \(model.destination) \(model.pendingSessionID ?? "")"]
    }

    /// An app that has just put its layout back, from a daemon of its own: the
    /// first barrack on screen, two terminals in the second, an agent in one.
    struct Launch {
        let here: Barrack
        let there: Barrack
        let model: WorkspaceModel
        let backend: DaemonBackend
        let agent: UUID
        var target: NoticeTarget { NoticeTarget(barrackID: there.id, sessionID: "s-agent", wasRunning: true) }

        @MainActor
        init?(in directory: URL) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            (here, there) = (barrack("here", in: directory), barrack("there", in: directory))
            guard let folder = Bundle.main.executableURL?.deletingLastPathComponent() else { return nil }
            backend = DaemonBackend(socketPath: directory.appendingPathComponent("d.sock").path,
                                    executable: folder.appendingPathComponent(AppConstants.Daemon.executableName))
            guard backend.ensureRunning() else { return nil }
            let sessions = [UUID(), UUID()]
            agent = sessions[1]
            for session in sessions {
                let request = DaemonLaunch.request(command: "exec sleep 600", workingDirectory: there.path, environment: [:])
                guard FrameRequest.send(Frame(.create, session: session, payload: PtyProtocol.json(request)), to: backend.socketPath, expecting: .created) != nil
                else { return nil }
            }
            guard let process = backend.listSessions()?.first(where: { $0.id == sessions[1] })?.pid else { return nil }
            live("s-agent", "done", pid: process, in: there)
            SessionStore.save(SavedWorkspace(selectedBarrackID: here.id, grids: [there.id: .init(
                layout: 1, splitX: 0.5, splitY: 0.5, panes: sessions.map { .init(session: $0, title: "agent") })]), to: backend.sessionStoreURL)
            model = WorkspaceModel(barracks: [here, there], daemon: backend)
            guard model.selectedBarrackID == here.id else { return nil }
        }
    }

    // MARK: - AT-02a

    private static func nextAttention(_ directory: URL) async -> [String] {
        let (first, second) = (barrack("first", in: directory), barrack("second", in: directory))
        var failures: [String] = []
        live("s-done", "done", age: 300, in: first)
        live("s-crashed", "blocked", age: 200, pid: endedProcess(), in: second)
        let model = WorkspaceModel(barracks: [first, second], daemon: nil)
        let top = model.attentionItems.first?.session.id
        if top != "s-crashed" || model.goToNextAttention()?.id != top { failures.append("not the first of the list") }
        // A crash is never marked as seen: again goes on to the finished one.
        if model.goToNextAttention()?.id != "s-done" { failures.append("stuck on the crashed session") }
        if model.goToNextAttention()?.id != "s-crashed" { failures.append("did not come back to what is left") }
        live("s-old", "blocked", age: 500, in: first)
        live("s-new", "blocked", age: 20, in: second)
        model.liveness.refresh()
        model.destination = .files
        let order = (0 ..< 4).map { _ in model.goToNextAttention()?.id ?? "none" }
        if order != ["s-new", "s-old", "s-crashed", "s-new"] { failures.append("order \(order)") }
        // Only one left: it stays there.
        for id in ["s-old", "s-crashed"] {
            for barrack in [first, second] { try? FileManager.default.removeItem(at: barrack.url.appendingPathComponent("sessions/.live/\(id).status")) }
        }
        model.liveness.refresh()
        let last = (0 ..< 2).map { _ in model.goToNextAttention()?.id ?? "none" }
        if last != ["s-new", "s-new"] { failures.append("one left: \(last)") }
        return failures
    }
}
