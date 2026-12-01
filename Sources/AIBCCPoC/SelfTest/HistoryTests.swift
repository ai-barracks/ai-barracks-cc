import Foundation

/// HS-02 (2026-12-02, user: "codex 세션이 먼저 쭉 보이고 그다음에 claude
/// 세션이 쭉 보이네" — the list was sorted by id text, so `codex-…` came
/// before every `claude-…`). History is newest first whatever the client,
/// and a search box finds a past session by its task, id or record body.
enum HistoryTests {
    static func run() -> [TestResult] { [ordering(), search(), statusWords(), staleActive()] }

    static func make(_ id: String, client: String = "Claude Code", started: String = "", status: String = "completed",
                     task: String = "", text: String = "") -> SessionRecord {
        SessionRecord(id: id, client: client, started: started, ended: "", status: status, task: task, continues: "", text: text)
    }

    /// The time comes from the id (minutes or seconds), else **Started**;
    /// a record with neither goes last.
    static func ordering() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let records = [
            make("claude-20261130-143617-0e69f712"),
            make("codex-20261124-1012"),
            make("claude-20261201-0900"),
            make("codex-20261130-143618-9cd9f99c"),
            make("gemini-20260508-1555"),
            make("claude-20261130-143617-council-slack-bridge-timeout"),
            make("handwritten", started: "2026-11-30 15:00"),
            make("no-time-at-all"),
            make("codex-20261124-1012.council-code-review-topic"),
        ]
        let ordered = SessionRecords.ordered(records).map(\.id)
        let expected = [
            "claude-20261201-0900", "handwritten", "codex-20261130-143618-9cd9f99c",
            "claude-20261130-143617-council-slack-bridge-timeout", "claude-20261130-143617-0e69f712",
            "codex-20261124-1012.council-code-review-topic", "codex-20261124-1012", "gemini-20260508-1555", "no-time-at-all",
        ]
        if ordered != expected { failures.append("order \(ordered)") }
        let keys: [(String, String, String)] = [
            ("claude-20260508-1555", "", "20260508155500"), ("codex-20261130-143618-9cd9f99c", "", "20261130143618"),
            ("x", "2026-11-30 15:00", "20261130150000"), ("x", "(unknown)", ""), ("claude-2026113-1430", "", ""),
        ]
        for (id, started, want) in keys where SessionRecords.timeKey(id: id, started: started) != want {
            failures.append("key \(id)/\(started) → \(SessionRecords.timeKey(id: id, started: started))")
        }
        return .make("HS-02a", "기록 목록 = 클라이언트와 상관없이 시작 시각 최신순(id의 시각, 없으면 Started)",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// Every word must match (any case) the task, id, client or the record
    /// body; a match only in the body shows the line it was found on.
    static func search() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let body = """
        # Session: codex-20261124-1012
        - **Task**: 로그인 버그 수정
        ## Log
        <!-- Format: - [HH:MM] ClickHouse comment -->
        - [10:20] ClickHouse 쿼리 튜닝 → MergeTree ORDER BY 변경
        """
        let records = [
            make("codex-20261124-1012", client: "Codex CLI", task: "로그인 버그 수정", text: body),
            make("claude-20261130-143617-0e69f712", task: "CC 업데이트 403 수정", text: "- **Task**: CC 업데이트 403 수정"),
            make("claude-20261201-0900", status: "active", task: "(pending)"),
        ]
        let ids = { (query: String) in
            SessionHistoryView.filter(records, status: .all, client: "all", hideEmpty: true, query: query).map(\.id)
        }
        let cases: [(String, [String])] = [
            ("", records.map(\.id)), ("  ", records.map(\.id)),
            ("로그인", ["codex-20261124-1012"]), ("clickhouse", ["codex-20261124-1012"]),
            ("수정 403", ["claude-20261130-143617-0e69f712"]), ("수정", ["codex-20261124-1012", "claude-20261130-143617-0e69f712"]),
            ("0e69f712", ["claude-20261130-143617-0e69f712"]), ("codex cli", ["codex-20261124-1012"]),
            ("20261201", ["claude-20261201-0900"]), ("없는말", []),
        ]
        for (query, want) in cases where ids(query) != want { failures.append("'\(query)' → \(ids(query))") }
        if SessionHistoryView.filter(records, status: .completed, client: "all", hideEmpty: true, query: "20261201") != [] {
            failures.append("query ignored the status filter")
        }
        let snippet = SessionHistoryView.snippet(records[0], query: "clickhouse")
        if snippet != "[10:20] ClickHouse 쿼리 튜닝 → MergeTree ORDER BY 변경" { failures.append("snippet \(snippet ?? "nil")") }
        if let shown = SessionHistoryView.snippet(records[0], query: "로그인") { failures.append("task match snippet \(shown)") }
        if SessionHistoryView.snippet(records[0], query: "") != nil { failures.append("empty query snippet") }
        let long = make("x", text: "- " + String(repeating: "가", count: 200) + " needle 끝")
        if let cut = SessionHistoryView.snippet(long, query: "needle"), !cut.hasPrefix("…") || !cut.contains("needle") {
            failures.append("long line \(cut.prefix(20))")
        }
        return .make("HS-02b", "기록 검색 = 모든 단어가 작업·ID·클라이언트·기록 본문에 있는 세션(대소문자 무시, 상태 필터와 함께), 본문에서만 찾으면 그 줄 표시",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// HS-03a (2026-12-02, user: a finished session could not be continued
    /// — its Status read "completed (세션종료;개발은 사용자 요청으로 중단, 미완료
    /// 작업 인계)"). The first word is the state; done/closed are completed,
    /// abandoned is interrupted.
    static func statusWords() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let cases: [(String, String, Bool)] = [
            ("completed", "completed", true), ("completed (세션종료;개발은 사용자 요청으로 중단, 미완료 작업 인계)", "completed", true),
            ("Completed — handed off", "completed", true), ("interrupted(reboot)", "interrupted", true), ("done", "completed", true),
            ("closed", "completed", true), ("abandoned", "interrupted", true), ("active", "active", false),
            ("active (재시작)", "active", false), ("", "", false), ("(unknown)", "", false),
        ]
        for (status, state, continues) in cases {
            let record = make("x", status: status, task: "t")
            if record.state != state || record.canContinue != continues {
                failures.append("'\(status)' → \(record.state) continue=\(record.canContinue)")
            }
        }
        let records = [make("a", status: "completed (세션종료)", task: "t"), make("b", status: "active (메모)"),
                       make("c", status: "abandoned", task: "t"), make("d", status: "done", task: "")]
        let ids = { (filter: SessionHistoryView.StatusFilter, hide: Bool) in
            SessionHistoryView.filter(records, status: filter, client: "all", hideEmpty: hide).map(\.id).joined()
        }
        if ids(.completed, false) != "ad" { failures.append("completed filter \(ids(.completed, false))") }
        if ids(.interrupted, false) != "c" { failures.append("interrupted filter \(ids(.interrupted, false))") }
        if ids(.active, true) != "b" { failures.append("annotated active hidden as empty") }
        if ids(.all, true) != "abc" { failures.append("hide empty \(ids(.all, true))") }
        return .make("HS-03a", "세션 상태 = Status의 첫 단어(뒤 설명 무시, done·closed=완료, abandoned=중단) — Continue·상태 필터·빈 세션 판정에 같이 적용",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// HS-04a (2026-12-02, user: after the MacBook restarted every agent was
    /// gone from Agents but History still said active and Continue was off).
    /// A status written before this boot is from a dead process whatever its
    /// pid is now; an `active` record not running here can be continued.
    static func staleActive() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let boot = 1_796_000_000
        // bootTime 0: the boot time could not be read, so nothing changes.
        let pids: [(Liveness.PidState, Int, Int, Liveness.PidState)] = [
            (.alive, boot - 60, boot, .dead), (.alive, boot + 60, boot, .alive), (.unknown, boot - 1, boot, .dead),
            (.unknown, boot + 1, boot, .unknown), (.alive, boot - 60, 0, .alive), (.dead, boot + 60, boot, .dead),
        ]
        for (raw, ts, bootTime, want) in pids where LivenessReader.pidState(raw, statusTimestamp: ts, bootTime: bootTime) != want {
            failures.append("pid \(raw) ts \(ts - boot) boot \(bootTime) → \(LivenessReader.pidState(raw, statusTimestamp: ts, bootTime: bootTime))")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hs04-\(UUID().uuidString)")
        let live = root.appendingPathComponent("sessions/.live")
        try? FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pid = Int(getpid())
        for (id, ts) in [("before-boot", boot - 600), ("after-boot", boot + 600)] {
            let json = "{\"session_id\":\"\(id)\",\"state\":\"working\",\"event\":\"PreToolUse\",\"ts\":\(ts),\"pid\":\(pid),\"run_id\":\"r\"}"
            try? json.write(to: live.appendingPathComponent("\(id).status"), atomically: true, encoding: .utf8)
        }
        let read = Dictionary(uniqueKeysWithValues: LivenessReader.read(barrackPath: root.path, now: boot + 650, bootTime: boot).map { ($0.id, $0) })
        if read["before-boot"]?.state != .interrupted || read["before-boot"]?.pidState != .dead { failures.append("before boot \(String(describing: read["before-boot"]?.state))") }
        if read["after-boot"]?.state != .working || read["after-boot"]?.pidState != .alive { failures.append("after boot \(String(describing: read["after-boot"]?.state))") }
        let session = { (pidState: Liveness.PidState) in
            LiveSession(id: "s", state: .working, ageSeconds: 0, pid: 1, cwd: nil, pidState: pidState)
        }
        let cases: [(String, LiveSession?, Bool, Bool)] = [
            ("active", nil, true, false), ("active", session(.dead), true, false), ("active", session(.alive), false, true),
            ("active", session(.unknown), false, true), ("active (메모)", session(.dead), true, false),
            ("completed", session(.alive), true, false), ("interrupted", nil, true, false), ("", nil, false, false),
        ]
        for (status, liveSession, continues, running) in cases {
            let record = make("s", status: status, task: "t")
            if SessionHistoryView.continuable(record, live: liveSession) != continues
                || SessionHistoryView.running(record, live: liveSession) != running {
                failures.append("\(status)/\(String(describing: liveSession?.pidState)) → continue \(SessionHistoryView.continuable(record, live: liveSession))")
            }
        }
        return .make("HS-04a", "재부팅 등으로 남은 active: 부팅 전 상태 기록은 죽은 프로세스, 이 맥에서 실행 중이 아닌 active 세션은 Continue 가능(실행 중이면 막음)",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }
}
