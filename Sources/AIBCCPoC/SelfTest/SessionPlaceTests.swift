import Foundation

/// CommandCenter 2.13: where a live session is open, sessions a Claude
/// process has left, and links from WatchTower. The process table and tmux are
/// made up here; no process is started or signalled.
@MainActor
enum SessionPlaceTests {
    static func run() async -> [TestResult] { [await places(), await codex(), tmuxCommands(), moved(), links()] }

    /// pid → (parent, executable, arguments, folder)
    typealias Row = (parent: pid_t, path: String, arguments: [String], cwd: String)

    static func finder(_ rows: [pid_t: Row], tmux: @escaping SessionPlaceFinder.Tmux = { _ in ("", 1) }, files: Set<String> = []) -> SessionPlaceFinder {
        let table = ProcessTable(parent: { rows[$0]?.parent }, path: { rows[$0]?.path }, arguments: { rows[$0]?.arguments ?? [] },
                                 environment: { $0 == 600 ? ["TMUX_TMPDIR": "/t"] : [:] }, started: { "\(start) \($0)".suffix(24).description },
                                 cwd: { rows[$0]?.cwd }, all: { rows.keys.sorted() })
        return SessionPlaceFinder(table: table, tmux: tmux, isMissing: { !files.contains($0) })
    }

    /// "… 09:12:52 2026": the pid makes each one's own.
    nonisolated static let start = "Wed Dec 23 09:12:52"
    nonisolated static func started(_ pid: pid_t) -> String { "\(start) \(pid)".suffix(24).description }

    nonisolated static let base: [pid_t: Row] = [
        // Claude in a named tmux server
        100: (1, "/opt/homebrew/Cellar/tmux/3.5/bin/tmux", ["tmux", "-L", "remote", "new-session", "-d", "-s", "x", "-L"], "/"),
        101: (100, "/bin/zsh", ["-zsh"], "/b"), 102: (101, "/Users/u/.local/share/claude/versions/2.1", ["claude"], "/b"),
        // …in the Claude app, whose helper is an app too
        200: (1, "/Applications/Claude.app/Contents/MacOS/Claude", ["Claude"], "/"),
        201: (200, "/Users/u/Library/Application Support/Claude/code/a/claude.app/Contents/MacOS/claude", ["claude"], "/b"),
        // …in Terminal
        300: (1, "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", ["Terminal"], "/"),
        301: (300, "/usr/bin/login", ["login"], "/"), 302: (301, "/bin/zsh", ["-zsh"], "/b"), 303: (302, "/Users/u/.local/bin/claude", ["claude"], "/b"),
        // …started by something unknown
        400: (1, "/usr/sbin/sshd", ["sshd"], "/"), 401: (400, "/Users/u/.local/bin/claude", ["claude"], "/b"),
        // Codex: the shared server, and two windows on two barracks
        500: (1, "/Users/u/.codex/d/bin/codex", ["codex", "app-server", "--listen", "unix://"], "/"),
        510: (100, "/opt/homebrew/Caskroom/codex/0.179/codex-aarch64-apple-darwin", ["codex", "--remote", "unix://", "-C", "/b"], "/"),
        511: (510, "/opt/homebrew/Caskroom/codex/0.179/codex-aarch64-apple-darwin", ["codex", "--remote", "unix://", "-C", "/b"], "/"),
        520: (302, "/opt/homebrew/bin/codex", ["codex"], "/two"), 521: (302, "/opt/homebrew/bin/codex", ["codex"], "/two"),
        530: (302, "/opt/homebrew/bin/codex", ["codex", "exec", "-C", "/b", "x"], "/b"),
        // …two windows on one barrack, one of them by a relative folder
        540: (302, "/opt/homebrew/bin/codex", ["codex", "-C", "."], "/three"), 541: (302, "/opt/homebrew/bin/codex", ["codex", "--cd=/three/"], "/"),
        // A Codex server someone started by hand in tmux, and ChatGPT's own
        550: (100, "/opt/homebrew/bin/codex", ["codex", "app-server"], "/"),
        560: (1, "/Applications/ChatGPT.app/Contents/Resources/x/CodexCLI.app/Contents/MacOS/codex", ["codex", "app-server"], "/"),
        // tmux with its own socket folder, and one whose argv cannot be read
        600: (1, "/opt/homebrew/bin/tmux", ["tmux", "-2Lwork", "new"], "/"), 601: (600, "/x/claude", ["claude"], "/b"),
        700: (1, "/opt/homebrew/bin/tmux", [], "/"), 701: (700, "/x/claude", ["claude"], "/b"),
    ]
    nonisolated static let panes = "101|$3|@5|0|%7|0|1|claude|general\n510|$4|@6|2|%8|1|0|codex-general\nbad line\n"

