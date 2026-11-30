import Foundation

/// History › Continue through `aib handoff` (aib 1.7.0): reading aib's JSON
/// out of merged login-shell output, telling an old aib from a failure,
/// quoting, and what the sheet passes back. No aib is run here.
@MainActor
struct HandoffSuite {
    static let preview = #"""
    {"default_picks":["wiki/topics/remote.md:8","RULES.md:2"],"estimate":{"current_bytes":3000,"handoff_bytes":900},"groups":[{"items":[{"date":"2026-11-30","hash":"aa","id":"wiki/topics/remote.md:8","kind":"wiki","path":"wiki/topics/remote.md","line":8,"matched":["rc"],"render_bytes":120,"score":19.4,"text":"[2026-11-30] 로그인 대기 tmux"},{"date":"2026-11-13","hash":"bb","id":"wiki/topics/remote.md:7","kind":"wiki","path":"wiki/topics/remote.md","line":7,"matched":["재단절"],"render_bytes":90,"score":18.2,"text":"native CLI에서 tmux resume"}],"path":"wiki/topics/remote.md","score":19.4,"topic":"Remote Workflow"},{"items":[{"date":"2026-11-13","hash":"cc","id":"RULES.md:2","kind":"rules","path":"RULES.md","line":2,"matched":["remote control"],"render_bytes":100,"score":10,"text":"Remote Control 규칙"}],"path":"RULES.md","score":10,"topic":"Rules"}],"preview_id":"20261130-110320-69843-594edf62","query":"리모트 세션이 또 끊겼다","query_expanded":["리모트"],"schema":1,"source":{"bytes":3000,"id":"claude-20261130-053224-7ead99d0","path":"sessions/claude-20261130-053224-7ead99d0.md"},"summary":{"blockers":["RC URL 미발급"],"decisions":[],"log":["a","b"],"retries":[],"task":"리모트 세션 끊김 대응"},"summary_bytes":300}
    """#

    func run() -> [TestResult] {
        [parsing(), classification(), commands(), addPaths()]
    }

    private func check(_ id: String, _ title: String, _ failures: [String], _ start: ContinuousClock.Instant) -> TestResult {
        .make(id, title, status: failures.isEmpty ? .pass : .fail, cause: .app,
              evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    private func parsing() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let noisy = "aib 1.7.1 is out (installed: 1.7.0) — aib update\n" + Self.preview + "\n[WARN] something\n"
        if let p = HandoffClient.parse(noisy, as: HandoffPreview.self) {
            if p.groups[0].items[1].date != "2026-11-13" { failures.append("item date") }
            if p.defaultPicks != ["wiki/topics/remote.md:8", "RULES.md:2"] { failures.append("default picks from aib") }
            if p.estimate.handoffBytes != 900 || p.groups[0].items[0].renderBytes != 120 { failures.append("snake_case keys") }
            if p.previewID != "20261130-110320-69843-594edf62" { failures.append("preview id") }
        } else { failures.append("noisy output not parsed") }
        if HandoffClient.parse("no json here\n{not json}", as: HandoffPreview.self) != nil { failures.append("garbage parsed") }
        let two = Self.preview.replacingOccurrences(of: "\"schema\":1", with: "\"schema\":2")
        if HandoffClient.parse(two, as: HandoffPreview.self) != nil { failures.append("schema 2 accepted") }
        return check("HO-01", "aib handoff JSON = 합친 출력의 마지막 schema 1 줄(알림·경고 줄 무시), snake_case 키", failures, start)
    }

    private func classification() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        func kind(_ out: String, _ status: Int32) -> Result<HandoffPreview, HandoffError> {
            HandoffClient.classify(output: out, status: status, as: HandoffPreview.self)
        }
        if case .success = kind("notice\n" + Self.preview, 0) {} else { failures.append("success") }
        if kind("[ERR]  Unknown command: handoff\nRun 'aib --help' for usage", 1) != .failure(.unsupported) { failures.append("old aib") }
        let two = Self.preview.replacingOccurrences(of: "\"schema\":1", with: "\"schema\":2")
        if kind(two, 0) != .failure(.unsupported) { failures.append("schema 2 → fallback (HO-08)") }
        if kind("[ERR]  handoff: stale_preview — …", 2) != .failure(.stale) { failures.append("stale") }
        if kind("[ERR]  handoff: session not found: sessions/x.md\n", 1) != .failure(.failed("[ERR]  handoff: session not found: sessions/x.md")) {
            failures.append("failure message")
        }
        if kind("", AppConstants.ChildProcess.unknownStatus) != .failure(.failed("시간 초과")) { failures.append("timeout (HO-07)") }
        if case .failure(.failed) = kind(Self.preview, 3) {} else { failures.append("exit 3 must be .failed") }
        if case .failure(.failed) = kind("[ERR]  handoff: --add: no such file: wiki/stale_preview.md", 1) {} else {
            failures.append("a path containing stale_preview is not stale")
        }
        return check("HO-02", "판정 순서: 정상 JSON → 옛 aib·새 schema(폴백) → stale(exit 2) → 실패·시간 초과", failures, start)
    }

    private func commands() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let preview = HandoffClient.previewCommand(sessionID: "claude-1", query: "리모트 'RC' \"끊김\"\n둘째")
        if preview != "AIB_NO_UPDATE_CHECK=1 aib handoff 'claude-1' --json --query '리모트 '\\''RC'\\'' \"끊김\"\n둘째'" { failures.append("preview quoting: \(preview)") }
        if HandoffClient.previewCommand(sessionID: "s", query: nil).contains("--query") { failures.append("nil query must use aib's default") }
        let none = HandoffClient.writeCommand(sessionID: "s", previewID: "p", picked: [], added: [])
        if !none.contains("--no-pick") || none.contains("--pick ") { failures.append("empty picks → --no-pick") }
        let some = HandoffClient.writeCommand(sessionID: "s", previewID: "p", picked: ["a:1", "b c:2"], added: ["wiki/x.md", "y z.md"])
        if !some.hasSuffix("--preview 'p' --pick 'a:1' --pick 'b c:2' --add 'wiki/x.md' --add 'y z.md'") { failures.append("write args: \(some)") }
        let cont = SessionRecords.handoffContinueCommand(client: "codex", prompt: "이전 세션 x를 'a' 이어서")
        if cont != "aib start codex '이전 세션 x를 '\\''a'\\'' 이어서'" { failures.append("continue: \(cont)") }
        if !SessionRecords.handoffContinueCommand(client: "claude", prompt: "p", skipPermissions: true).hasPrefix("aib start claude --skip-permissions ") {
            failures.append("skip permissions")
        }
        return check("HO-03", "handoff 명령 = 인자 따옴표, nil 질의는 aib 기본값, 빈 선택 = --no-pick, 반복 --pick/--add, 시작 명령", failures, start)
    }

    private func addPaths() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-ho-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-ho-out-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outside) }
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: root.appendingPathComponent("wiki/topics"), withIntermediateDirectories: true)
            try fm.createDirectory(at: outside, withIntermediateDirectories: true)
            try "x".write(to: root.appendingPathComponent("wiki/topics/a.md"), atomically: true, encoding: .utf8)
            try "secret".write(to: outside.appendingPathComponent("private.md"), atomically: true, encoding: .utf8)
            try fm.createSymbolicLink(at: root.appendingPathComponent("link.md"), withDestinationURL: root.appendingPathComponent("wiki/topics/a.md"))
            try fm.createSymbolicLink(at: root.appendingPathComponent("external"), withDestinationURL: outside)
        } catch { failures.append("fixture: \(error)") }
        let base = root.path
        if HandoffClient.addProblem("wiki/topics/a.md", barrack: base) != nil { failures.append("regular file refused") }
        for bad in ["/etc/hosts", "../x.md", "wiki/../../x.md", "missing.md", "link.md", "wiki", "", "external/private.md"] where HandoffClient.addProblem(bad, barrack: base) == nil {
            failures.append("accepted \(bad)")
        }
        let item = HandoffPreview.Item(id: "a:1", path: "a", line: 1, date: "2026-11-13", kind: "wiki", text: "native", score: 1, matched: [], renderBytes: 1)
        let dated = HandoffPreview.Item(id: "a:2", path: "a", line: 2, date: "2026-11-30", kind: "wiki", text: "[2026-11-30] x", score: 1, matched: [], renderBytes: 1)
        if HandoffSheet.dated(item) != "[2026-11-13] native" || HandoffSheet.dated(dated) != "[2026-11-30] x" { failures.append("date tag") }
        return check("HO-04", "직접 추가 = 배럭 안 일반 파일만(절대·..·없음·링크·폴더·링크 폴더로 밖 거부), 날짜 표시", failures, start)
    }
}
