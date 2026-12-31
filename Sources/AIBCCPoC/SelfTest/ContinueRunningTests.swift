import AppKit
import SwiftUI

/// CX-02: "이어받아 새로 시작" next to a running conversation's size.
@MainActor
enum ContinueRunningTests {
    static func run() async -> [TestResult] { [rule(), log(), layout(), await workspace()] }

    private static func session(_ state: Liveness, source: String = "claude_hook", pid: Liveness.PidState = .alive, movedTo: String? = nil) -> LiveSession {
        LiveSession(id: "claude-1", state: state, ageSeconds: 0, pid: 7, cwd: nil, pidState: pid, movedTo: movedTo, source: source, conversation: "c")
    }

    /// CX-02a: only for an agent that rests, whose session aib knows.
    static func rule() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let cases: [(String, LiveSession, Bool, Bool, String?)] = [
            ("finished", session(.done), true, false, "claude"),
            ("seen", session(.idle), true, false, "claude"),
            ("waits for an answer", session(.blocked), true, false, "claude"),
            ("Codex", session(.done, source: "codex_hook"), true, false, "codex"),
            ("works", session(.working), true, false, nil),
            ("works, long silent", session(.workingStale), true, false, nil),
            ("size not known", session(.done), false, false, nil),
            ("closes after its wrap-up", session(.done), true, true, nil),
            ("process gone", session(.crashed, pid: .dead), true, false, nil),
            ("its process has a newer session", session(.done, movedTo: "claude-2"), true, false, nil),
            ("a client the app does not start", session(.done, source: "gemini_hook"), true, false, nil),
            ("an aib without a source", session(.done, source: ""), true, false, nil),
        ]
        for (name, session, known, wrappingUp, want) in cases {
            let got = HandoffTarget.running(session, hasContext: known, isWrappingUp: wrappingUp)
            if got?.client != want { failures.append("\(name): \(got?.client ?? "nil")") }
            if let got, got.sessionID != session.id || !got.isRunning || got.agent == nil { failures.append("\(name): \(got)") }
        }
        if HandoffTarget(sessionID: "s", client: "claude").isRunning { failures.append("History › Continue is not from a running one") }
        return ContextUsageTests.result("CX-02a", "이어받아 새로 시작: 쉬는 에이전트만(작업 중·정리 중·끝난 프로세스·모르는 세션에는 없음), 같은 클라이언트로", failures, start)
    }

    /// CX-02b: experiment E1 judges History › Continue: its lines stay as they
    /// were, and the ones from here say so.
    static func log() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        func keys(_ isRunning: Bool) -> [String: String] {
            let target = HandoffTarget(sessionID: "claude-1", client: "claude", isRunning: isRunning)
            let line = HandoffLog.line(.handoff, phase: "ready", target: target, app: "2.18.0", aib: "1.22.0")
            return (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: String] ?? [:]
        }
        let history = keys(false), running = keys(true)
        if Set(history.keys) != ["ts", "event", "choice", "phase", "src", "client", "app", "aib"] { failures.append("History \(history.keys.sorted())") }
        if running["from"] != "running" || Set(running.keys).subtracting(history.keys) != ["from"] { failures.append("running \(running)") }
        return ContextUsageTests.result("CX-02b", "선택 로그: 실행 중인 대화에서 연 것만 from=running, History의 줄은 그대로(E1)", failures, start)
    }

    /// CX-02c: whole in the narrowest agent list anyone gets by default, and
    /// the sheet says what a running conversation hands over.
    static func layout() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let room = AppConstants.Terminal.agentListWidth - 64   // paddings, state dot, close button
        let width = NSHostingView(rootView: ContinueButton(action: {}).fixedSize()).fittingSize.width
        if width <= 0 || width > room { failures.append("button \(width) of \(room)") }
        let icon = NSHostingView(rootView: ContinueButton(isCompact: true, action: {}).fixedSize()).fittingSize.width
        if icon <= 0 || icon >= width { failures.append("icon \(icon), text \(width)") }
        // Facts only: no advice, no amount saved (2026-12-30 decision).
        for text in [ContinueButton.title, ContinueButton.help, HandoffTarget.runningNote] {
            for word in ["권장", "추천", "절약", "절감", "아낍", "%"] where text.contains(word) { failures.append("'\(word)' in \(text)") }
        }
        return ContextUsageTests.result("CX-02c", "단추가 기본 폭의 에이전트 목록에 다 보임, 권하는 말·절감량 없음", failures, start, ["width": "\(width) of \(room)"])
    }

    /// CX-02d: from aib's status file to the sheet's request, for a real process.
    static func workspace() async -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-cx2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let agent = Process()
        agent.executableURL = Bundle.main.executableURL
        agent.arguments = [SelfTestProbe.argumentPrefix + SelfTestProbe.wait]
        agent.environment = ["CLAUDE_CONFIG_DIR": root.path]
        guard (try? agent.run()) != nil else { return ContextUsageTests.result("CX-02d", "앱 연결", ["no child"], start) }
        defer { agent.terminate() }
        ContextUsageTests.write([ContextUsageTests.request(1, 0, 45_000)], to: root.appendingPathComponent("projects/-x/conversation-1.jsonl"))
        let status = root.appendingPathComponent("b/sessions/.live/claude-1.status")
        func write(state: String) {
            let now = Int(Date().timeIntervalSince1970)
            ContextUsageTests.write([#"{"session_id":"claude-1","run_id":"r","state":"\#(state)","event":"Stop","ts":\#(now),"pid":\#(agent.processIdentifier),"source":"claude_hook","conversation":"conversation-1"}"#], to: status)
        }
        write(state: "done")
        let barrack = Barrack(name: "b", path: root.appendingPathComponent("b").path, description: nil)
        let model = WorkspaceModel(barracks: [barrack], daemon: nil)
        model.selectedBarrackID = barrack.id
        func target() -> HandoffTarget? { model.liveness.sessions(of: barrack.id).first.flatMap { model.continueTarget(of: $0, in: barrack) } }
        if target() != nil { failures.append("before the size is known") }
        await model.contexts.refresh(model.contextTargets)
        guard let found = target() else { return ContextUsageTests.result("CX-02d", "앱 연결", failures + ["no target"], start) }
        model.continueRunning(found, in: barrack)
        if model.continueRequest != ContinueRequest(target: found, barrack: barrack.path) { failures.append("request \(String(describing: model.continueRequest))") }
        if found.sessionID != "claude-1" || !model.panes.isEmpty { failures.append("the click only opens the sheet") }
        write(state: "working")
        model.liveness.refresh()
        if target() != nil { failures.append("still offered while it works") }
        return ContextUsageTests.result("CX-02d", "상태 파일 → 단추 → 인계 시트 요청, 누르기만 해서는 아무것도 시작하지 않음, 작업을 시작하면 사라짐", failures, start)
    }
}
