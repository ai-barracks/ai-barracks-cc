import Foundation

/// CommandCenter 2.10 with aib 1.14.0 (docs/rfcs/v1.14-outside-check.md in
/// ai-barracks): `aib check run` records and the Check chip that says when
/// aib, not the agent, judged the result. The JSON is real aib 1.14.0 output
/// (session IDs shortened).
@MainActor
enum CheckRunTests {
    static func run() -> [TestResult] { [records()] }

    static let passed = ###"{"schema":1,"session_id":"claude-1","command":"npm test","source":"agent.yaml","result":"pass","exit":0,"seconds":12.4,"timeout":600,"at":"2026-12-20T23:48","tail":"  42 passing (3s)","check_line":"`npm test` — aib check run, exit 0, 12초 → 통과"}"###
    static let timedOut = ###"{"schema":1,"session_id":"claude-1","command":"sleep 5","source":"argument","result":"timeout","exit":null,"seconds":3.0,"timeout":1,"at":"2026-12-20T23:48","tail":"","check_line":"`sleep 5` — aib check run, 1초 시간 초과 → 실패"}"###
    static let ended = ###"{"schema":1,"session_id":"claude-1","command":"npm test","source":"agent.yaml","result":"fail","exit":1,"seconds":8.0,"timeout":600,"at":"2026-12-21T09:02","tail":"1 failing","check_line":null}"###

    static func header(_ check: String) -> String {
        "# Session: claude-1\n- **Status**: active\n- **Task**: t\n- **Done**: 시험 통과\n- **Check**: \(check)\n\n## Log\n- [10:00] x\n"
    }

