import Foundation

/// CommandCenter 2.6 with aib 1.9.0 (docs/rfcs in ai-barracks: v1.9
/// working style). The JSON below is real aib 1.9.0 output (paths shortened):
/// the app reads aib's results and never assembles the barrack itself.
@MainActor
enum WorkingStyleTests {
    static func run() -> [TestResult] { [setupJSON(), ruleCandidates(), approval(), documents(), corrections(), doneCheck()] }

    static let initPreview = ###"{"schema":1,"kind":"init","target":"/t/b1","barrack_exists":false,"files":[{"action":"create","path":".claude/settings.json"},{"action":"create","path":"SOUL.md"},{"action":"create","path":"agent.yaml"}],"summary":{"create":3,"update":0,"keep":0},"soul":{"done_criteria":["쿼리 결과를 확인했다"],"purpose":"데이터 파이프라인 운영"},"agent":{"description":"데이터 파이프라인 운영","approval":"all"},"claude_settings":{"permissions":{"defaultMode":"plan"},"autoMemoryEnabled":false},"claude_settings_changed":true,"growth_policy":{"current":"corrections","after":"corrections","update_available":false},"prompt_preview":{"policy_line":"[AIB POLICY] 실행 전 승인: 모든 실행 요청 (agent.yaml approval: all)","protocol":"## 새 작업을 받을 때\n1. …"}}"###
    static let syncPreview = #"{"schema":1,"kind":"sync","target":"/t/old","barrack_exists":true,"files":[{"action":"update","path":"CLAUDE.md"},{"action":"keep","path":"GROWTH.md"},{"action":"create","path":"docs/growth-protocol.md"}],"summary":{"create":1,"update":1,"keep":1},"soul":{"done_criteria":[],"purpose":null},"agent":{"description":"","approval":"risky"},"claude_settings":null,"claude_settings_changed":false,"growth_policy":{"current":"legacy","after":"legacy","update_available":true},"prompt_preview":{"policy_line":"[AIB POLICY] 실행 전 승인: 위험한 작업만","protocol":""}}"#
    static let added = #"{"schema":1,"path":"/t/b1","name":"b1","registered":true,"files_changed":0,"purpose":{"value":"데이터 파이프라인 운영","source":"SOUL.md"},"done_criteria":["쿼리 결과를 확인했다"],"approval":{"value":"all","source":"agent.yaml"},"description":"데이터 파이프라인 운영","aib_version":"1.9.0","growth_policy":"corrections"}"#
    static let defaults = #"{"schema":1,"approval":"risky","recall":"off","claude_memory":"keep","file":"/h/.aib/defaults.json","saved":false}"#
    static let doctor = #"{"schema":1,"aib":{"version":"1.9.0","path":"/usr/local/bin/aib"},"jq":"/usr/bin/jq","clients":{"claude":{"path":"/c","version":"2.1.0"},"codex":null},"hooks":{"claude":true,"codex":false,"codex_trust":"unknown — trust once in Codex: /hooks"},"claude_auto_memory":{"enabled":true,"source":"default","barrack":false,"memory_md":"/h/.claude/projects/-h/memory/MEMORY.md","loaded_bytes":0},"codex_memories":{"enabled":false,"source":"default"}}"#
    static let candidates = #"{"candidates":[{"action":"테스트를 먼저 돌리고 결과를 확인한다","condition":"커밋할 때","conflicts_with":[],"id":"c80089e24","kind":"repeat","rule":"커밋할 때: 테스트를 먼저 돌리고 결과를 확인한다","sessions":2,"similar_rules":[],"similarity":1,"sources":[{"client":"Claude","date":"2026-12-10","key":"claude-20261210-0900:67a27a7cb905","line":10,"path":"sessions/claude-20261210-0900.md","sid":"claude-20261210-0900","text":"조건: 커밋할 때 / 행동: 테스트를 먼저 돌리고 결과를 확인한다"},{"client":"Codex","date":"2026-12-12","key":"codex-20261212-1400:67a27a7cb905","line":10,"path":"sessions/codex-20261212-1400.md","sid":"codex-20261212-1400","text":"조건: 커밋할 때 / 행동: 테스트를 먼저 돌리고 결과를 확인한다"}],"bytes":67,"over_limit":false}],"min":0.4,"scanned":{"corrections":2,"open":2,"sessions":2,"with_corrections":2},"schema":1,"rules_budget":{"bytes":736,"max":32768,"over":false,"oldest":[]}}"#
    static let adopted = #"{"schema":1,"action":"adopt","id":"c80089e24","line":"- [2026-12-14] 커밋 전: 테스트를 돌리고 결과를 확인한다 — source: claude-20261210-0900, codex-20261212-1400","similar":[],"rules_bytes":863}"#

