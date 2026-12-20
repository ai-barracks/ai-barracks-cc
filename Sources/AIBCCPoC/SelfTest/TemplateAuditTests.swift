import Foundation

/// CommandCenter 2.9 with aib 1.13.0 (docs/rfcs/v1.13-template-reach.md in
/// ai-barracks): the template audit, the check command, and a new barrack's
/// candidates. The audit JSON is real aib 1.13.0 output for a barrack made
/// with aib 1.9 (paths shortened).
@MainActor
enum TemplateAuditTests {
    static func run() -> [TestResult] { [audit(), checkField()] }

    static let sample = ###"{"schema":1,"target":"/t/pipeline","name":"pipeline","aib_version":{"barrack":"1.9.0","current":"1.13.0"},"summary":{"total":10,"ok":4,"todo":6,"info":1},"items":[{"id":"template","title":"템플릿 반영","state":"legacy","since":null,"new":false,"why":"프로토콜 블록·빠진 섹션과 키·문서·기본 스킬을 지금 aib에 맞춘다","detail":{"files":[{"action":"update","path":"agent.yaml"}]},"fix":{"kind":"sync","field":null,"command":"aib sync","agent":false}},{"id":"purpose","title":"SOUL 목적","state":"empty","since":"1.9.0","new":false,"why":"에이전트가 시작 때 읽고 요청을 해석하는 기준","detail":{"value":null},"fix":{"kind":"input","field":"soul.purpose","command":null,"agent":true}},{"id":"done_criteria","title":"SOUL 완료 기준","state":"empty","since":"1.9.0","new":false,"why":"세션의 Done을 정하는 기준 — 템플릿 기본 두 줄은 어느 배럭에나 같은 말","detail":{"count":2,"default":true},"fix":{"kind":"input","field":"soul.done_criteria","command":null,"agent":true}},{"id":"check_command","title":"확인 명령","state":"missing","since":"1.13.0","new":true,"why":"Check에 명령을 실제로 돌린 결과를 적게 한다","detail":{"value":"","candidates":[{"command":"npm test","source":"package.json"}]},"fix":{"kind":"input","field":"agent.check","command":null,"agent":true}},{"id":"growth_policy","title":"교정 정책 (GROWTH.md)","state":"ok","since":"1.9.0","new":false,"why":"교정을 바로 규칙으로 쓰지 않고, 두 세션에서 받은 것만 규칙 후보로 올린다","detail":{"policy":"corrections"},"fix":{"kind":"none","field":null,"command":null,"agent":false}},{"id":"skills","title":"기본 스킬","state":"ok","since":"1.11.0","new":true,"why":"고친 기본 스킬은 aib 업데이트가 덮어쓰지 않는다","detail":{"modified":[]},"fix":{"kind":"none","field":null,"command":null,"agent":false}},{"id":"rules_condition","title":"규칙의 적용 조건","state":"legacy","since":"1.12.0","new":true,"why":"언제 따르는지 없는 규칙은 서로 부딪힐 때 판단할 근거가 없다","detail":{"count":1,"lines":[16],"total":1},"fix":{"kind":"agent","field":null,"command":null,"agent":true}},{"id":"rules_size","title":"RULES 크기","state":"ok","since":"1.8.0","new":false,"why":"RULES.md는 매 세션 시작에 전부 읽는다","detail":{"bytes":785,"max":32768,"oldest":[{"line":16,"date":"2026-01-02","from":"written","bytes":48}]},"fix":{"kind":"none","field":null,"command":null,"agent":false}},{"id":"aliases","title":"같은 말 묶음 (wiki/Aliases.md)","state":"ok","since":"1.7.0","new":false,"why":"handoff·rules check·recall이 바꿔 말한 표현도 찾게 한다","detail":{"topics":0,"groups":0},"fix":{"kind":"none","field":null,"command":null,"agent":false}},{"id":"git","title":"Git 저장소","state":"off","since":"1.13.0","new":true,"why":"세션 기록과 규칙 변경이 이력으로 남는다","detail":{"state":"none","toplevel":null,"message":null},"fix":{"kind":"command","field":null,"command":"git -C '/t/pipeline' init","agent":false}},{"id":"done_check","title":"최근 세션의 Done·Check","state":"info","since":"1.8.0","new":false,"why":"작업 방식이 실제로 쓰이는지 — 최근 끝난 세션 10개까지","detail":{"sessions":0,"done":0,"check":0},"fix":{"kind":"none","field":null,"command":null,"agent":false}}],"request":"이 배럭의 템플릿 점검(`aib barracks audit`)에서 사람이 정해야 할 빈 곳이 나왔습니다. 항목마다 이 폴더의 파일을 읽고 안을 만들어 보여 주세요. 파일은 아직 고치지 말고, 제가 고른 안만 반영하세요.\n1. SOUL.md `## Purpose`가 비어 있습니다 — 이 배럭이 무엇을 위해 있는지 한 줄 안 두 개. README·문서·코드에서 찾은 근거를 함께 적어 주세요.\n2. SOUL.md `## Done Criteria`가 템플릿 기본 그대로입니다 — 이 배럭의 작업이 끝났다고 할 기준 2–4개. 확인할 수 있게 구체적으로(숫자·명령·화면).\n3. agent.yaml `check:`(확인 명령)가 없습니다 — 이 배럭의 작업이 맞는지 보는 명령 하나. 폴더에서 찾은 후보: npm test (package.json). 돌려 볼 수 있으면 걸린 시간과 결과도 알려 주세요.\n4. RULES.md에 언제 따르는지가 안 보이는 규칙이 1개 있습니다 (RULES.md:16) — 규칙마다 \"…할 때\"처럼 조건을 붙인 문장 안. 조건을 붙일 수 없는 규칙은 그대로 두자고 적어 주세요."}"###

