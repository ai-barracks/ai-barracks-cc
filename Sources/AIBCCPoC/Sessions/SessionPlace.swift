import Darwin
import Foundation

/// Where a live session is open on this Mac. aib's hook leaves the agent's
/// pid; its ancestors say the rest. (2026-12-22: "내 컴퓨터에서 응답이 어디
/// 있지?" — the session ran in a detached tmux, and the app only knew that
/// it was running.)
indirect enum SessionPlace: Equatable, Sendable {
    /// tmux: `pane` nil when the server does not answer (`problem` says why).
    case tmux(TmuxPlace)
    /// A Mac app: Claude, ChatGPT, Terminal, …
    case app(name: String, path: String)
    /// Codex's shared background server: its pid says nothing about the window.
    case codexServer
    /// The one Codex window open on the barrack: most likely this session's,
    /// worked out from the folder and not from the session.
    case guess(SessionPlace, window: pid_t)
    /// The process is there, but nothing known holds it.
    case unknown
    /// The process is gone.
    case ended
}

struct TmuxPlace: Equatable, Sendable {
    struct Pane: Equatable, Sendable {
        let sessionID, sessionName, windowID, windowIndex, paneID: String
        /// Terminals looking at this session now.
        let attached: Int
        let isCurrentWindow: Bool
    }

    /// "-L name" or "-S path", as the server was started; empty: not known,
    /// and then no tmux is asked (it would be the default one, another server).
    let socket: [String]
    let server: pid_t
    /// The server's start time as `ps -o lstart=` writes it: with the pid, the
    /// same process and not one that got its number later.
    var serverStart = ""
    /// The process in the pane, by which it is found again after a revival.
    var panePID: pid_t = 0
    let pane: Pane?
    /// The socket file is gone: nothing can attach until it is made again.
    var isSocketMissing = false

    var label: String {
        let name = pane.map { "\($0.sessionName) (창 \($0.windowIndex))" } ?? socket.last ?? ""
        return name.isEmpty ? "tmux" : "tmux \(name)"
    }

    /// Opens exactly this pane. When someone else looks at the session their
    /// size stays; when they look at another window of it, nothing is offered:
    /// a tmux session has one current window, and changing it would turn theirs.
    var attachCommand: String? {
        guard let pane, pane.attached == 0 || pane.isCurrentWindow else { return nil }
        return pane.attached == 0 ? exactCommand : Self.line(["tmux"] + socket + ["attach-session", "-f", "ignore-size", "-t", pane.sessionID])
    }

    /// The same for a pane whether or not someone looks: a terminal here that
    /// was opened with it is used again.
    var exactCommand: String? {
        pane.map { Self.line(["tmux"] + socket + ["attach-session", "-t", "\($0.sessionID):\($0.windowID).\($0.paneID)"]) }
    }

    var canRevive: Bool { isSocketMissing && !socket.isEmpty && !serverStart.isEmpty && panePID > 1 }

    /// tmux(1): "If the socket is accidentally removed, the SIGUSR1 signal may
    /// be sent to the tmux server process to recreate it." Shown first, done
    /// on Enter; the pid must still be the same process, and only the pane
    /// that was asked for is opened.
    var reviveCommand: String {
        let tmux = Self.line(["tmux"] + socket)
        let find = "\(tmux) list-panes -a -F '#{pane_pid} #{session_id}:#{window_id}.#{pane_id}' | awk '$1 == \(panePID) { print $2 }'"
        return "printf '%s\\n' 'tmux 서버(\(server))는 살아 있지만 연결 파일이 지워져 붙을 수 없습니다.' '서버에 USR1 신호를 보내면 tmux가 파일을 다시 만듭니다. 안의 작업은 그대로입니다.' '--- Enter를 누르면 진행, Ctrl+C로 취소 ---' && read && "
            + "if [ \"$(LC_ALL=C ps -o lstart= -p \(server) | xargs)\" = \(AgentLauncher.shellQuote(serverStart)) ]; then kill -USR1 \(server); sleep 1; "
            + "pane=\"$(\(find))\"; if [ -n \"$pane\" ]; then \(tmux) attach-session -t \"$pane\"; else echo '되살렸지만 그 창이 더는 없습니다.'; fi; "
            + "else echo '그 tmux 서버가 더는 없습니다.'; fi"
    }

    private static func line(_ words: [String]) -> String { words.map(AgentLauncher.shellQuote).joined(separator: " ") }
}

/// What the finder asks of the process table (tests hand in their own).
struct ProcessTable: Sendable {
    var parent: @Sendable (pid_t) -> pid_t?
    var path: @Sendable (pid_t) -> String?
    var arguments: @Sendable (pid_t) -> [String]
    var environment: @Sendable (pid_t) -> [String: String] = { _ in [:] }
    var started: @Sendable (pid_t) -> String? = { _ in nil }
    var cwd: @Sendable (pid_t) -> String?
    var all: @Sendable () -> [pid_t]