    /// BS-01a: every setup JSON decodes; init options become aib's flags; an
    /// update notice before the JSON (stderr merged in) is skipped.
    static func setupJSON() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let noisy = "\u{1B}[0;33m[WARN]\u{1B}[0m aib 1.9.1 is available\n" + initPreview + "\n"
        if let p = AibJSON.parse(noisy, as: AibPreview.self) {
            if p.agent.approval != .all || p.soul.purpose != "데이터 파이프라인 운영" || p.soul.doneCriteria.count != 1
                || !p.claudeSettingsChanged || p.changes.count != 3 || p.barrackExists || p.git != nil { failures.append("init preview values") }
        } else { failures.append("init preview decode") }
        // aib 1.13: what init does about git (issue #1); a sync preview has "git": null.
        let gitPreview = { (git: String) in String(initPreview.dropLast()) + #","git":"# + git + "}" }
        let existing = AibJSON.parse(gitPreview(#"{"state":"existing","toplevel":"/repo","message":null}"#), as: AibPreview.self)?.git
        if existing?.toplevel != "/repo" || existing?.summary.text.contains("/repo") != true || existing?.summary.warning != false {
            failures.append("git existing \(String(describing: existing))")
        }
        let unknown = AibJSON.parse(gitPreview(#"{"state":"unknown","toplevel":null,"message":"fatal: detected dubious ownership"}"#),
                                    as: AibPreview.self)?.git
        if unknown?.summary.warning != true || unknown?.summary.text.contains("dubious") != true { failures.append("git unknown") }
        if AibJSON.parse(String(syncPreview.dropLast()) + #","git":null}"#, as: AibPreview.self).map({ $0.git == nil }) != true {
            failures.append("sync git null")
        }
        if let s = AibJSON.parse(syncPreview, as: AibPreview.self) {
            if s.changes.map(\.path) != ["CLAUDE.md", "docs/growth-protocol.md"] || !s.growthPolicy.updateAvailable || s.soul.purpose != nil {
                failures.append("sync preview values")
            }
            if BarrackSyncModel.describe(s) != "생성 1 · 갱신 1 · 유지 1\nupdate  CLAUDE.md\ncreate  docs/growth-protocol.md" { failures.append("describe") }
        } else { failures.append("sync preview decode") }
        if let a = AibJSON.parse(added, as: BarrackAddResult.self) {
            if !a.registered || a.filesChanged != 0 || a.approval.value != .all || a.purpose.source != "SOUL.md" { failures.append("add values") }
        } else { failures.append("add decode") }
        if AibJSON.parse(defaults, as: AibDefaults.self)?.claudeMemory != "keep" { failures.append("defaults") }
        let unversioned = #"{"approval":"risky","recall":"off","claude_memory":"keep","file":"/f","saved":false}"#
        if AibJSON.parse(unversioned, as: AibDefaults.self) != nil { failures.append("JSON without schema accepted") }
        if let d = AibJSON.parse(doctor, as: AibDoctor.self) {
            if d.clients.codex != nil || d.clients.claude?.version != "2.1.0" || !d.claudeAutoMemory.enabled || d.recall != nil {
                failures.append("doctor values")
            }
        } else { failures.append("doctor decode") }
        let doctor110 = doctor.dropLast() + #","recall":{"enabled":true,"source":"defaults"}}"#
        if AibJSON.parse(String(doctor110), as: AibDoctor.self)?.recall != AibDoctor.Recall(enabled: true, source: "defaults") {
            failures.append("doctor 1.10 recall")
        }
        let options = InitOptions(purpose: " p ", done: ["a", " ", "b"], approval: .all, claudeMemory: "off")
        if options.arguments != ["--purpose", "p", "--done", "a", "--done", "b", "--approval", "all", "--claude-memory", "off"] {
            failures.append("arguments \(options.arguments)")
        }
        if InitOptions(git: false).arguments.last != "--no-git" || InitOptions().arguments.contains("--no-git") {
            failures.append("--no-git")
        }
        let command = AibSetup.initCommand(path: "/x y/it's", options: InitOptions(), dryRun: true)
        if command != "AIB_NO_UPDATE_CHECK=1 AIB_NO_PROMPT=1 aib 'init' '/x y/it'\\''s' '--approval' 'risky' '--claude-memory' 'keep' '--dry-run' '--json'" {
            failures.append("init command \(command)")
        }
        if AibSetup.syncCommand(dryRun: false, growthPolicy: true) != "AIB_NO_UPDATE_CHECK=1 AIB_NO_PROMPT=1 aib 'sync' '--growth-policy' '.'" {
            failures.append("sync command")
        }
        let old = BarrackAdmin.Failure(output: "\u{1B}[0;31m[ERR]\u{1B}[0m Unknown option: --purpose", status: 1)
        if !old.isOldAib || BarrackAdmin.Failure(output: "Not a folder: /x", status: 1).message != "Not a folder: /x" { failures.append("failure text") }
        return .make("BS-01a", "배럭 설정(aib 1.9.0 JSON): init·sync 미리보기(1.13 git 포함), barracks add, defaults, doctor(1.10 recall 포함) 해석 · init 옵션 → 플래그(--no-git) · 옛 aib 판별",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// RC-01a: candidates decode; the Learned line is aib's byte for byte;
    /// the size warnings; the 정비 item.
    static func ruleCandidates() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        guard let found = AibJSON.parse(candidates, as: RuleCandidates.self), let first = found.candidates.first else {
            return .make("RC-01a", "규칙 후보 해석", status: .fail, cause: .app, evidence: ["failures": "decode"], startedAt: start)
        }
        if first.kind != .repeat || first.sources.count != 2 || found.rulesBudget.max != 32768 || found.scanned.withCorrections != 2 {
            failures.append("values")
        }
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 12)) ?? Date()
        let line = RuleCandidatesClient.learnedLine("커밋 전: 테스트를 돌리고 결과를 확인한다", sources: first.sources, date: day)
        if line != AibJSON.parse(adopted, as: RuleAdopted.self)?.line { failures.append("learned line \(line)") }
        if !RuleCandidatesClient.warnings(text: "짧은 규칙", sources: first.sources, budget: found.rulesBudget).isEmpty { failures.append("no warning") }
        let long = String(repeating: "가", count: 201)  // 603 bytes
        if RuleCandidatesClient.warnings(text: long, sources: first.sources, budget: found.rulesBudget).count != 1 { failures.append("600B warning") }
        let full = RuleCandidates.Budget(bytes: 32_700, max: 32_768, over: false)
        if RuleCandidatesClient.warnings(text: "짧은 규칙", sources: first.sources, budget: full).count != 1 { failures.append("ceiling warning") }
        if RuleCandidatesClient.adoptCommand(id: "c1", text: "a 'b'") != "AIB_NO_UPDATE_CHECK=1 AIB_NO_PROMPT=1 aib 'rules' 'adopt' 'c1' '--text' 'a '\\''b'\\''' '--json'" {
            failures.append("adopt command")
        }
        let items = MaintenanceScanner.parse(verify: "", clean: "", gc: "", lint: "", skills: "[OK] x", cliVersion: "aib v1.9.0",
                                             barrackVersion: "{{AIB_VERSION}}", path: "/b", growthMissing: true, candidates: candidates)
        if items.map(\.kind) != [.protocolFiles, .ruleCandidates] || items.first?.count != 2 { failures.append("maintenance \(items.map(\.kind))") }
        return .make("RC-01a", "규칙 후보: aib JSON 해석 · 채택 줄 = aib · 600B·RULES 상한 경고 · 정비 항목(규칙 후보·프로토콜 파일 빠짐)",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// AP-01a: agent.yaml approval read like aib; Codex asked once per barrack.
    static func approval() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let cases: [(String, Approval)] = [("approval: all\n", .all), ("approval: \"all\"  # x\n", .all), ("approval: risky\n", .risky),
                                           ("approval:all\n", .all), ("approval: allow\n", .risky), ("name: x\n", .risky),
                                           (" approval: all\n", .risky), ("approval: 'all'\n", .all)]
        for (yaml, want) in cases where Approval.parse(yaml: yaml) != want { failures.append("parse \(yaml.debugDescription)") }
        let suite = "aibcc-guidance-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        if CodexGuidance.acknowledged("/b", defaults: defaults) { failures.append("acknowledged before") }
        CodexGuidance.acknowledge("/b", defaults: defaults)
        CodexGuidance.acknowledge("/b", defaults: defaults)
        if !CodexGuidance.acknowledged("/b", defaults: defaults) || CodexGuidance.acknowledged("/c", defaults: defaults)
            || defaults.stringArray(forKey: CodexGuidance.key) != ["/b"] { failures.append("acknowledge once per barrack") }
        if !AgentLauncher.launchHelp(.claude, skipPermissions: false, approval: .all).contains("plan mode")
            || !AgentLauncher.launchHelp(.codex, skipPermissions: false, approval: .all).contains("안내만")
            || AgentLauncher.launchHelp(.claude, skipPermissions: true, approval: .risky) != "aib start claude --skip-permissions" {
            failures.append("launch help")
        }
        return .make("AP-01a", "실행 전 승인: agent.yaml approval 읽기 = aib · Codex 안내 확인은 배럭마다 한 번 · 시작 버튼 설명",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// aib 1.9.0 templates/SOUL.md after init (name substituted).
    static let soul19 = [
        "<!-- AIB:OWNERSHIP — [USER-OWNED] 사용자가 에이전트의 정체성을 정의하는 파일. 에이전트는 읽기만 하고, 변경 제안은 sessions/{id}.md에 기록합니다. -->",
        "<!-- AIB:SOUL:v1 — 이 구조를 유지하세요. 내용은 자유롭게 수정 가능합니다. -->", "# Agent Identity", "",
        "## Name", "b1 Assistant", "", "## Purpose", "(미정 — 이 배럭이 무엇을 위해 있는지 한 줄로 적으세요)", "",
        "## Expertise", "- General software engineering", "",
        "## Personality", "- 간결하고 정확한 답변", "- 기술 용어는 원문 유지, 설명은 한국어", "",
        "## Core Values", "- 정확성: 불확실하면 명시적으로 표시", "- 효율성: 최소한의 토큰으로 최대 가치", "- 안전성: 파괴적 작업 전 확인", "",
        "## Constraints", "- 비밀정보(API 키, 비밀번호) 출력 금지", "- 확인 없이 파괴적 명령 실행 금지", "",
        "## Done Criteria", "- 요청한 결과가 실제로 동작하는지 확인했다 (테스트·실행·화면 중 하나)", "- 확인하지 못한 부분은 숨기지 않고 적었다", "",
        "<!-- AIB:SOUL:END -->",
    ].joined(separator: "\n")

    /// DC-02a: SOUL Purpose / Done Criteria and agent.yaml approval in the forms.
    static func documents() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let soul = SoulDocument.parse(soul19)
        if soul.purpose != "" || soul.doneCriteria.count != 2 { failures.append("placeholder / done parse") }
        if !SoulDocument.blocked(soul19).isEmpty { failures.append("blocked \(SoulDocument.blocked(soul19))") }
        var next = soul
        next.purpose = "데이터 파이프라인 운영"
        next.doneCriteria = ["쿼리 결과를 확인했다"]
        if let out = try? SoulDocument.patch(soul19, to: next).get() {
            let back = SoulDocument.parse(out)
            if back.purpose != next.purpose || back.doneCriteria != next.doneCriteria || out.contains("(미정") || !out.contains("<!-- AIB:SOUL:END -->") {
                failures.append("soul round trip")
            }
        } else { failures.append("soul patch") }
        let old = SoulDocument.blocked(DocumentSuite.richSoul)
        if Set(old.map(\.field)) != [.purpose, .doneCriteria] || !old.allSatisfy({ $0.reason == .sectionNotFound }) { failures.append("old SOUL") }
        let yaml = "name: b1\ndescription: \"x\"\napproval: risky  # 실행 전 승인\naib_version: \"1.9.0\"\n"
        var config = AgentYamlDocument.parse(yaml)
        if config.approval != "risky" || AgentYamlDocument.otherKeys(yaml).contains("approval") { failures.append("yaml parse") }
        config.approval = "all"
        // The scalar line is rendered again: its comment is kept, its spacing becomes one space.
        if (try? AgentYamlDocument.patch(yaml, to: config).get()) != "name: b1\ndescription: \"x\"\napproval: all # 실행 전 승인\naib_version: \"1.9.0\"\n" {
            failures.append("yaml patch keeps the comment")
        }
        let missing = AgentYamlDocument.blocked("name: b1\n")
        if !missing.contains(where: { $0.field == .approval && $0.reason == .keyNotFound }) { failures.append("missing approval key") }
        return .make("DC-02a", "SOUL Purpose·Done Criteria(템플릿 자리표시는 빈 값, 옛 SOUL은 섹션 없음으로 구분) · agent.yaml approval 폼 편집(주석 보존)",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// HS-05a: History shows `## Corrections` without its format comments.
    static func corrections() -> TestResult {
        let start = ContinuousClock.now
        let text = """
        # Session: claude-1
        - **Status**: completed

        ## Decisions
        - d

        ## Corrections
        <!-- 사용자의 교정. 원문이 아니라 요지. 같은 취지 2회면 규칙 제안 -->
        <!-- Format: - [HH:MM] 조건: <언제> / 행동: <무엇을 하라·하지 말라> (→ 이번 조치) -->
        - [10:00] 조건: 커밋할 때 / 행동: 테스트를 먼저 돌린다 (→ 테스트 실행)

        ## Retries
        - r
        """
        let got = SessionRecords.section("Corrections", in: text)
        let pass = got == ["[10:00] 조건: 커밋할 때 / 행동: 테스트를 먼저 돌린다 (→ 테스트 실행)"]
        return .make("HS-05a", "기록: Corrections(교정 요지) 섹션 — 서식 주석 제외", status: pass ? .pass : .fail, cause: .app,
                     evidence: ["got": got.joined(separator: " | ")], startedAt: start)
    }

    /// HS-06a: Done·Check chips read the header as aib's end check does —
    /// header only, the field once, the result after the last "→".
    static func doneCheck() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        func header(_ done: String, _ check: String, after: String = "") -> String {
            "# Session: claude-1\n- **Task**: t\n- **Done**: \(done)\n\(check)\n\n## Log\n- [10:00] x\n\(after)"
        }
        func expect(_ name: String, _ text: String, done: String?, method: String?, result: DoneCheck.Result?, evidence: String?) {
            var got = DoneCheck.read(text)
            got.raw = nil  // the whole value (aib 1.14 compares it); CR-01a checks it
            let want = DoneCheck(done: done, method: method, result: result, evidence: evidence)
            if got != want { failures.append("\(name): \(got)") }
        }
        let template = header("(pending)", "- **Check**: (pending)")
        if !DoneCheck.read(template).isEmpty { failures.append("template not empty") }
        expect("pass", header("테스트 통과", "- **Check**: swift test → 통과 (12/12)"),
               done: "테스트 통과", method: "swift test", result: .passed, evidence: "(12/12)")
        expect("arrow in method", header("d", "- **Check**: a → b 비교 → 실패: 한 건 다름"),
               done: "d", method: "a → b 비교", result: .failed, evidence: "한 건 다름")
        expect("skipped", header("d", "- **Check:** 문서 → 생략: 문서만 바꿈"),
               done: "d", method: "문서", result: .skipped, evidence: "문서만 바꿈")
        expect("not run", header("d", "- **Check**: 수동 확인 → 미실시"),
               done: "d", method: "수동 확인", result: .notRun, evidence: nil)
        expect("other", header("d", "- **Check**: 눈으로 → 부분 확인"),
               done: "d", method: "눈으로", result: .other("부분 확인"), evidence: nil)
        expect("pending result", header("d", "- **Check**: 빌드 → (pending)"),
               done: "d", method: "빌드", result: nil, evidence: nil)
        expect("method only", header("d", "- **Check**: 빌드"),
               done: "d", method: "빌드", result: nil, evidence: nil)
        expect("twice is ambiguous", header("d", "- **Check**: a → 통과\n- **Check**: b → 실패"),
               done: "d", method: nil, result: nil, evidence: nil)
        expect("log line is not the field", header("d", "", after: "- **Check**: x → 통과\n"),
               done: "d", method: nil, result: nil, evidence: nil)
        expect("fenced example is not the field", header("d", "```\n- **Check**: x → 통과\n```"),
               done: "d", method: nil, result: nil, evidence: nil)
        let open = DoneCheck(done: "d", method: "빌드", result: nil, evidence: nil)
        if open.label(ended: false) != "Check 전" || open.tone(ended: false) != .pending { failures.append("running label") }
        if open.label(ended: true) != "Check 없음" || open.tone(ended: true) != .attention { failures.append("ended label") }
        let passed = DoneCheck(done: nil, method: nil, result: .passed, evidence: nil)
        if passed.label(ended: true) != "Check 통과" || passed.tone(ended: true) != .passed { failures.append("passed label") }
        return .make("HS-06a", "기록·에이전트 목록: Done·Check 칩 = aib 종료 검사 읽기(머리말만, 한 번, 마지막 → 뒤)",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }
}
