import Darwin
import Foundation

/// aib agent liveness (sessions/.live/<id>.status + optional .ack), folded
/// exactly like `aib sessions state` (aib 1.6.1).
enum Liveness: String, Sendable, CaseIterable {
    case working, workingStale = "working_stale", blocked, crashed, interrupted, done, idle, none

    /// Attention ring: something needs the user (spec §3).
    var needsAttention: Bool { self == .blocked || self == .done || self == .crashed }
    var isRunning: Bool { self == .working || self == .workingStale }

    var label: String {
        switch self {
        case .working: "작업 중"
        case .workingStale: "응답 없음"
        case .blocked: "입력 대기"
        case .crashed: "비정상 종료"
        case .interrupted: "중단됨"
        case .done: "완료"
        case .idle: "대기"
        case .none: "알 수 없음"
        }
    }

    enum PidState: Sendable { case alive, dead, unknown }

    /// Pure fold — must match aib's reference (`cmd_session_state`).
    /// SessionStart writes `working` before any turn: an agent waiting for its
    /// first prompt is idle, however long it waits (2026-11-24: it read
    /// "작업 중", then "응답 없음").
    static func fold(state: String, event: String, statusTimestamp: Int, runID: String, ack: Ack?,
                     now: Int, pid: PidState, staleAfter: Int) -> Liveness {
        let acked = ack.map { $0.runID == runID && $0.timestamp >= statusTimestamp } ?? false
        switch state {
        case "done": return acked ? .idle : .done
        case "blocked": return pid == .dead ? .crashed : .blocked
        case "working":
            if pid == .dead { return .interrupted }
            if event == "SessionStart" { return .idle }
            return now - statusTimestamp > staleAfter ? .workingStale : .working
        default: return .none
        }
    }

    struct Ack: Sendable, Equatable {
        let runID: String
        let timestamp: Int
    }
}

/// One session's folded state, with the evidence a tooltip should show.
struct LiveSession: Identifiable, Sendable, Equatable {
    let id: String
    let state: Liveness
    let ageSeconds: Int
    let pid: Int32
    let cwd: String?
    var runID = ""
    /// The status file's `ts` (epoch seconds). aib keeps one run_id for a
    /// whole session, so "a turn finished after X" is told by this.
    var updatedAt = 0
    /// The hook event that wrote it.
    var event = ""
    /// Whether the process that wrote it lives (dead when written before
    /// this boot): History lets an `active` record no process holds be
    /// continued.
    var pidState: Liveness.PidState = .unknown
    /// The session its Claude process has now. One process has one session at
    /// a time; /compact and /clear start the next one in it, and the file of
    /// the last one stays (2026-12-23: one conversation counted as twelve).
    var movedTo: String?
    /// aib's `lstart`: with the pid, the process and not only its number.
    var processStart = ""
    /// Who reports: `claude_hook` or `codex_hook`.
    var source = ""
    /// Claude's own ID of the conversation (aib 1.17.1), which names its transcript.
    var conversation: String?
    /// The `aib start codex` that made a Codex session (aib's note, 1.16);
    /// 0: none that still runs. Codex's own pid is its shared server's, which
    /// runs the sessions of several windows and outlives them.
    var launcher: Int32 = 0
    /// `sessions/<id>.md` is there, under an ID aib takes. Looked up only for
    /// a session that can be continued.
    var hasRecord = false

    /// The ring is for what needs you now. A `blocked` process is waiting
    /// for as long as it lives; a `done` or `crashed` nobody looked at for
    /// half a day is history (the maintenance queue offers gc), not an
    /// alarm — on 2026-11-01 five barracks rang for finishes 1 h–152 days old.
    var needsAttention: Bool {
        state == .blocked || (state.needsAttention && ageSeconds <= AppConstants.Liveness.attentionWindow)
    }
}

enum LivenessReader {
    /// AIB_LIVE_STALE_WORKING, default 180 s — the same knob aib reads.
    static var staleAfter: Int {
        ProcessInfo.processInfo.environment["AIB_LIVE_STALE_WORKING"].flatMap(Int.init) ?? 180
    }