    static let live = ProcessTable(parent: { ProcessTree.parent(of: $0) }, path: { ProcessTree.path(of: $0) },
                                   arguments: { ProcessTree.words(of: $0).arguments },
                                   environment: { ProcessTree.words(of: $0).environment }, started: { ProcessTree.started($0) }, cwd: { ProcessCWD.path(of: $0) }, all: { ProcessTree.all() })

    func name(_ pid: pid_t) -> String { (path(pid) as NSString?)?.lastPathComponent ?? "" }

    /// `pid` and its ancestors, up to launchd.
    func chain(_ pid: pid_t) -> [pid_t] {
        var chain: [pid_t] = [], current = pid
        while current > 1, chain.count < 64, !chain.contains(current) {
            chain.append(current)
            guard let next = parent(current) else { break }
            current = next
        }
        return chain
    }
}

struct SessionPlaceFinder: Sendable {
    /// `tmux <arguments>` → output and exit status.
    typealias Tmux = @Sendable (_ arguments: [String]) async -> (output: String, status: Int32)

    var table = ProcessTable.live
    var tmux: Tmux = { arguments in
        await ProcessOutput.runWithStatus(URL(fileURLWithPath: "/bin/zsh"),
                                          UserShell.loginArguments((["tmux"] + arguments).map(AgentLauncher.shellQuote).joined(separator: " ")),
                                          in: NSHomeDirectory(), timeout: AppConstants.Places.tmuxTimeout)
    }
    /// Surely not there: a folder that cannot be read is not a missing file.
    var isMissing: @Sendable (String) -> Bool = { access($0, F_OK) != 0 && errno == ENOENT }

    /// `started`: what aib wrote beside the pid; another start time is another
    /// process with the same number.
    func find(pid: pid_t, started: String = "", barrackPath: String) async -> SessionPlace {
        guard pid > 1, table.path(pid) != nil, ProcessTree.isSame(started, table.started(pid)) else { return .ended }
        let place = await place(of: pid)
        guard place == .codexServer else { return place }
        // The window is another process. Only one Codex window on this barrack:
        // most likely that one — and said to be a guess.
        let windows = codexWindows(barrackPath: barrackPath)
        guard windows.count == 1 else { return .codexServer }
        return .guess(await self.place(of: windows[0]), window: windows[0])
    }

    private func place(of pid: pid_t) async -> SessionPlace {
        // Codex's server first: where it was started says nothing about its
        // windows. ChatGPT's own server is part of that app.
        if table.name(pid).hasPrefix("codex"), table.arguments(pid).contains("app-server") {
            return table.path(pid).flatMap(Self.appBundle) ?? .codexServer
        }
        let chain = table.chain(pid)
        if let index = chain.firstIndex(where: { table.name($0) == "tmux" }), index > 0 {
            return .tmux(await tmuxPlace(server: chain[index], pane: chain[index - 1]))
        }
        // The outermost app: Claude's own claude.app runs inside Claude.app.
        if let app = chain.compactMap({ table.path($0).flatMap(Self.appBundle) }).last { return app }
        return .unknown
    }

    static func appBundle(_ path: String) -> SessionPlace? {
        guard let end = path.range(of: ".app/") else { return nil }
        let bundle = String(path[..<end.lowerBound]) + ".app"
        return .app(name: ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension, path: bundle)
    }

    func codexWindows(barrackPath: String) -> [pid_t] {
        let notWindows: Set<String> = ["app-server", "exec", "e", "mcp-server", "remote-control", "proto", "completion", "login", "logout"]
        let windows = table.all().filter { pid in
            guard table.name(pid).hasPrefix("codex") else { return false }
            let words = table.arguments(pid).dropFirst()
            if words.contains(where: notWindows.contains) { return false }
            return Self.folder(words, cwd: table.cwd(pid) ?? "/") == URL(fileURLWithPath: barrackPath).standardizedFileURL.path
        }
        return windows.filter { pid in !windows.contains { $0 != pid && table.chain(pid).contains($0) } }   // a launcher and its binary are one
    }

    /// Where a Codex window works: `-C dir`, `-Cdir`, `--cd dir`, `--cd=dir`, else its folder.
    static func folder(_ words: ArraySlice<String>, cwd: String) -> String {
        var given: String?
        for (index, word) in zip(words.indices, words) {
            if word == "-C" || word == "--cd" { given = index + 1 < words.endIndex ? words[index + 1] : nil }
            else if word.hasPrefix("--cd=") { given = String(word.dropFirst(5)) }
            else if word.hasPrefix("-C"), word.count > 2 { given = String(word.dropFirst(2)) }
        }
        return URL(fileURLWithPath: given ?? ".", relativeTo: URL(fileURLWithPath: cwd, isDirectory: true)).standardizedFileURL.path
    }

