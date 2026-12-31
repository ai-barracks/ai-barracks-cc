import AppKit
import SwiftUI

/// History › Continue through `aib handoff` (aib 1.7.0): reading aib's JSON
/// out of merged login-shell output, telling an old aib from a failure,
/// quoting, and what the sheet passes back. No aib is run here.
@MainActor
struct HandoffSuite {
    static let preview = #"""
    {"default_picks":["wiki/topics/remote.md:8","RULES.md:2"],"estimate":{"current_bytes":3000,"handoff_bytes":900},"groups":[{"items":[{"date":"2026-11-30","hash":"aa","id":"wiki/topics/remote.md:8","kind":"wiki","path":"wiki/topics/remote.md","line":8,"matched":["rc"],"render_bytes":120,"score":19.4,"text":"[2026-11-30] 로그인 대기 tmux"},{"date":"2026-11-13","hash":"bb","id":"wiki/topics/remote.md:7","kind":"wiki","path":"wiki/topics/remote.md","line":7,"matched":["재단절"],"render_bytes":90,"score":18.2,"text":"native CLI에서 tmux resume"}],"path":"wiki/topics/remote.md","score":19.4,"topic":"Remote Workflow"},{"items":[{"date":"2026-11-13","hash":"cc","id":"RULES.md:2","kind":"rules","path":"RULES.md","line":2,"matched":["remote control"],"render_bytes":100,"score":10,"text":"Remote Control 규칙"}],"path":"RULES.md","score":10,"topic":"Rules"}],"preview_id":"20261130-110320-69843-594edf62","query":"리모트 세션이 또 끊겼다","query_expanded":["리모트"],"schema":1,"source":{"bytes":3000,"id":"claude-20261130-053224-7ead99d0","path":"sessions/claude-20261130-053224-7ead99d0.md"},"summary":{"blockers":["RC URL 미발급"],"decisions":[],"log":["a","b"],"retries":[],"task":"리모트 세션 끊김 대응"},"summary_bytes":300}
    """#

    func run() -> [TestResult] {
        [parsing(), classification(), commands(), addPaths(), continueLog(), wholeCheck()]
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
        // aib 1.16.1: what the session was held to; older aib sends none of it.
        let held = Self.preview.replacingOccurrences(of: #""summary":{"#, with: #""summary":{"done":"초안만. 보내지 않는다","check":"출처 대조 → 미실시","corrections":["짧게"],"#)
        let rows = HandoffClient.parse(held, as: HandoffPreview.self)?.summary.rows
        if rows?.first?.title != "Done" || rows?.first?.items != ["초안만. 보내지 않는다"] || rows?.dropFirst().first?.title != "Check"
            || rows?.contains(where: { $0.title == "Corrections" && $0.items == ["짧게"] }) != true { failures.append("Done·Check·Corrections: \(rows?.map(\.title) ?? [])") }
        if HandoffClient.parse(Self.preview, as: HandoffPreview.self)?.summary.rows.map(\.title) != ["최근 Log", "Blockers"] { failures.append("rows from an older aib") }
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
        let cont = AgentLauncher.start(.codex, skipPermissions: false, task: "이전 세션 x를 'a' 이어서") ?? "nil"
        if cont != "aib start codex '이전 세션 x를 '\\''a'\\'' 이어서'" { failures.append("continue: \(cont)") }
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

    /// The Check's result, and what aib adds when the code changed since, are
    /// the last words of the line: measured as laid out in the sheet.
    private func wholeCheck() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        func summary(check: String? = nil, log: [String] = []) -> HandoffPreview.Summary {
            HandoffPreview.Summary(task: "", log: log, decisions: [], blockers: [], retries: [], done: nil, check: check, corrections: nil)
        }
        func height(_ summary: HandoffPreview.Summary) -> CGFloat {
            let width = AppConstants.Handoff.sheetWidth - 2 * Tokens.Spacing.l
            return NSHostingView(rootView: HandoffSummaryView(summary: summary).frame(width: width, alignment: .leading)).fittingSize.height
        }
        let every = HandoffPreview.Summary(task: "t", log: ["l"], decisions: ["d"], blockers: ["b"], retries: ["r"], done: "o", check: "c", corrections: ["s"]).rows
        if every.count != 7 || every.contains(where: { $0.lineLimit != ($0.title == "Check" ? nil : 2) }) {
            failures.append("limits \(every.map { "\($0.title) \($0.lineLimit.map(String.init) ?? "none")" })")
        }
        func lines(_ count: Int) -> String { Array(repeating: "줄", count: count).joined(separator: "\n") }
        let one = height(summary(check: lines(1))), step = height(summary(check: lines(2))) - one
        let whole = height(summary(check: lines(12)))
        if step <= 0 || abs(whole - one - 11 * step) >= step / 2 { failures.append("12 lines of Check: \(whole), one \(one), step \(step)") }
        let two = height(summary(log: [lines(2)])), cut = height(summary(log: [lines(12)]))
        if cut != two || two <= height(summary(log: [lines(1)])) { failures.append("another row is two lines: \(cut), \(two)") }
        // A long one, wrapped: as tall as the same text without any limit, and none of it is lost on the way.
        func alone(_ text: String) -> CGFloat {
            let width = AppConstants.Handoff.sheetWidth - 2 * Tokens.Spacing.l
            return NSHostingView(rootView: Text("· \(text)").font(Tokens.Font.meta).frame(width: width, alignment: .leading)).fittingSize.height
        }
        let command = String(repeating: "aib skills doctor && aib wiki lint | awk '{print}' ", count: 60)
        let text = "`\(command)` — aib check run, exit 0, 4초 → 통과 (aib check run: 확인한 뒤 코드가 바뀜)"
        let wrapped = height(summary(check: text)) - one, free = alone(text) - alone(lines(1))
        if free < 20 * step || abs(wrapped - free) >= step / 2 { failures.append("a long Check: \(wrapped) more than one line, \(free) without a limit") }
        if summary(check: text).rows.map(\.items) != [[text]] { failures.append("a long Check is changed before it is shown") }
        return check("HO-06", "인계 시트의 Check = 끝까지(결과와 aib가 붙이는 말이 줄 끝에 있음), 다른 줄은 두 줄까지", failures, start)
    }

    /// Experiment E1: the sheet's choice as one JSON line, appended only into a
    /// real `sessions/.handoff` aib made — never created, never through a symlink.
    private func continueLog() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        let line = HandoffLog.line(.cancel, phase: "ready", target: HandoffTarget(sessionID: "claude-20261210-1", client: "codex"), app: "2.5.2", aib: "1.7.2", now: now)
        let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: String] ?? [:]
        if Set(object.keys) != ["ts", "event", "choice", "phase", "src", "client", "app", "aib"] { failures.append("keys \(object.keys.sorted())") }
        if object["event"] != "continue" || object["choice"] != "cancel" || object["phase"] != "ready" || object["src"] != "claude-20261210-1"
            || object["client"] != "codex" || object["app"] != "2.5.2" || object["aib"] != "1.7.2" { failures.append("values \(line)") }
        if object["ts"]?.range(of: #"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$"#, options: .regularExpression) == nil { failures.append("ts \(object["ts"] ?? "nil")") }
        if line.contains("\n") || line.contains("/") { failures.append("one line, no paths: \(line)") }
        let noAib = HandoffLog.line(.legacy, phase: "unsupported", target: HandoffTarget(sessionID: "s", client: "claude"), app: "dev", aib: nil, now: now)
        if noAib.contains("\"aib\"") || !noAib.contains("\"choice\":\"legacy\"") { failures.append("unknown aib omitted: \(noAib)") }
        for (phase, name) in [(HandoffSheet.Phase.loading, "loading"), (.unsupported, "unsupported"), (.failed("x"), "failed")] where phase.name != name {
            failures.append("phase \(name)")
        }
        failures += appendCases(line)
        return check("HO-05", "Continue 선택 로그 = 한 줄 JSON(경로 없음), aib가 만든 실제 .handoff에만 덧붙임(만들지 않음·링크 거부)", failures, start)
    }

    private func appendCases(_ line: String) -> [String] {
        var failures: [String] = []
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("aibcc-ho5-\(UUID().uuidString)")
        let outside = fm.temporaryDirectory.appendingPathComponent("aibcc-ho5-out-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root); try? fm.removeItem(at: outside) }
        func barrack(_ name: String) -> URL { root.appendingPathComponent(name) }
        func lines(_ url: URL) -> [String] { ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
        do {
            try fm.createDirectory(at: outside, withIntermediateDirectories: true)
            try "keep\n".write(to: outside.appendingPathComponent("log.jsonl"), atomically: true, encoding: .utf8)
            for name in ["none", "nohandoff", "real", "linkfile", "linkdir", "linksessions"] { try fm.createDirectory(at: barrack(name), withIntermediateDirectories: true) }
            try fm.createDirectory(at: barrack("nohandoff/sessions"), withIntermediateDirectories: true)
            try fm.createDirectory(at: barrack("real/sessions/.handoff"), withIntermediateDirectories: true)
            try fm.createDirectory(at: barrack("linkfile/sessions/.handoff"), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: barrack("linkfile/sessions/.handoff/log.jsonl"), withDestinationURL: outside.appendingPathComponent("log.jsonl"))
            try fm.createDirectory(at: barrack("linkdir/sessions"), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: barrack("linkdir/sessions/.handoff"), withDestinationURL: outside)
            try fm.createDirectory(at: outside.appendingPathComponent("s/.handoff"), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: barrack("linksessions/sessions"), withDestinationURL: outside.appendingPathComponent("s"))
            for name in ["fifo", "locked"] { try fm.createDirectory(at: barrack("\(name)/sessions/.handoff"), withIntermediateDirectories: true) }
            guard mkfifo(barrack("fifo/sessions/.handoff/log.jsonl").path, 0o644) == 0 else { return ["fixture: mkfifo"] }
            try fm.createDirectory(at: barrack("locked/sessions/.handoff/.lock"), withIntermediateDirectories: true)
            try "\(getpid())\n".write(to: barrack("locked/sessions/.handoff/.lock/pid"), atomically: true, encoding: .utf8)
        } catch { return ["fixture: \(error)"] }
        if HandoffLog.append(line, barrack: barrack("none").path) || fm.fileExists(atPath: barrack("none/sessions").path) { failures.append("no sessions: wrote or created") }
        if HandoffLog.append(line, barrack: barrack("nohandoff").path) || fm.fileExists(atPath: barrack("nohandoff/sessions/.handoff").path) { failures.append("no .handoff: wrote or created") }
        let first = HandoffLog.append(line, barrack: barrack("real").path), second = HandoffLog.append(line, barrack: barrack("real").path)
        let written = lines(barrack("real/sessions/.handoff/log.jsonl"))
        if !first || !second || written != [line, line]
            || (try? Data(contentsOf: barrack("real/sessions/.handoff/log.jsonl"))) != Data((line + "\n" + line + "\n").utf8) {
            failures.append("real .handoff: \(written.count) lines")
        }
        for name in ["linkfile", "linkdir", "linksessions"] where HandoffLog.append(line, barrack: barrack(name).path) { failures.append("wrote through a symlink (\(name))") }
        if lines(outside.appendingPathComponent("log.jsonl")) != ["keep"] { failures.append("outside file changed") }
        if fm.fileExists(atPath: outside.appendingPathComponent("s/.handoff/log.jsonl").path) { failures.append("followed a symlinked sessions folder") }
        failures += specialCases(line, root: root)
        failures += raceCases(line, root: root)
        failures += writeCases(line, root: root)
        return failures
    }

    /// A FIFO in place of the log must fail at once (never block the caller), and
    /// aib's lock is respected: a held lock means no line, a free one is left free.
    private func specialCases(_ line: String, root: URL) -> [String] {
        var failures: [String] = []
        let fm = FileManager.default
        let fifo = root.appendingPathComponent("fifo").path
        let done = DispatchSemaphore(value: 0)
        let result = LockedBox(false)
        Thread.detachNewThread { result.set(HandoffLog.append(line, barrack: fifo)); done.signal() }
        if done.wait(timeout: .now() + 3) == .timedOut { failures.append("a FIFO log blocked the writer") } else if result.get() { failures.append("wrote to a FIFO") }
        let locked = root.appendingPathComponent("locked")
        if HandoffLog.append(line, barrack: locked.path) { failures.append("wrote while aib's lock was held") }
        try? fm.removeItem(at: locked.appendingPathComponent("sessions/.handoff/.lock"))
        if !HandoffLog.append(line, barrack: locked.path) { failures.append("free lock: no line") }
        if fm.fileExists(atPath: locked.appendingPathComponent("sessions/.handoff/.lock").path) { failures.append("lock left behind") }
        return failures
    }
}

extension HandoffSuite {
    private static let foreignPid = "99999\n"

    private func handoffBarrack(_ root: URL, _ name: String, log: String? = nil) -> URL? {
        let barrack = root.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: barrack.appendingPathComponent("sessions/.handoff"), withIntermediateDirectories: true)
            if let log { try log.write(to: barrack.appendingPathComponent("sessions/.handoff/log.jsonl"), atomically: true, encoding: .utf8) }
        } catch { return nil }
        return barrack
    }

    private func handoffPath(_ barrack: URL, _ name: String) -> URL { barrack.appendingPathComponent("sessions/.handoff/" + name) }
    private func entries(_ barrack: URL) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: handoffPath(barrack, "").path)) ?? [])
    }
    private func bytes(_ barrack: URL) -> Data { (try? Data(contentsOf: handoffPath(barrack, "log.jsonl"))) ?? Data() }

    /// Reviews 2026-12-10 (R1, R4): aib's lock — empty right after its mkdir, or
    /// holding its pid — is never written into, written under or removed, and our
    /// staging folder never stays behind.
    func raceCases(_ line: String, root: URL) -> [String] {
        var failures: [String] = []
        for (name, pid) in [("held-empty", nil as String?), ("held-pid", Self.foreignPid)] {
            guard let barrack = handoffBarrack(root, "race-\(name)") else { return ["fixture: race \(name)"] }
            var hooks = HandoffLog.Hooks.standard, planted = false
            hooks.beforeRename = {
                guard !planted else { return }
                planted = true
                let lock = self.handoffPath(barrack, ".lock")
                try? FileManager.default.createDirectory(at: lock, withIntermediateDirectories: false)
                if let pid { try? pid.write(to: lock.appendingPathComponent("pid"), atomically: false, encoding: .utf8) }
            }
            let wrote = HandoffLog.append(line, barrack: barrack.path, hooks: hooks)
            let left = try? String(contentsOf: handoffPath(barrack, ".lock/pid"), encoding: .utf8)
            if !planted { failures.append("fixture: nothing planted (\(name))") }
            if wrote || entries(barrack).contains("log.jsonl") { failures.append("wrote under aib's lock (\(name))") }
            if left != pid { failures.append("touched aib's lock (\(name)): \(String(describing: left))") }
            if entries(barrack) != [".lock"] { failures.append("left behind (\(name)): \(entries(barrack).sorted())") }
        }
        guard let staging = handoffBarrack(root, "staging") else { return failures + ["fixture: staging"] }
        var hooks = HandoffLog.Hooks.standard, blocked = false
        hooks.afterMkdir = {
            for name in self.entries(staging) where name.hasPrefix(".lock") {
                blocked = chmod(self.handoffPath(staging, name).path, 0o500) == 0
            }
        }
        let wrote = HandoffLog.append(line, barrack: staging.path, hooks: hooks)
        if !blocked { failures.append("fixture: staging chmod") }
        if wrote || !entries(staging).isEmpty { failures.append("a failed staging left \(entries(staging).sorted()), wrote=\(wrote)") }
        return failures + movedCases(line, root: root)
    }

    /// R2: aib's reclaim may move `.lock` away while we hold it (it puts it back
    /// when the pid is not the one it judged). Our pid leaves the folder we hold
    /// wherever it went, so a lock put back is empty and aib reclaims it later.
    private func movedCases(_ line: String, root: URL) -> [String] {
        var failures: [String] = []
        for stage in ["afterRename", "beforeUnlock"] {
            guard let barrack = handoffBarrack(root, "moved-\(stage)") else { return ["fixture: moved \(stage)"] }
            var hooks = HandoffLog.Hooks.standard
            let move = { _ = rename(self.handoffPath(barrack, ".lock").path, self.handoffPath(barrack, ".lock.reclaim.1").path) }
            if stage == "afterRename" { hooks.afterRename = move } else { hooks.beforeUnlock = move }
            let wrote = HandoffLog.append(line, barrack: barrack.path, hooks: hooks)
            if wrote != (stage == "beforeUnlock") { failures.append("moved \(stage): wrote=\(wrote)") }
            if !entries(barrack).contains(".lock.reclaim.1") { failures.append("fixture: nothing moved (\(stage))") }
            if FileManager.default.fileExists(atPath: handoffPath(barrack, ".lock.reclaim.1/pid").path) {
                failures.append("our pid stayed in the moved lock (\(stage))")
            }
        }
        return failures
    }

    /// A failed write leaves the log as it was (the cut back retried on EINTR);
    /// EINTR and short writes are continued; the bytes land exactly once.
    func writeCases(_ line: String, root: URL) -> [String] {
        var failures: [String] = []
        let keep = "{\"event\":\"handoff\"}\n"
        guard let short = handoffBarrack(root, "short", log: keep), let retried = handoffBarrack(root, "eintr", log: keep),
              let pieces = handoffBarrack(root, "pieces", log: keep), let cut = handoffBarrack(root, "cut", log: keep) else { return ["fixture: write cases"] }
        var calls = 0, hooks = HandoffLog.Hooks.standard
        let failAfterFive: HandoffLog.Writer = { fd, buffer, count in
            calls += 1
            if calls == 1 { return Darwin.write(fd, buffer, min(5, count)) }
            errno = EIO
            return -1
        }
        hooks.write = failAfterFive
        if HandoffLog.append(line, barrack: short.path, hooks: hooks) || bytes(short) != Data(keep.utf8) { failures.append("short write left part of a line") }
        calls = 0
        var interrupted = false
        hooks.truncate = { fd, size in
            if !interrupted { interrupted = true; errno = EINTR; return -1 }
            return ftruncate(fd, size)
        }
        if HandoffLog.append(line, barrack: cut.path, hooks: hooks) || bytes(cut) != Data(keep.utf8) { failures.append("an interrupted cut back left part of a line") }
        hooks = .standard
        interrupted = false
        hooks.write = { fd, buffer, count in
            if !interrupted { interrupted = true; errno = EINTR; return -1 }
            return Darwin.write(fd, buffer, count)
        }
        if !HandoffLog.append(line, barrack: retried.path, hooks: hooks) || bytes(retried) != Data((keep + line + "\n").utf8) {
            failures.append("EINTR: the line was not written once")
        }
        calls = 0
        hooks.write = { fd, buffer, count in calls += 1; return Darwin.write(fd, buffer, calls <= 2 ? min(3, count) : count) }
        if !HandoffLog.append(line, barrack: pieces.path, hooks: hooks) || bytes(pieces) != Data((keep + line + "\n").utf8) {
            failures.append("short writes were not continued exactly")
        }
        return failures + unlockCases(line, root: root)
    }

    /// Unlock reads nothing (an unreadable pid still frees the lock); a FIFO with
    /// a reader gets nothing; failing appends do not leak descriptors.
    private func unlockCases(_ line: String, root: URL) -> [String] {
        var failures: [String] = []
        guard let unreadable = handoffBarrack(root, "unreadable"), let piped = handoffBarrack(root, "fifo-reader"),
              let leaky = handoffBarrack(root, "leak") else { return ["fixture: unlock cases"] }
        var hooks = HandoffLog.Hooks.standard, chmodded = false
        hooks.beforeUnlock = { chmodded = chmod(self.handoffPath(unreadable, ".lock/pid").path, 0) == 0 }
        if !HandoffLog.append(line, barrack: unreadable.path, hooks: hooks) || !chmodded { failures.append("fixture: unreadable pid") }
        if entries(unreadable) != ["log.jsonl"] { failures.append("unlock depended on the pid: \(entries(unreadable).sorted())") }
        let fifo = handoffPath(piped, "log.jsonl").path
        guard mkfifo(fifo, 0o644) == 0 else { return failures + ["fixture: mkfifo (reader)"] }
        let reader = open(fifo, O_RDONLY | O_NONBLOCK)
        defer { if reader >= 0 { close(reader) } }
        var buffer = [UInt8](repeating: 0, count: 16)
        if reader < 0 { failures.append("fixture: FIFO reader") }
        if HandoffLog.append(line, barrack: piped.path) || read(reader, &buffer, buffer.count) > 0 { failures.append("wrote to a FIFO that had a reader") }
        let openFiles = { (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? 0 }
        let before = openFiles()
        hooks = .standard
        hooks.write = { _, _, _ in errno = EIO; return -1 }
        for _ in 0..<Self.leakRounds { _ = HandoffLog.append(line, barrack: leaky.path, hooks: hooks) }
        if openFiles() - before >= Self.leakRounds / 2 { failures.append("descriptors leaked: \(before) → \(openFiles())") }
        return failures
    }

    private static let leakRounds = 20
}

/// A value set on another thread and read after a semaphore.
private final class LockedBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool
    init(_ value: Bool) { self.value = value }
    func set(_ new: Bool) { lock.lock(); value = new; lock.unlock() }
    func get() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
}