    /// WH-01a: the parents say where it is; tmux names the exact pane.
    static func places() async -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let asked = SeenCommands()
        let found = finder(base, tmux: { arguments in await asked.add(arguments.joined(separator: " ")); return (panes, 0) })
        func expect(_ pid: pid_t, _ want: SessionPlace, _ what: String) async {
            let got = await found.find(pid: pid, barrackPath: "/b")
            if got != want { failures.append("\(what): \(got)") }
        }
        func server(_ pid: pid_t, _ pane: pid_t, _ socket: [String], missing: Bool = false) -> TmuxPlace {
            TmuxPlace(socket: socket, server: pid, serverStart: started(pid), panePID: pane, pane: nil, isSocketMissing: missing)
        }
        await expect(102, .tmux(TmuxPlace(socket: ["-L", "remote"], server: 100, serverStart: started(100), panePID: 101, pane: .init(sessionID: "$3", sessionName: "claude|general", windowID: "@5", windowIndex: "0",
                                                                                             paneID: "%7", attached: 0, isCurrentWindow: true))), "tmux")
        if await asked.all != ["-L remote list-panes -a -F \(SessionPlaceFinder.format)"] { failures.append("asked \(await asked.all)") }
        await expect(201, .app(name: "Claude", path: "/Applications/Claude.app"), "Claude app, not its helper")
        await expect(303, .app(name: "Terminal", path: "/System/Applications/Utilities/Terminal.app"), "Terminal")
        await expect(401, .unknown, "unknown")
        await expect(999, .ended, "gone")
        if await found.find(pid: 550, barrackPath: "/none") != .codexServer { failures.append("a Codex server in a tmux is not its windows' place") }
        await expect(560, .app(name: "ChatGPT", path: "/Applications/ChatGPT.app"), "ChatGPT's server")
        if await found.find(pid: 303, started: "Tue Dec 22 01:00:00 2026", barrackPath: "/b") != .ended { failures.append("another process with the same pid") }
        if await found.find(pid: 303, started: "화 12 22 01:00:00 2026", barrackPath: "/b") == .ended { failures.append("an unreadable start time was held against it") }
        // Not known which server: no tmux is asked (not even the default one).
        let quiet = SeenCommands()
        let unread = await finder(base, tmux: { arguments in await quiet.add(arguments.joined(separator: " ")); return ("", 1) }).find(pid: 701, barrackPath: "/b")
        let asks = await quiet.all
        if unread != .tmux(server(700, 701, [])) || !asks.isEmpty { failures.append("argv not read: \(unread) asked \(asks)") }
        if await finder(base).find(pid: 601, barrackPath: "/b") != .tmux(server(600, 601, ["-S", "/t/tmux-\(getuid())/work"], missing: true)) { failures.append("its own socket folder") }
        // The server does not answer: say so, and whether its socket is there.
        let file = "/private/tmp/tmux-\(getuid())/remote"
        let silent = await finder(base, files: [file]).find(pid: 102, barrackPath: "/b")
        let missing = await finder(base).find(pid: 102, barrackPath: "/b")
        if silent != .tmux(server(100, 101, ["-L", "remote"])) { failures.append("silent: \(silent)") }
        if missing != .tmux(server(100, 101, ["-L", "remote"], missing: true)) { failures.append("missing socket: \(missing)") }
        let sockets: [([String], [String]?)] = [([], nil), (["tmux", "-L"], nil), (["tmux", "-2Lwork", "new"], ["-L", "work"]), (["tmux", "-uS/s"], ["-S", "/s"]), (["tmux"], ["-L", "default"]), (["tmux", "new", "-L", "no"], ["-L", "default"]), (["tmux", "-Lx", "new"], ["-L", "x"]),
                                               (["tmux", "-2", "-f", "/c", "-S", "/s/k", "new"], ["-S", "/s/k"]), (["/opt/tmux", "-L", "a b"], ["-L", "a b"])]
        for (words, want) in sockets where SessionPlaceFinder.socket(words) != want { failures.append("socket \(words): \(SessionPlaceFinder.socket(words) ?? [])") }
        return result("WH-01a", "열린 곳: 부모 프로세스로 tmux 창·앱을 찾고, 답 없는 tmux와 지워진 연결 파일을 구분, 모르면 모른다고 함", failures, start)
    }

    /// WH-01b: Codex's server pid says nothing; one window is a guess, two are not.
    static func codex() async -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let found = finder(base, tmux: { _ in (panes, 0) })
        if case let .guess(.tmux(place), window) = await found.find(pid: 500, barrackPath: "/b") {
            if window != 510 || place.pane?.paneID != "%8" { failures.append("one window: \(window) \(place)") }
        } else { failures.append("one window not found") }
        if await found.find(pid: 500, barrackPath: "/two") != .codexServer { failures.append("two windows: picked one") }
        if await found.find(pid: 500, barrackPath: "/three") != .codexServer { failures.append("two windows, one by a relative folder: picked one") }
        if await found.find(pid: 500, barrackPath: "/none") != .codexServer { failures.append("no window: found one") }
        if found.codexWindows(barrackPath: "/b") != [510] { failures.append("windows \(found.codexWindows(barrackPath: "/b"))") }
        return result("WH-01b", "Codex 공용 서버: 그 배럭의 창이 하나면 '추정', 둘 이상이면 고르지 않음, exec는 창이 아님", failures, start)
    }

    /// WH-01c: the commands a click runs.
    static func tmuxCommands() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        func place(attached: Int, pane: Bool = true, missing: Bool = false, current: Bool = false) -> TmuxPlace {
            TmuxPlace(socket: ["-L", "it's"], server: 77, serverStart: "Wed Dec 23 09:12:52 2026", panePID: 78,
                      pane: pane ? .init(sessionID: "$3", sessionName: "s", windowID: "@5", windowIndex: "1", paneID: "%7", attached: attached, isCurrentWindow: current) : nil, isSocketMissing: missing)
        }
        if place(attached: 0).attachCommand != #"'tmux' '-L' 'it'\''s' 'attach-session' '-t' '$3:@5.%7'"# { failures.append("attach: \(place(attached: 0).attachCommand ?? "nil")") }
        // Someone is looking: their size stays; at another window, nothing is offered.
        if place(attached: 1, current: true).attachCommand != #"'tmux' '-L' 'it'\''s' 'attach-session' '-f' 'ignore-size' '-t' '$3'"# { failures.append("shared: \(place(attached: 1, current: true).attachCommand ?? "nil")") }
        if place(attached: 1).attachCommand != nil { failures.append("would turn someone's window") }
        if place(attached: 1, current: true).exactCommand != place(attached: 0).attachCommand { failures.append("the terminal opened before is not known again") }
        let unknownServer = TmuxPlace(socket: [], server: 77, serverStart: "Wed Dec 23 09:12:52 2026", panePID: 78, pane: nil, isSocketMissing: true)
        if unknownServer.canRevive || !place(attached: 0, pane: false, missing: true).canRevive { failures.append("canRevive") }
        if place(attached: 0, pane: false).attachCommand != nil { failures.append("attach without a pane") }
        let revive = place(attached: 0, pane: false, missing: true).reviveCommand
        guard let ask = revive.range(of: "&& read &&"), let check = revive.range(of: "ps -o lstart= -p 77 | xargs)\" = 'Wed Dec 23 09:12:52 2026'"), let signal = revive.range(of: "kill -USR1 77") else {
            return result("WH-01c", "tmux 명령", failures + ["revive: \(revive)"], start)
        }
        if !(ask.upperBound < check.lowerBound && check.upperBound < signal.lowerBound) { failures.append("signals before asking or checking") }
        if !revive.contains("$1 == 78 { print $2 }") { failures.append("opens some pane, not the one asked for") }
        if revive.contains("kill-se") || revive.contains("-9") { failures.append("revive ends something") }
        // Nothing to open: nothing happens.
        let model = WorkspaceModel(barracks: [], daemon: nil)
        for place in [SessionPlace.codexServer, .unknown, .ended, .guess(.unknown, window: 1), .tmux(place(attached: 0, pane: false))] where model.open(place) { failures.append("opened \(place)") }
        return result("WH-01c", "tmux에 붙기: 정확한 창으로, 다른 사람이 보는 중이면 그쪽 크기·창을 바꾸지 않음 · 되살리기는 Enter와 pid 재확인 뒤", failures, start)
    }

    /// WH-01d: one Claude process is one session; Codex's server is not.
    static func moved() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sp01d-\(UUID().uuidString)")
        let live = root.appendingPathComponent("sessions/.live")
        defer { try? FileManager.default.removeItem(at: root) }
        let pid = getpid(), now = Int(Date().timeIntervalSince1970)
        let mine = ProcessTree.started(pid) ?? ""
        func write(_ id: String, _ source: String, _ age: Int, state: String = "working", lstart: String? = nil, pid: Int32) {
            let lstart = lstart ?? mine
            let json: [String: Any] = ["session_id": id, "state": state, "event": "PostToolUse", "source": source, "ts": now - age, "pid": Int(pid), "run_id": id, "lstart": lstart]
            try? JSONSerialization.data(withJSONObject: json).write(to: live.appendingPathComponent(id + ".status"))
        }
        try? FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
        write("claude-old", "claude_hook", 5000, state: "blocked", pid: pid); write("claude-mid", "claude_hook", 900, state: "done", pid: pid); write("claude-new", "claude_hook", 10, pid: pid)
        write("claude-reused", "claude_hook", 20, lstart: "Tue Dec 1 00:00:00 2026", pid: pid)   // the same number, another process
        if mine.range(of: #"^\w{3} \w{3} \d{1,2} \d\d:\d\d:\d\d \d{4}$"#, options: .regularExpression) == nil { failures.append("own start time: \(mine)") }
        write("codex-1", "codex_hook", 30, pid: pid); write("codex-2", "codex_hook", 40, pid: pid)
        let read = LivenessReader.read(barrackPath: root.path)
        let left = Dictionary(uniqueKeysWithValues: read.map { ($0.id, $0.movedTo) })
        if left != ["claude-old": "claude-new", "claude-mid": "claude-new", "claude-new": nil, "claude-reused": nil, "codex-1": nil, "codex-2": nil] { failures.append("moved \(left)") }
        let barrack = Barrack(name: "sp", path: root.path, description: nil)
        let store = LivenessStore(barracks: [barrack])
        if read.first(where: { $0.id == "claude-reused" })?.pidState != .dead { failures.append("a reused pid counts as running") }
        if Set(store.sessions(of: barrack.id).map(\.id)) != ["claude-new", "claude-reused", "codex-1", "codex-2"] { failures.append("listed \(store.sessions(of: barrack.id).map(\.id))") }
        if store.moved[barrack.id] != ["claude-old": "claude-new", "claude-mid": "claude-new"] { failures.append("kept \(store.moved)") }
        if store.attentionCount != 0 { failures.append("a session the process left still asks for the user") }
        return result("WH-01d", "한 Claude 창의 옛 세션은 살아 있는 것으로 세지 않고 새 세션으로 안내, Codex 공용 서버의 세션은 각각", failures, start)
    }

    /// WH-01e: a link moves the view to one session of a registered barrack, or says why not.
    static func links() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sp01e 한글 & \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = root.appendingPathComponent("sessions")
        try? FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        try? "# Session: claude-1\n- **Status**: active\n- **Task**: t\n".write(to: sessions.appendingPathComponent("claude-1.md"), atomically: true, encoding: .utf8)
        try? FileManager.default.createSymbolicLink(at: sessions.appendingPathComponent("claude-2.md"), withDestinationURL: sessions.appendingPathComponent("claude-1.md"))
        let barrack = Barrack(name: "sp", path: root.path, description: nil)
        func url(_ path: String, _ id: String, extra: [URLQueryItem] = [], host: String = "session") -> URL {
            var parts = URLComponents()
            (parts.scheme, parts.host) = (SessionLink.scheme, host)
            parts.queryItems = [URLQueryItem(name: "barrack", value: path), URLQueryItem(name: "id", value: id)] + extra
            return parts.url!
        }
        let good = url(root.path, "claude-1")
        if SessionLink.parse(good, barracks: [barrack]) != .success(.init(barrack: barrack, sessionID: "claude-1")) { failures.append("good link") }
        let bad: [(URL, SessionLink.Problem)] = [
            (url("/etc", "claude-1"), .unknownBarrack), (url(root.path, "claude-9"), .noSession), (url(root.path, "claude-2"), .noSession), (url(root.path, "../x"), .malformed),
            (url(root.path, "claude-1", extra: [URLQueryItem(name: "id", value: "claude-1")]), .malformed), (url(root.path, "claude-1", extra: [URLQueryItem(name: "run", value: "x")]), .malformed),
            (url(root.path, "claude-1", host: "open"), .malformed), (URL(string: "https://session?barrack=/b&id=claude-1")!, .malformed), (URL(string: "aibcc://session/x?barrack=/b&id=claude-1")!, .malformed),
        ]
        for (link, want) in bad where SessionLink.parse(link, barracks: [barrack]) != .failure(want) { failures.append("\(link): \(SessionLink.parse(link, barracks: [barrack]))") }
        let model = WorkspaceModel(barracks: [barrack], daemon: nil)
        model.open(link: url("/etc", "claude-1"))
        if model.pendingSessionID != nil || model.notices.notices.last?.body != SessionLink.Problem.unknownBarrack.text { failures.append("a bad link moved the view or said nothing") }
        model.editInProgress = true
        model.open(link: good)
        if model.pendingSessionID != nil || !model.isConfirmingNavigation { failures.append("moved over an open edit") }
        model.confirmNavigation()
        if model.selectedBarrackID != barrack.id || model.destination != .history || model.pendingSessionID != "claude-1" { failures.append("confirmed: \(model.destination)") }
        if !model.panes.isEmpty { failures.append("a link opened a terminal") }
        return result("WH-01e", "aibcc://session 링크: 등록된 배럭의 실제 세션으로 이동만, 틀리면 이유를 알리고 제자리, 편집 중이면 먼저 물음", failures, start)
    }

    private static func result(_ id: String, _ title: String, _ failures: [String], _ start: ContinuousClock.Instant) -> TestResult {
        .make(id, title, status: failures.isEmpty ? .pass : .fail, cause: .app, evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }
}