    /// TA-01a: the audit decodes; open items come newest-feature first and go
    /// to the screen that fixes them; the 정비 queue gets one item; an old aib
    /// is told apart from a failure.
    static func audit() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let noisy = "\u{1B}[0;33m[WARN]\u{1B}[0m aib 1.13.1 is available\n" + sample + "\n"
        guard case let .success(a) = BarrackAuditClient.classify(output: noisy, status: 0) else {
            return .make("TA-01a", "템플릿 점검 해석", status: .fail, cause: .app, evidence: ["failures": "decode"], startedAt: start)
        }
        if a.aibVersion != BarrackAudit.Version(barrack: "1.9.0", current: "1.13.0") || a.summary != BarrackAudit.Summary(total: 10, ok: 4, todo: 6, info: 1)
            || a.headline != "템플릿 활용 4/10" || a.items.count != 11 { failures.append("header \(a.summary) \(a.items.count)") }
        // New features (check, rules condition, git) before the older gaps, each group in aib's order.
        if a.todo.map(\.id) != ["check_command", "rules_condition", "git", "template", "purpose", "done_criteria"] {
            failures.append("todo order \(a.todo.map(\.id))")
        }
        if a.info.map(\.id) != ["done_check"] { failures.append("info \(a.info.map(\.id))") }
        let routes = Dictionary(uniqueKeysWithValues: a.items.map { ($0.id, $0.route) })
        let expected: [String: BarrackAuditRoute] = ["template": .sync, "purpose": .soul, "done_criteria": .soul, "check_command": .agentYaml,
                                                     "growth_policy": .none, "skills": .none, "rules_condition": .agent, "rules_size": .none,
                                                     "aliases": .none, "git": .gitInit, "done_check": .none]
        if routes != expected { failures.append("routes \(routes)") }
        let item = { (id: String) in a.items.first { $0.id == id } }
        if item("check_command")?.detailText != "후보: npm test (package.json)" { failures.append("check detail \(String(describing: item("check_command")?.detailText))") }
        if item("done_criteria")?.detailText != "템플릿 기본 그대로" || item("template")?.detailText != "update agent.yaml"
            || item("rules_condition")?.detailText != "1개 — RULES.md:16" || item("done_check")?.detailText != "끝난 세션 0개 중 Done 0 · Check 결과 0" {
            failures.append("details")
        }
        if item("purpose")?.stateLabel != "비어 있음" || item("check_command")?.stateLabel != "없음" || item("git")?.stateLabel != "꺼짐" {
            failures.append("state labels")
        }
        if a.request?.hasPrefix("이 배럭의 템플릿 점검") != true || a.request?.contains("npm test (package.json)") != true
            || a.request?.contains("4. RULES.md") != true || a.request?.contains("Git") == true { failures.append("request") }
        if let m = a.maintenanceItem {
            if m.kind != .audit || m.count != 6 || m.command != "aib barracks audit ." || m.details.first != "확인 명령 — 없음 (aib 1.13.0에서 생김)"
                || m.details.contains(where: { $0.hasPrefix("SOUL 목적") && $0.contains("생김") }) { failures.append("maintenance \(m.details)") }
        } else { failures.append("no maintenance item") }
        // A fully used barrack: nothing to do, no queue item, no request.
        let clean = #"{"schema":1,"target":"/t/b","name":"b","aib_version":{"barrack":"1.13.0","current":"1.13.0"},"summary":{"total":1,"ok":1,"todo":0,"info":0},"items":[{"id":"purpose","title":"SOUL 목적","state":"ok","since":"1.9.0","new":false,"why":"w","detail":{"value":"p"},"fix":{"kind":"input","field":"soul.purpose","command":null,"agent":true}}],"request":null}"#
        if case let .success(c) = BarrackAuditClient.classify(output: clean, status: 0) {
            if !c.todo.isEmpty || c.maintenanceItem != nil || c.request != nil { failures.append("clean") }
        } else { failures.append("clean decode") }
        // aib 1.12 lists the barracks for an unknown subcommand (status 0, no JSON) or prints usage; anything else is a failure.
        if BarrackAuditClient.classify(output: "pipeline  /t/pipeline\n", status: 0) != .failure(.unsupported)
            || BarrackAuditClient.classify(output: "[ERR] Usage: aib barracks <add|list|remove|route|refresh|gc [--dry-run]>", status: 1) != .failure(.unsupported)
            || BarrackAuditClient.classify(output: "[ERR] Not a barrack (no agent.yaml): /x", status: 1) != .failure(.failed("[ERR] Not a barrack (no agent.yaml): /x"))
            || BarrackAuditClient.classify(output: "", status: 2) != .failure(.failed("종료 코드 2")) {
            failures.append("classify")
        }
        if !BarrackAuditClient.Failure.unsupported.message.contains("1.13.0") { failures.append("unsupported message") }
        if BarrackAuditClient.command != "AIB_NO_UPDATE_CHECK=1 AIB_NO_PROMPT=1 aib 'barracks' 'audit' '.' '--json'" { failures.append("command \(BarrackAuditClient.command)") }
        let sync = BarrackAuditClient.paneCommand(.sync) ?? ""
        let growth = BarrackAuditClient.paneCommand(.growthPolicy) ?? ""
        if !sync.contains("aib sync --dry-run .") || !growth.contains("--growth-policy") || BarrackAuditClient.paneCommand(.soul) != nil {
            failures.append("pane commands")
        }
        if BarrackAuditRoute.none.buttonTitle != nil || BarrackAuditRoute.agentYaml.buttonTitle != "agent.yaml 편집" { failures.append("button titles") }
        return .make("TA-01a", "템플릿 점검(aib 1.13 JSON): 새 기능 먼저 · 항목별 고치는 화면 · 정비 항목 한 줄씩 · 에이전트 요청 · 옛 aib 판별",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// TA-01b: agent.yaml `check:` in the form (missing key on an old barrack,
    /// comment kept), the SOUL Done Criteria hint comment, the new barrack's
    /// `--check` and candidates.
    static func checkField() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let yaml = "name: b1\napproval: risky  # 실행 전 승인\ncheck: \"\"  # 확인 명령 — 예: tests/run.sh\naib_version: \"1.13.0\"\n"
        var config = AgentYamlDocument.parse(yaml)
        if config.check != "" || AgentYamlDocument.otherKeys(yaml).contains("check") || AgentYamlDocument.blocked(yaml).contains(where: { $0.field == .check }) {
            failures.append("parse empty check")
        }
        config.check = "npm test"
        if let out = try? AgentYamlDocument.patch(yaml, to: config).get() {
            if AgentYamlDocument.parse(out).check != "npm test" || !out.contains("check: \"npm test\" # 확인 명령") || !out.contains("approval: risky  #") {
                failures.append("patch \(out)")
            }
        } else { failures.append("patch failed") }
        if AgentYamlDocument.parse("check: \"bash -c \\\"make test\\\"\"  # c\n").check != "bash -c \"make test\"" { failures.append("escaped quotes") }
        // An aib 1.12 barrack has no key: the form says sync adds it; the other fields still save.
        let old = "name: b1\napproval: risky\n"
        let blocked = AgentYamlDocument.blocked(old)
        if !blocked.contains(where: { $0.field == .check && $0.reason == .keyNotFound }) { failures.append("old barrack check key") }
        // SOUL 1.13: the hint comment is not a criterion, and survives an edit.
        let soul = WorkingStyleTests.soul19.replacingOccurrences(of: "## Done Criteria\n", with: "## Done Criteria\n<!-- 확인할 수 있게 구체적으로 — 숫자·명령·화면 (예: p95 200ms 이하, tests/run.sh 통과) -->\n")
        var data = SoulDocument.parse(soul)
        if !soul.contains("<!-- 확인할") || data.doneCriteria.count != 2 || data.doneCriteria.contains(where: { $0.contains("<!--") }) {
            failures.append("soul hint parse \(data.doneCriteria)")
        }
        data.doneCriteria = ["tests/run.sh 통과", "p95 200ms 이하"]
        if let out = try? SoulDocument.patch(soul, to: data).get() {
            if SoulDocument.parse(out).doneCriteria != data.doneCriteria || !out.contains("<!-- 확인할 수 있게 구체적으로") { failures.append("soul hint kept") }
        } else { failures.append("soul patch") }
        // New barrack: --check goes before --no-git; the preview carries the candidates.
        let options = InitOptions(purpose: "p", approval: .all, git: false, check: " npm test ")
        if options.arguments != ["--purpose", "p", "--approval", "all", "--claude-memory", "keep", "--check", "npm test", "--no-git"] {
            failures.append("arguments \(options.arguments)")
        }
        if InitOptions(check: "  ").arguments.contains("--check") { failures.append("blank check") }
        let preview = String(WorkingStyleTests.initPreview.dropLast())
            .replacingOccurrences(of: #""approval":"all"}"#, with: #""approval":"all","check":"npm test"}"#)
            + #","detected":{"check_candidates":[{"command":"npm test","source":"package.json"},{"command":"make test","source":"Makefile"}]}}"#
        if let p = AibJSON.parse(preview, as: AibPreview.self) {
            if p.agent.check != "npm test" || p.detected?.checkCandidates.map(\.command) != ["npm test", "make test"] { failures.append("preview check") }
        } else { failures.append("preview decode") }
        if let p = AibJSON.parse(WorkingStyleTests.initPreview, as: AibPreview.self) {
            if p.agent.check != nil || p.detected != nil { failures.append("1.12 preview has no check") }
        } else { failures.append("1.12 preview decode") }
        return .make("TA-01b", "확인 명령: agent.yaml check 폼(주석 보존, 옛 배럭은 키 없음) · SOUL 완료 기준 힌트 주석 보존 · 새 배럭 --check·후보",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }
}
