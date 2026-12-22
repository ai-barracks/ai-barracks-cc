import Foundation

/// CommandCenter 2.8 with aib 1.12 (lessons from the scaling-agents report,
/// Anthropic Institute 2026-12-15): the other client's reading of a session's
/// Done (`aib verify`), the Codex model check (`aib doctor --json` models), and
/// rules with no condition (`no_condition`). JSON below is real aib 1.12 output.
@MainActor
enum AgentTeamTests {
    static func run() async -> [TestResult] {
        [crossCheckRecords(), await crossCheckClient(), crossCheckStale(), modelLabels(), doctorModels(), ruleConditions()]
    }

    nonisolated static let verify112 = #"{"schema":1,"session_id":"claude-20261216-162856-e88189fa","by":"codex","model":"default","at":"2026-12-16T17:24","status":"completed","done":"d","check":"c → 통과","verdict":"unclear","summary":"기록이 Done을 뒷받침하지 않습니다.","gaps":["자산을 다시 받은 기록이 없음"]}"#
    nonisolated static let doctor112 = #"{"schema":1,"jq":"/usr/bin/jq","hooks":{"claude":true,"codex":true,"codex_trust":"unknown — trust once in Codex: /hooks"},"claude_auto_memory":{"enabled":true,"source":"default","barrack":true,"memory_md":"","loaded_bytes":0},"codex_memories":{"enabled":false,"source":"default"},"recall":{"enabled":false,"source":"defaults"},"models":{"codex":{"configured":"gpt-6.3-astra","known":false,"source":"/h/.codex/config.toml"}},"aib":{"version":"1.12.0","path":"/x/aib"},"clients":{"claude":{"path":"/x/claude","version":"2.1"},"codex":{"path":"/x/codex","version":"0.160.0"}}}"#
    nonisolated static let rulesCheck112 = #"{"schema":1,"bytes":33,"over_limit":false,"no_condition":true,"budget":{"bytes":736,"max":32768,"after":770,"over":false,"retire":null},"similar":[]}"#

    private static func result(_ id: String, _ title: String, _ failures: [String], _ start: ContinuousClock.Instant) -> TestResult {
        .make(id, title, status: failures.isEmpty ? .pass : .fail, cause: .app,
              evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// XC-01a: sessions/.checks/<id>.json is read only when it is a regular,
    /// small, schema-1 file written for that session; History reads them all at once.
    static func crossCheckRecords() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-xc-\(UUID().uuidString)")
        let dir = root.appendingPathComponent(CrossCheck.directory)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let good = "claude-20261216-162856-e88189fa"
            try Data(verify112.utf8).write(to: dir.appendingPathComponent("\(good).json"))
            try Data(verify112.utf8).write(to: dir.appendingPathComponent("other-session.json"))   // names another session
            try Data(verify112.replacingOccurrences(of: #""schema":1"#, with: #""schema":2"#).utf8)
                .write(to: dir.appendingPathComponent("schema2.json"))
            try Data(String(repeating: " ", count: CrossCheck.maxBytes + 1).utf8).write(to: dir.appendingPathComponent("big.json"))
            try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("link.json"),
                                                       withDestinationURL: dir.appendingPathComponent("\(good).json"))
            let read = CrossCheck.read(barrackPath: root.path, sessionID: good)
            if read?.verdict != .unclear || read?.by != "codex" || read?.gaps != ["자산을 다시 받은 기록이 없음"] { failures.append("read \(String(describing: read))") }
            if read?.label != "교차 확인 불분명" { failures.append("label") }
            if read?.help.hasPrefix("Codex 판정 (2026-12-16 17:24): ") != true || read?.help.contains("빈 곳: 자산을") != true {
                failures.append("help \(read?.help ?? "")")
            }
            if CrossCheck.read(barrackPath: root.path, sessionID: "../\(good)") != nil { failures.append("path id") }
            if CrossCheck.read(barrackPath: root.path, sessionID: "link") != nil { failures.append("symlink read") }
            let all = CrossCheck.readAll(barrackPath: root.path)
            if Set(all.keys) != [good] { failures.append("readAll keys \(all.keys.sorted())") }
            if !CrossCheck.readAll(barrackPath: root.appendingPathComponent("none").path).isEmpty { failures.append("missing dir") }
        } catch { failures.append("setup \(error)") }
        return result("XC-01a", "교차 확인 기록(sessions/.checks) 읽기: 정규 파일·크기·schema·세션 일치만, 기록 화면은 한 번에", failures, start)
    }

    /// XC-01b: the app runs `aib verify <id> --json` and reads its line; an
    /// old aib says so; the button is pressed for when Check failed or is missing.
    static func crossCheckClient() async -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let id = "claude-20261216-162856-e88189fa"
        if CrossCheckClient.command(sessionID: id) != "AIB_NO_UPDATE_CHECK=1 AIB_NO_PROMPT=1 aib 'verify' '\(id)' '--json'" {
            failures.append("command \(CrossCheckClient.command(sessionID: id))")
        }
        if case let .success(v) = CrossCheckClient.classify(output: "[WARN] x\n\(verify112)\n", status: 0) {
            if v.verdict != .unclear { failures.append("verdict") }
        } else { failures.append("success") }
        if CrossCheckClient.classify(output: "[ERR]  Unknown command: verify", status: 1) != .failure(.unsupported) { failures.append("unsupported") }
        if CrossCheckClient.classify(output: "", status: AppConstants.ChildProcess.unknownStatus) != .failure(.failed("시간 초과")) { failures.append("timeout") }
        if CrossCheckClient.classify(output: "[ERR]  verify: Codex CLI did not answer (exit 2)\n", status: 3)
            != .failure(.failed("[ERR]  verify: Codex CLI did not answer (exit 2)")) { failures.append("failure line") }
        let seen = SeenCommands()
        let ran = await CrossCheckClient.run(sessionID: id, in: "/tmp/b1", runner: { command, directory in
            await seen.add("\(directory) \(command)"); return (verify112, 0)
        })
        if case .success = ran {} else { failures.append("run") }
        if await seen.all != ["/tmp/b1 AIB_NO_UPDATE_CHECK=1 AIB_NO_PROMPT=1 aib 'verify' '\(id)' '--json'"] { failures.append("ran \(await seen.all)") }
        if case .success = await CrossCheckClient.run(sessionID: "../x", in: "/tmp/b1", runner: { _, _ in (verify112, 0) }) { failures.append("path id ran") }
        let doneFailed = DoneCheck(done: "d", method: "m", result: .failed, evidence: nil)
        let donePassed = DoneCheck(done: "d", method: "m", result: .passed, evidence: nil)
        let doneMissing = DoneCheck(done: "d", method: nil, result: nil, evidence: nil)
        let noDone = DoneCheck(done: nil, method: "m", result: .failed, evidence: nil)
        if !CrossCheckClient.suggested(doneFailed, ended: true) || !CrossCheckClient.suggested(doneMissing, ended: true) { failures.append("suggest failed/missing") }
        if CrossCheckClient.suggested(donePassed, ended: true) || CrossCheckClient.suggested(doneFailed, ended: false) { failures.append("suggest passed/running") }
        if CrossCheckClient.available(noDone) || !CrossCheckClient.available(donePassed) { failures.append("available") }
        return result("XC-01b", "교차 확인 실행: aib verify --json 한 줄 해석·옛 aib 안내·시간 초과, Check 실패·없음이면 버튼 강조", failures, start)
    }

