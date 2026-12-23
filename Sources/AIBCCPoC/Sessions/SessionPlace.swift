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

    /// "-L name" or "-S path", as the server was started.
    let socket: [String]
    let server: pid_t
    let pane: Pane?
    /// The socket file is gone: nothing can attach until it is made again.
    var isSocketMissing = false

    var label: String {
        let name = pane.map { "\($0.sessionName) (창 \($0.windowIndex))" } ?? socket.last ?? "기본"
        return "tmux \(name)"
    }

    /// Opens exactly this pane. When someone else looks at the session, their
    /// size and window stay as they are.
    var attachCommand: String? {
        guard let pane else { return nil }
        let target = pane.attached > 0 ? ["-f", "ignore-size", "-t", pane.sessionID]
            : ["-t", "\(pane.sessionID):\(pane.windowID).\(pane.paneID)"]
        return Self.line(["tmux"] + socket + ["attach-session"] + target)
    }

    /// tmux(1): "If the socket is accidentally removed, the SIGUSR1 signal may
    /// be sent to the tmux server process to recreate it." Shown first, done
    /// on Enter; the pid must still be that tmux.
    var reviveCommand: String {
        let attach = Self.line(["tmux"] + socket + ["attach-session"])
        return "printf '%s\\n' 'tmux 서버(\(server))는 살아 있지만 연결 파일이 지워져 붙을 수 없습니다.' '서버에 USR1 신호를 보내면 tmux가 파일을 다시 만듭니다. 안의 작업은 그대로입니다.' '--- Enter를 누르면 진행, Ctrl+C로 취소 ---' && read && "
            + "case \"$(ps -o comm= -p \(server))\" in *tmux) kill -USR1 \(server) && sleep 1 && \(attach) ;; *) echo '그 tmux 서버가 더는 없습니다.' ;; esac"
    }

    private static func line(_ words: [String]) -> String { words.map(AgentLauncher.shellQuote).joined(separator: " ") }
}

/// What the finder asks of the process table (tests hand in their own).
struct ProcessTable: Sendable {
    var parent: @Sendable (pid_t) -> pid_t?
    var path: @Sendable (pid_t) -> String?
    var arguments: @Sendable (pid_t) -> [String]
    var cwd: @Sendable (pid_t) -> String?
    var all: @Sendable () -> [pid_t]

    static let live = ProcessTable(parent: { ProcessTree.parent(of: $0) }, path: { ProcessTree.path(of: $0) },
                                   arguments: { ProcessTree.arguments(of: $0) }, cwd: { ProcessCWD.path(of: $0) }, all: { ProcessTree.all() })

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
    var exists: @Sendable (String) -> Bool = { access($0, F_OK) == 0 }

    func find(pid: pid_t, barrackPath: String) async -> SessionPlace {
        guard pid > 1, table.path(pid) != nil else { return .ended }
        let place = await place(of: pid)
        guard place == .codexServer else { return place }
        // The window is another process. Only one Codex window on this barrack:
        // most likely that one — and said to be a guess.
        let windows = codexWindows(barrackPath: barrackPath)
        guard windows.count == 1 else { return .codexServer }
        return .guess(await self.place(of: windows[0]), window: windows[0])
    }

    private func place(of pid: pid_t) async -> SessionPlace {
        let chain = table.chain(pid)
        if let index = chain.firstIndex(where: { table.name($0) == "tmux" }), index > 0 {
            return .tmux(await tmuxPlace(server: chain[index], pane: chain[index - 1]))
        }
        // The outermost app: Claude's own claude.app runs inside Claude.app.
        if let app = chain.compactMap({ table.path($0).flatMap(Self.appBundle) }).last { return app }
        if table.name(pid).hasPrefix("codex"), table.arguments(pid).contains("app-server") { return .codexServer }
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
            let folder = words.firstIndex(where: { $0 == "-C" || $0 == "--cd" }).flatMap { $0 + 1 < words.endIndex ? words[$0 + 1] : nil }
            return (folder ?? table.cwd(pid)) == barrackPath
        }
        return windows.filter { pid in !windows.contains { $0 != pid && table.chain(pid).contains($0) } }   // a launcher and its binary are one
    }

    private func tmuxPlace(server: pid_t, pane: pid_t) async -> TmuxPlace {
        let socket = Self.socket(table.arguments(server))
        let result = await tmux(socket + ["list-panes", "-a", "-F", Self.format])
        if result.status == 0 {
            return TmuxPlace(socket: socket, server: server, pane: Self.pane(result.output, pid: pane))
        }
        let file = socket.first == "-S" ? socket[1] : "/private/tmp/tmux-\(getuid())/\(socket.last ?? "default")"
        return TmuxPlace(socket: socket, server: server, pane: nil, isSocketMissing: !exists(file))
    }

    /// The server's own `-L name` / `-S path`: options come before the command.
    static func socket(_ arguments: [String]) -> [String] {
        var words = arguments.dropFirst()
        while let word = words.popFirst(), word.hasPrefix("-") {
            for option in ["-L", "-S"] where word.hasPrefix(option) {
                if word.count > 2 { return [option, String(word.dropFirst(2))] }
                return words.first.map { [option, $0] } ?? []
            }
            if ["-c", "-f", "-T"].contains(word) { words = words.dropFirst() }
        }
        return ["-L", "default"]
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

    /// argv of another process of this user (KERN_PROCARGS2: argc, the
    /// executable path, padding, then argv).
    static func arguments(of pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0 else { return [] }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        var index = MemoryLayout<Int32>.size
        while index < size, bytes[index] != 0 { index += 1 }
        while index < size, bytes[index] == 0 { index += 1 }
        var words: [String] = []
        while words.count < count, index < size {
            let end = bytes[index..<size].firstIndex(of: 0) ?? size
            words.append(String(decoding: bytes[index..<end], as: UTF8.self))
            index = end + 1
        }
        return words
    }
}