    /// CR-01a: the record decodes; the chip says "· aib" only while the Check
    /// line is the one aib wrote; old aib and failures are told apart; the
    /// reader takes regular files of this session only, never through a link.
    static func records() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        guard let pass = HandoffClient.parse(passed, as: CheckRun.self), let late = HandoffClient.parse(timedOut, as: CheckRun.self),
              let after = HandoffClient.parse(ended, as: CheckRun.self) else {
            return .make("CR-01a", "aib check run 기록 해석", status: .fail, cause: .app, evidence: ["failures": "decode"], startedAt: start)
        }
        if pass.result != .pass || pass.exit != 0 || pass.summary != "exit 0 · 12.4초 · 2026-12-20T23:48" { failures.append("pass \(pass.summary)") }
        if late.exit != nil || late.summary != "1초 시간 초과 · 3.0초 · 2026-12-20T23:48" || late.word != "실패(시간 초과)" {
            failures.append("timeout \(late.summary)")
        }
        // aib's own line: the chip says aib judged it, the help is the run.
        let mine = DoneCheck.read(header("`npm test` — aib check run, exit 0, 12초 → 통과"))
        if !pass.wrote(mine) || mine.label(ended: false, run: pass) != "Check 통과 · aib" || !mine.help(ended: false, run: pass).hasPrefix("aib가 `npm test`을 돌렸습니다")
            || !mine.help(ended: false, run: pass).contains("42 passing") { failures.append("aib line \(mine.label(ended: false, run: pass))") }
        // The agent rewrote it afterwards: its own report again, and the help says a run exists.
        let rewritten = DoneCheck.read(header("npm test 수동 확인 → 통과"))
        let help = rewritten.help(ended: true, run: pass)
        if pass.wrote(rewritten) || rewritten.label(ended: true, run: pass) != "Check 통과" || !help.contains("자기 신고") || !help.contains("aib 실행 기록은 따로") {
            failures.append("rewritten \(help)")
        }
        // An ended session: aib wrote no line, so nothing matches; without a run the chip is as before.
        if after.wrote(mine) || mine.label(ended: true) != "Check 통과" || !mine.help(ended: true).contains("자기 신고") { failures.append("ended") }
        // …but a failure aib saw does not hide behind the record's own 통과 (2.12 stayed green).
        if mine.label(ended: true, run: after) != "Check 통과 · aib 실행 실패" || mine.tone(ended: true, run: after) != .attention
            || !mine.help(ended: true, run: after).contains("exit 1") { failures.append("later failure: \(mine.label(ended: true, run: after))") }
        let failed = DoneCheck.read(header("npm test → 실패"))
        if failed.label(ended: true, run: after) != "Check 실패" || failed.tone(ended: true, run: after) != .failed
            || mine.tone(ended: true, run: pass) != .passed { failures.append("no conflict, but shown as one") }
        if DoneCheck.read(header("(pending)")).raw != nil || mine.raw != "`npm test` — aib check run, exit 0, 12초 → 통과" { failures.append("raw") }
        // aib answers JSON with 0 and 1; 2 is "could not run"; 1.13 does not know the command.
        if case let .success(r) = CheckRunClient.classify(output: "[INFO] x\n" + ended, status: 1), r.result == .fail {} else { failures.append("classify fail JSON") }
        if CheckRunClient.classify(output: "[ERR] Unknown command: check", status: 1) != .failure(.unsupported)
            || CheckRunClient.classify(output: "[ERR] No check command: set agent.yaml check, or give one after --", status: 2)
                != .failure(.failed("[ERR] No check command: set agent.yaml check, or give one after --"))
            || CheckRunClient.classify(output: "", status: AppConstants.ChildProcess.unknownStatus) != .failure(.failed("시간 초과")) {
            failures.append("classify")
        }
        if CheckRunClient.command(sessionID: "claude-1") != "AIB_NO_UPDATE_CHECK=1 AIB_NO_PROMPT=1 aib 'check' 'run' '--session' 'claude-1' '--timeout' '600' '--json'" {
            failures.append("command \(CheckRunClient.command(sessionID: "claude-1"))")
        }
        if AppConstants.CheckRun.timeout <= TimeInterval(AppConstants.CheckRun.aibTimeout) + 2 { failures.append("app limit not above aib's") }
        // Reader: this session's regular file only; a linked folder reads as nothing.
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("cr01a-\(UUID().uuidString)")
        let runs = root.appendingPathComponent(CheckRun.directory)
        defer { try? fm.removeItem(at: root) }
        do {
            try fm.createDirectory(at: runs, withIntermediateDirectories: true)
            try passed.write(to: runs.appendingPathComponent("claude-1.json"), atomically: true, encoding: .utf8)
            try passed.write(to: runs.appendingPathComponent("claude-2.json"), atomically: true, encoding: .utf8)   // another session's
            try passed.replacingOccurrences(of: #""schema":1"#, with: #""schema":2"#).replacingOccurrences(of: "claude-1", with: "claude-3")
                .write(to: runs.appendingPathComponent("claude-3.json"), atomically: true, encoding: .utf8)
            try (String(repeating: " ", count: CheckRun.maxBytes) + passed.replacingOccurrences(of: "claude-1", with: "claude-4"))
                .write(to: runs.appendingPathComponent("claude-4.json"), atomically: true, encoding: .utf8)
            try fm.createSymbolicLink(at: runs.appendingPathComponent("claude-5.json"), withDestinationURL: runs.appendingPathComponent("claude-1.json"))
            let all = CheckRun.readAll(barrackPath: root.path)
            if Set(all.keys) != ["claude-1"] || CheckRun.read(barrackPath: root.path, sessionID: "claude-1") != pass
                || CheckRun.read(barrackPath: root.path, sessionID: "claude-5") != nil || CheckRun.read(barrackPath: root.path, sessionID: "../x") != nil {
                failures.append("reader \(all.keys.sorted())")
            }
            let real = root.appendingPathComponent("elsewhere")
            try fm.moveItem(at: runs, to: real)
            try fm.createSymbolicLink(at: runs, withDestinationURL: real)
            if !CheckRun.readAll(barrackPath: root.path).isEmpty || CheckRun.read(barrackPath: root.path, sessionID: "claude-1") != nil {
                failures.append("read through a linked folder")
            }
        } catch { failures.append("fixture \(error)") }
        // The template audit counts the Check lines aib wrote (aib 1.14 done_check.ran).
        let dc = #"{"id":"done_check","title":"최근 세션의 Done·Check","state":"info","since":"1.8.0","new":false,"why":"w","detail":{"sessions":2,"done":2,"check":2,"ran":1},"fix":{"kind":"none","field":null,"command":null,"agent":false}}"#
        if (try? JSONDecoder().decode(BarrackAudit.Item.self, from: Data(dc.utf8)))?.detailText != "끝난 세션 2개 중 Done 2 · Check 결과 2 · aib가 돌림 1" { failures.append("audit ran") }
        let dc13 = dc.replacingOccurrences(of: #","ran":1"#, with: "")
        if (try? JSONDecoder().decode(BarrackAudit.Item.self, from: Data(dc13.utf8)))?.detailText != "끝난 세션 2개 중 Done 2 · Check 결과 2" { failures.append("audit 1.13") }
        return .make("CR-01a", "aib check run(aib 1.14 JSON): 기록 읽기(이 세션 정규 파일만, 링크 거부) · aib가 적은 Check만 '· aib' 칩 · 옛 aib 판별 · 점검의 aib가 돌림",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }
}