    /// XC-01c: a verdict on a record that has moved on is shown as stale —
    /// Done or Check rewritten, or a session read while active that has ended.
    static func crossCheckStale() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        func record(done: String, check: String, status: String) -> String {
            "# Session: s\n\n- **Client**: Claude Code\n- **Status**: \(status)\n- **Task**: t\n- **Done**: \(done)\n- **Check**: \(check)\n\n## Log\n- [10:00] x\n"
        }
        let json = verify112.replacingOccurrences(of: #""status":"completed""#, with: #""status":"active""#)
        guard let answer = AibJSON.parse(json, as: CrossCheck.self) else { return result("XC-01c", "stale", ["decode"], start) }
        if answer.done != "d" || answer.check != "c → 통과" || answer.status != "active" { failures.append("fields") }
        if answer.isStale(recordText: record(done: "d", check: "c → 통과", status: "active")) { failures.append("same record stale") }
        if !answer.isStale(recordText: record(done: "d 더 넓게", check: "c → 통과", status: "active")) { failures.append("done changed") }
        if !answer.isStale(recordText: record(done: "d", check: "c → 실패", status: "active")) { failures.append("check changed") }
        if !answer.isStale(recordText: record(done: "d", check: "c → 통과", status: "completed")) { failures.append("ended since") }
        if let ended = AibJSON.parse(verify112, as: CrossCheck.self),
           ended.isStale(recordText: record(done: "d", check: "c → 통과", status: "completed")) { failures.append("ended record stale") }
        let old = verify112.replacingOccurrences(of: #","status":"completed","done":"d","check":"c → 통과""#, with: "")
        if let noFields = AibJSON.parse(old, as: CrossCheck.self) {
            if noFields.isStale(recordText: record(done: "x", check: "y", status: "completed")) { failures.append("no fields stale") }
        } else { failures.append("no fields decode") }
        // A check run after the verdict (2.12 kept "교차 확인 충족" beside a newer failure).
        let same = record(done: "d", check: "c → 통과", status: "completed")
        func run(_ at: String, _ result: String = "pass", _ seconds: String = "1.5") -> CheckRun? {
            AibJSON.parse(#"{"schema":1,"session_id":"s","command":"make t","source":"argument","result":"\#(result)","exit":\#(result == "pass" ? 0 : 1),"seconds":\#(seconds),"timeout":600,"at":"\#(at)","tail":"","check_line":null}"#, as: CheckRun.self)
        }
        // aib 1.16.1 names the run it read (null: none).
        let seen = verify112.replacingOccurrences(of: #""check":"c → 통과""#, with: #""check":"c → 통과","run":{"at":"2026-12-16T10:00","command":"make t","result":"pass","exit":0,"seconds":1.5}"#)
        let none = verify112.replacingOccurrences(of: #""check":"c → 통과""#, with: #""check":"c → 통과","run":null"#)
        guard let withRun = AibJSON.parse(seen, as: CrossCheck.self), let withNone = AibJSON.parse(none, as: CrossCheck.self),
              let before = AibJSON.parse(verify112, as: CrossCheck.self),
              let r1 = run("2026-12-16T10:00"), let r1Failed = run("2026-12-16T10:00", "fail"), let r2 = run("2026-12-16T10:00", "pass", "9.0"),
              let later = run("2099-01-01T00:00", "fail"), let earlier = run("2000-01-01T00:00"), let sameMinute = run(before.at, "fail") else {
            return result("XC-01c", "stale", failures + ["run decode"], start)
        }
        if withRun.isStale(recordText: same, run: r1) { failures.append("the run it read is stale") }
        if !withRun.isStale(recordText: same, run: r1Failed) || !withRun.isStale(recordText: same, run: r2) { failures.append("another run in the same minute") }
        if withRun.isStale(recordText: same, run: nil) { failures.append("the run record is gone") }
        if !withNone.isStale(recordText: same, run: earlier) || withNone.isStale(recordText: same, run: nil) { failures.append("read without a run") }
        // aib 1.12–1.16.0 did not say: go by the time.
        if !before.isStale(recordText: same, run: sameMinute) { failures.append("an old answer in the run's own minute: the order is unknown") }
        if !before.isStale(recordText: same, run: later) || before.isStale(recordText: same, run: earlier) || before.isStale(recordText: same) { failures.append("old answers by time") }
        return result("XC-01c", "교차 확인 신선도: 판정 뒤 Done·Check가 바뀌었거나, 진행 중에 본 세션이 끝났거나, 확인 명령을 다시 돌렸으면 '다시 필요'", failures, start)
    }

    /// AM-01a: the agent list's model line, and config.toml's top-level model.
    static func modelLabels() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let cases: [(String, String?)] = [
            ("model = \"gpt-a\"   # old\n[profiles.x]\nmodel = \"gpt-b\"\n", "gpt-a"),
            ("model='gpt-c'\n", "gpt-c"),
            ("approval_policy = \"never\"\nmodel=gpt-d # bare\n", "gpt-d"),
            ("model_provider = \"openai\"\nmodel_reasoning_effort = \"high\"\n", nil),
            ("[profiles.x]\nmodel = \"gpt-e\"\n", nil),
            ("model = \"unterminated\n", nil),
        ]
        for (toml, want) in cases where AgentModel.topLevelModel(toml) != want {
            failures.append("toml \(toml.debugDescription) → \(String(describing: AgentModel.topLevelModel(toml)))")
        }
        if AgentModel.label(client: .codex, profile: ProviderProfile(), codexConfigModel: "gpt-a") != "gpt-a (config.toml)" { failures.append("codex config") }
        if AgentModel.label(client: .codex, profile: ProviderProfile(), codexConfigModel: nil) != "기본 모델" { failures.append("codex default") }
        if AgentModel.label(client: .claude, profile: ProviderProfile(model: "opus", effort: "high"), codexConfigModel: nil) != "opus · effort high" {
            failures.append("profile")
        }
        if AgentModel.label(client: .terminal, profile: ProviderProfile(), codexConfigModel: nil) != nil { failures.append("terminal") }
        // An invalid profile passes no flags, so the line must not claim its model.
        if AgentModel.label(client: .claude, profile: ProviderProfile(model: "opus", effort: "xhigh"), codexConfigModel: nil) != "기본 모델" {
            failures.append("invalid profile")
        }
        if AgentModel.label(client: .codex, profile: ProviderProfile(model: "", effort: "high"), codexConfigModel: "gpt-a") != "gpt-a (config.toml) · effort high" {
            failures.append("effort only")
        }
        if !AgentModel.usesCodexConfig(client: .codex, profile: ProviderProfile(model: "", effort: "high"))
            || AgentModel.usesCodexConfig(client: .codex, profile: ProviderProfile(model: "gpt-x", effort: ""))
            || AgentModel.usesCodexConfig(client: .claude, profile: ProviderProfile()) { failures.append("usesCodexConfig") }
        return result("AM-01a", "에이전트 목록 모델 줄: 프로필 > Codex config.toml 최상위 model > 기본 모델", failures, start)
    }

    /// AM-01b: aib 1.12 doctor's models.codex → the install-status line and a
    /// notice only for a model the account lacks; 1.11 JSON still decodes.
    static func doctorModels() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        guard let doctor = AibJSON.parse(doctor112, as: AibDoctor.self) else {
            return result("AM-01b", "doctor models", ["1.12 decode"], start)
        }
        if doctor.models?.codex != AibDoctor.CodexModel(configured: "gpt-6.3-astra", known: false, source: "/h/.codex/config.toml") {
            failures.append("models \(String(describing: doctor.models))")
        }
        let line = AgentModel.statusLine(doctor)
        if line?.ok != false || line?.title != "Codex 모델 gpt-6.3-astra" || line?.detail.contains("/h/.codex/config.toml의 model") != true {
            failures.append("status \(String(describing: line))")
        }
        if AgentModel.notice(doctor)?.title != "Codex 설정 모델을 이 계정에서 쓸 수 없습니다: gpt-6.3-astra" { failures.append("notice") }
        let known = doctor112.replacingOccurrences(of: #""known":false"#, with: #""known":true"#)
        if let ok = AibJSON.parse(known, as: AibDoctor.self) {
            if AgentModel.notice(ok) != nil || AgentModel.statusLine(ok)?.ok != true { failures.append("known true") }
        } else { failures.append("known decode") }
        let unchecked = doctor112.replacingOccurrences(of: #""known":false"#, with: #""known":null"#)
        if let maybe = AibJSON.parse(unchecked, as: AibDoctor.self) {
            if AgentModel.notice(maybe) != nil || AgentModel.statusLine(maybe)?.detail.hasPrefix("확인하지 못함") != true { failures.append("known null") }
        } else { failures.append("null decode") }
        let none = doctor112.replacingOccurrences(of: #""configured":"gpt-6.3-astra","known":false"#, with: #""configured":null,"known":null"#)
        if let unset = AibJSON.parse(none, as: AibDoctor.self), AgentModel.statusLine(unset) != nil { failures.append("unset shows a line") }
        let old = doctor112.replacingOccurrences(of: #","models":{"codex":{"configured":"gpt-6.3-astra","known":false,"source":"/h/.codex/config.toml"}}"#, with: "")
        if let v111 = AibJSON.parse(old, as: AibDoctor.self) {
            if v111.models != nil || AgentModel.statusLine(v111) != nil { failures.append("1.11 has models") }
        } else { failures.append("1.11 decode") }
        return result("AM-01b", "Codex 설정 모델 확인: aib doctor models → 상태 줄·쓸 수 없는 모델만 알림, 1.11 JSON 호환", failures, start)
    }

    /// RC-02a: no_condition from `rules check` / candidates becomes a warning
    /// before adopting; an older aib (no field) adds none.
    static func ruleConditions() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        if let check = AibJSON.parse(rulesCheck112, as: RulesCheck.self) {
            if check.noCondition != true { failures.append("check field") }
        } else { failures.append("check decode") }
        let oldCheck = rulesCheck112.replacingOccurrences(of: #""no_condition":true,"#, with: "")
        if let old = AibJSON.parse(oldCheck, as: RulesCheck.self) {
            if old.noCondition != nil { failures.append("old check field") }
        } else { failures.append("old check decode") }
        let withFlag = WorkingStyleTests.candidates.replacingOccurrences(of: #""over_limit":false}"#, with: #""over_limit":false,"no_condition":false}"#)
        if AibJSON.parse(withFlag, as: RuleCandidates.self)?.candidates.first?.noCondition != false { failures.append("candidate field") }
        if AibJSON.parse(WorkingStyleTests.candidates, as: RuleCandidates.self)?.candidates.first?.noCondition != nil { failures.append("old candidate field") }
        let budget = RuleCandidates.Budget(bytes: 10, max: 32768, over: false)
        let flagged = RuleCandidatesClient.warnings(text: "커밋 메시지는 짧게", sources: [], budget: budget, noCondition: true)
        if flagged != [RuleCandidatesClient.conditionWarning] { failures.append("flagged \(flagged)") }
        if !RuleCandidatesClient.warnings(text: "x", sources: [], budget: budget, noCondition: false).isEmpty { failures.append("false warns") }
        if !RuleCandidatesClient.warnings(text: "x", sources: [], budget: budget).isEmpty { failures.append("nil warns") }
        return result("RC-02a", "규칙 후보: 적용 조건 없음(aib 1.12 no_condition) 경고, 옛 aib는 경고 없음", failures, start)
    }
}

private actor SeenCommands {
    var all: [String] = []
    func add(_ command: String) { all.append(command) }
}
