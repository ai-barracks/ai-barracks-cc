import Darwin
import Foundation

/// Starting agents the way CC v1.6.1 does: `aib start <client>` in the
/// barrack, so aib's session tracking and hooks apply. The pane's login
/// shell stays after the agent exits.
enum AgentClient: String, CaseIterable, Identifiable, Sendable {
    /// `gemini` is no longer started (2026-11-24: Google moved personal
    /// accounts off Gemini CLI on 2026-06-18). The case stays so a pane saved
    /// before the removal still restores as an agent.
    case claude, codex, gemini, terminal

    /// The agents the app starts (`aib start <client>`).
    static let agents: [AgentClient] = [.claude, .codex]
    /// The New Agent choices: the agents, then a plain login shell.
    static let launchable: [AgentClient] = agents + [.terminal]

    var id: String { rawValue }
    var label: String { self == .terminal ? "터미널" : rawValue.capitalized }
    var symbol: String { self == .terminal ? "terminal" : "sparkles" }
}

enum AgentLauncher {
    /// nil = a plain login shell (the "터미널" choice). `profile` adds the
    /// client's model / effort (v1 Provider profiles); `task` is the first request.
    static func command(for client: AgentClient, skipPermissions: Bool, parallel: Bool = false,
                        profile: ProviderProfile = ProviderProfile(), task: String? = nil) -> String? {
        guard let start = start(client, skipPermissions: skipPermissions, parallel: parallel, profile: profile, task: task) else { return nil }
        // Ghostty execs `command` without a shell: wrap in a login shell
        // (the user's PATH finds aib) and keep the shell after the agent.
        // The user's terminal PATH first (UserShell): the login shell skips ~/.zshrc.
        return "/bin/zsh -lc " + shellQuote(UserShell.pathPrefix + start + "; exec /bin/zsh -l")
    }

    /// The `aib start …` line as the user would type it. aib passes `task`
    /// (its second positional argument) to the client as the first request.
    static func start(_ client: AgentClient, skipPermissions: Bool, parallel: Bool = false,
                      profile: ProviderProfile = ProviderProfile(), task: String? = nil) -> String? {
        guard AgentClient.agents.contains(client) else { return nil }
        return (["aib", "start", client.rawValue] + (skipPermissions ? ["--skip-permissions"] : []) + (parallel ? ["--parallel"] : [])
            + ProviderProfiles.arguments(profile, for: client).map(shellQuote)
            + (task.map { [shellQuote($0)] } ?? [])).joined(separator: " ")
    }

    /// The launch button's tooltip: the command, and what `approval` does to it.
    static func launchHelp(_ client: AgentClient, skipPermissions: Bool, parallel: Bool = false, approval: Approval) -> String {
        guard approval == .all else { return start(client, skipPermissions: skipPermissions, parallel: parallel) ?? "" }
        return (client == .claude ? "aib start claude — 모든 실행 요청 전 승인: plan mode로 시작"
            : "aib start \(client.rawValue) — 모든 실행 요청 전 승인: 안내만 가능(plan mode를 켜는 공식 설정 없음)")
            + (parallel ? " · 병렬 에이전트" : "")
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Acknowledging a `done` run, byte-compatible with CC v1.6.1 `write_ack`:
/// `sessions/.live/<id>.ack` = {version, acked_run_id, ack_ts}, atomic.
/// Never used for `blocked` (a waiting agent is not acknowledged away).
enum LivenessAck {
    @discardableResult
    static func write(barrackPath: String, sessionID: String, runID: String,
                      now: Int = Int(Date().timeIntervalSince1970)) -> Bool {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard !sessionID.isEmpty, sessionID.unicodeScalars.allSatisfy({ $0.isASCII && allowed.contains($0) })
        else { return false }
        let directory = URL(fileURLWithPath: barrackPath).appendingPathComponent("sessions/.live")
        let body: [String: Any] = ["version": 1, "acked_run_id": runID, "ack_ts": now]
        guard (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil,
              let data = try? JSONSerialization.data(withJSONObject: body)
        else { return false }
        // Data.write(.atomic) writes a temporary file and renames it.
        return (try? data.write(to: directory.appendingPathComponent("\(sessionID).ack"), options: .atomic)) != nil
    }
}

/// Which pane runs an agent: aib records the agent's pid; a pane owns it
/// if that pid descends from the pane's root process.
enum ProcessTree {
    static func parent(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return pid_t(info.pbi_ppid)
    }

    /// When it started, in epoch seconds.
    static func startSecond(of pid: pid_t) -> Int? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Int(info.pbi_start_tvsec)
    }

    /// The program in the foreground of `pid`'s terminal: its process
    /// group and leader name. nil when it cannot be read.
    static func foreground(of pid: pid_t?) -> ForegroundProgram? {
        guard let pid, pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let group = pid_t(info.e_tpgid)
        guard group > 0 else { return nil }
        var name = [CChar](repeating: 0, count: 256)
        guard proc_name(group, &name, UInt32(name.count)) > 0 else { return nil }
        return ForegroundProgram(group: group, name: String(cString: name))
    }

    static func hasChildren(_ pid: pid_t) -> Bool {
        var children = [pid_t](repeating: 0, count: 16)
        return proc_listchildpids(pid, &children, Int32(children.count * MemoryLayout<pid_t>.size)) > 0
    }

    static func isDescendant(_ pid: pid_t, of root: pid_t) -> Bool {
        var current = pid
        for _ in 0..<64 {
            if current == root { return true }
            guard current > 1, let next = parent(of: current), next != current else { return false }
            current = next
        }
        return false
    }
}

/// What a terminal was running in the foreground when the user said yes.
struct ForegroundProgram: Equatable, Sendable {
    let group: pid_t
    let name: String
}