    static func read(barrackPath: String, now: Int = Int(Date().timeIntervalSince1970), bootTime: Int = bootTime) -> [LiveSession] {
        let directory = URL(fileURLWithPath: barrackPath).appendingPathComponent("sessions/.live")
        let found = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let files: [(LiveSession, String?)] = found.filter { $0.pathExtension == "status" }.compactMap { file in
            guard let data = try? Data(contentsOf: file),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = json["session_id"] as? String, let state = json["state"] as? String,
                  let timestamp = json["ts"] as? Int
            else { return nil }
            let pid = Int32(json["pid"] as? Int ?? 0)
            let event = json["event"] as? String ?? ""
            let started = json["lstart"] as? String ?? ""
            var process = pidState(pidState(pid), statusTimestamp: timestamp, bootTime: bootTime)
            // The number belongs to another process by now (aib checks the same).
            if process == .alive, !ProcessTree.isSame(started, ProcessTree.started(pid)) { process = .dead }
            let folded = Liveness.fold(
                state: state, event: event, statusTimestamp: timestamp, runID: json["run_id"] as? String ?? "",
                ack: ack(for: file), now: now, pid: process, staleAfter: staleAfter
            )
            let isOpen = process == .alive && event != "SessionEnd"
            let session = LiveSession(id: id, state: folded, ageSeconds: max(now - timestamp, 0), pid: pid,
                                      cwd: json["cwd"] as? String, runID: json["run_id"] as? String ?? "",
                                      updatedAt: timestamp, event: event, pidState: process, processStart: started,
                                      source: json["source"] as? String ?? "", conversation: json["conversation"] as? String,
                                      launcher: isOpen && json["source"] as? String == "codex_hook" ? launcher(beside: file) : 0,
                                      hasRecord: isOpen && hasRecord(id, beside: file))
            // Codex's shared server runs several sessions at once: only Claude's.
            let isClaude = session.source == "claude_hook"
            return (session, isClaude && process == .alive ? "\(pid) \(started)" : nil)
        }
        .sorted { ($0.0.updatedAt, $0.0.id) > ($1.0.updatedAt, $1.0.id) }
        return markMoved(files)
    }

    /// Newest first: the first session of a process has it.
    private static func markMoved(_ sessions: [(LiveSession, String?)]) -> [LiveSession] {
        var holder: [String: String] = [:]
        return sessions.map { session, process in
            guard let process else { return session }
            guard let now = holder[process] else { holder[process] = session.id; return session }
            var moved = session
            moved.movedTo = now
            return moved
        }
    }

    /// The second word of `native/<session>.wrapper`: "<start, ms> <pid> <owners>"
    /// (the owners grow with each /new). A start that was killed leaves its
    /// note: a process younger than the note only has the same number.
    private static func launcher(beside statusFile: URL) -> Int32 {
        let name = statusFile.deletingPathExtension().lastPathComponent
        let note = statusFile.deletingLastPathComponent().appendingPathComponent("native/\(name).wrapper")
        guard case let .success(head) = BoundedFile.head(note.path, limit: AppConstants.Context.metaBytes) else { return 0 }
        let words = String(decoding: head, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        guard words.count > 2, let noted = Int(words[0]), let pid = Int32(words[1]), pid > 1,
              let started = ProcessTree.startSecond(of: pid), started <= noted / 1000 + 1 else { return 0 }
        return pid
    }

    /// aib's rule for an ID (`_aib_valid_sid`), which becomes a path here, and
    /// the file's own name.
    private static func hasRecord(_ id: String, beside statusFile: URL) -> Bool {
        guard id == statusFile.deletingPathExtension().lastPathComponent,
              id.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil else { return false }
        let record = statusFile.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(id + ".md")
        return (try? FileManager.default.attributesOfItem(atPath: record.path))?[.type] as? FileAttributeType == .typeRegular
    }

    private static func ack(for statusFile: URL) -> Liveness.Ack? {
        guard let data = try? Data(contentsOf: statusFile.deletingPathExtension().appendingPathExtension("ack")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let runID = json["acked_run_id"] as? String, let timestamp = json["ack_ts"] as? Int
        else { return nil }
        return Liveness.Ack(runID: runID, timestamp: timestamp)
    }

    /// A status written before this boot is from a process the restart
    /// ended, even if its pid now belongs to another one (2026-12-02: after
    /// the MacBook restarted, History still showed those sessions running).
    static func pidState(_ state: Liveness.PidState, statusTimestamp: Int, bootTime: Int) -> Liveness.PidState {
        bootTime > 0 && statusTimestamp < bootTime ? .dead : state
    }

    /// When this Mac started (`kern.boottime`), 0 if it cannot be read.
    static let bootTime: Int = {
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        return sysctl(&mib, 2, &boot, &size, nil, 0) == 0 ? Int(boot.tv_sec) : 0
    }()

    private static func pidState(_ pid: Int32) -> Liveness.PidState {
        guard pid > 0 else { return .unknown }
        if kill(pid, 0) == 0 { return .alive }
        return errno == ESRCH ? .dead : .unknown
    }
}