    private func tmuxPlace(server: pid_t, pane: pid_t) async -> TmuxPlace {
        let start = table.started(server) ?? ""
        guard let socket = Self.socket(table.arguments(server), folder: table.environment(server)["TMUX_TMPDIR"]) else {
            return TmuxPlace(socket: [], server: server, serverStart: start, panePID: pane, pane: nil)
        }
        let result = await tmux(socket + ["list-panes", "-a", "-F", Self.format])
        if result.status == 0 {
            return TmuxPlace(socket: socket, server: server, serverStart: start, panePID: pane, pane: Self.pane(result.output, pid: pane))
        }
        let file = socket[0] == "-S" ? socket[1] : "/private/tmp/tmux-\(getuid())/\(socket[1])"
        return TmuxPlace(socket: socket, server: server, serverStart: start, panePID: pane, pane: nil, isSocketMissing: isMissing(file))
    }

    /// The server's own `-L name` / `-S path`, read as tmux reads its options
    /// (before the command, letters may be joined). nil: argv could not be read.
    static func socket(_ arguments: [String], folder: String? = nil) -> [String]? {
        guard !arguments.isEmpty else { return nil }
        var words = arguments.dropFirst(), name = "default"
        while let word = words.first, word.hasPrefix("-"), word != "-", word != "--" {
            words = words.dropFirst()
            var letters = word.dropFirst()
            while let letter = letters.popFirst() {
                guard "cfLST".contains(letter) else { continue }   // the options with a value
                let value = letters.isEmpty ? words.popFirst() : String(letters)
                guard let value, !value.isEmpty else { return nil }
                if letter == "S" { return ["-S", value] }
                if letter == "L" { name = value }
                break
            }
        }
        // Started with its own folder for sockets: ask by the full path.
        guard let folder, !folder.isEmpty else { return ["-L", name] }
        return ["-S", "\(folder)/tmux-\(getuid())/\(name)"]
    }

    /// The name last: it may hold anything.
    static let format = "#{pane_pid}|#{session_id}|#{window_id}|#{window_index}|#{pane_id}|#{session_attached}|#{window_active}|#{session_name}"

    static func pane(_ output: String, pid: pid_t) -> TmuxPlace.Pane? {
        for line in output.split(separator: "\n") {
            let f = line.split(separator: "|", maxSplits: 7, omittingEmptySubsequences: false).map(String.init)
            guard f.count == 8, pid_t(f[0]) == pid, f[1].hasPrefix("$"), f[2].hasPrefix("@"), f[4].hasPrefix("%") else { continue }
            return .init(sessionID: f[1], sessionName: f[7], windowID: f[2], windowIndex: f[3], paneID: f[4],
                         attached: Int(f[5]) ?? 0, isCurrentWindow: f[6] == "1")
        }
        return nil
    }
}

extension ProcessTree {
    static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }

    static func all() -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(max(count, 0))).filter { $0 > 1 }
    }

    /// argv and environment of another process of this user (KERN_PROCARGS2:
    /// argc, the executable path, padding, argv, then the environment).
    static func words(of pid: pid_t) -> (arguments: [String], environment: [String: String]) {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return ([], [:]) }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0 else { return ([], [:]) }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        var index = MemoryLayout<Int32>.size
        while index < size, bytes[index] != 0 { index += 1 }
        while index < size, bytes[index] == 0 { index += 1 }
        var words: [String] = []
        while index < size {
            let end = bytes[index..<size].firstIndex(of: 0) ?? size
            if words.count >= count, end == index { break }
            words.append(String(decoding: bytes[index..<end], as: UTF8.self))
            index = end + 1
        }
        let environment = words.dropFirst(count).compactMap { word in word.firstIndex(of: "=").map { (String(word[..<$0]), String(word[word.index(after: $0)...])) } }
        return (Array(words.prefix(count)), Dictionary(environment, uniquingKeysWith: { a, _ in a }))
    }

    /// When a process started, as `LC_ALL=C ps -o lstart=` writes it, single spaces.
    static func started(_ pid: pid_t) -> String? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        var time = time_t(info.pbi_start_tvsec), t = tm()
        localtime_r(&time, &t)
        let days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        guard days.indices.contains(Int(t.tm_wday)), months.indices.contains(Int(t.tm_mon)) else { return nil }
        return "\(days[Int(t.tm_wday)]) \(months[Int(t.tm_mon)]) \(t.tm_mday) " + String(format: "%02d:%02d:%02d", t.tm_hour, t.tm_min, t.tm_sec) + " \(t.tm_year + 1900)"
    }

    static func oneSpaced(_ text: String) -> String { text.split(separator: " ").joined(separator: " ") }

    /// Whether aib's record of a start time is this process's. A record in
    /// another language or none at all says nothing, and is not held against it.
    static func isSame(_ recorded: String, _ actual: String?) -> Bool {
        let recorded = oneSpaced(recorded)
        guard let actual, recorded.range(of: #"^[A-Z][a-z]{2} [A-Z][a-z]{2} \d{1,2} \d\d:\d\d:\d\d \d{4}$"#, options: .regularExpression) != nil else { return true }
        return recorded == actual
    }
}
