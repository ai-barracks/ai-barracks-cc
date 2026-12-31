import AppKit
import SwiftUI

/// CX-02: "이어받아 새로 시작" next to a running conversation's size.
@MainActor
enum ContinueRunningTests {
    static func run() async -> [TestResult] { [rule(), log(), layout(), await workspace(), codex(), picks()] }

    private static func session(_ state: Liveness, source: String = "claude_hook", pid: Liveness.PidState = .alive, movedTo: String? = nil,
                                event: String = "Stop", launcher: Int32 = 0, hasRecord: Bool = true) -> LiveSession {
        LiveSession(id: "claude-1", state: state, ageSeconds: 0, pid: 7, cwd: nil, event: event, pidState: pid, movedTo: movedTo, source: source,
                    conversation: "c", launcher: launcher, hasRecord: hasRecord)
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
            ("ended in a Codex server that lives on", session(.done, source: "codex_hook", event: "SessionEnd"), true, false, nil),
            ("process not known", session(.done, pid: .unknown), true, false, nil),
            ("state not known", session(.none), true, false, nil),
            ("no session file", session(.done, hasRecord: false), true, false, nil),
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
            let target = HandoffTarget(sessionID: "claude-1", client: "claude", runID: isRunning ? "r" : nil)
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
        let status = root.appendingPathComponent("b/sessions/.live/claude-1.status"), record = root.appendingPathComponent("b/sessions/claude-1.md")
        func write(state: String, run: String = "r") {
            let now = Int(Date().timeIntervalSince1970)
            ContextUsageTests.write([#"{"session_id":"claude-1","run_id":"\#(run)","state":"\#(state)","event":"Stop","ts":\#(now),"pid":\#(agent.processIdentifier),"source":"claude_hook","conversation":"conversation-1"}"#], to: status)
        }
        write(state: "done")
        let barrack = Barrack(name: "b", path: root.appendingPathComponent("b").path, description: nil)
        let other = Barrack(name: "o", path: root.appendingPathComponent("o").path, description: nil)
        let model = WorkspaceModel(barracks: [barrack, other], daemon: nil)
        model.selectedBarrackID = barrack.id
        func target() -> HandoffTarget? { model.liveness.sessions(of: barrack.id).first.flatMap { model.continueTarget(of: $0, in: barrack) } }
        if target() != nil { failures.append("before the size is known") }
        await model.contexts.refresh(model.contextTargets)
        if target() != nil { failures.append("aib cannot hand over a session without a file") }
        ContextUsageTests.write(["# Session"], to: record)
        model.liveness.refresh()
        guard let found = target() else { return ContextUsageTests.result("CX-02d", "앱 연결", failures + ["no target"], start) }
        model.continueRunning(found, in: barrack)
        if model.continueRequest != ContinueRequest(target: found, barrack: barrack.path) { failures.append("request \(String(describing: model.continueRequest))") }
        if found.sessionID != "claude-1" || !model.panes.isEmpty { failures.append("the click only opens the sheet") }
        // The sheet is open: it starts only while what it was opened for holds.
        func problem(_ target: HandoffTarget = found) -> String? { model.continueProblem(target, barrack: barrack.path) }
        if let problem = problem() { failures.append("resting: \(problem)") }
        write(state: "working")
        if problem() != HandoffTarget.changedNote { failures.append("starts though the agent works again") }
        model.liveness.refresh()
        if target() != nil { failures.append("still offered while it works") }
        let history = HandoffTarget(sessionID: "claude-1", client: "claude")
        if problem(history) != nil { failures.append("History › Continue does not ask for a resting agent") }
        write(state: "done")
        if problem() != nil { failures.append("rests again") }
        write(state: "done", run: "r2")
        if problem() != HandoffTarget.otherConversationNote { failures.append("starts for another conversation of the same session") }
        write(state: "working")
        // Codex's question came between the sheet and the start: looked at again.
        let late = AgentStart.continuing(found, prompt: "p", options: LaunchOptions(), barrack: barrack.path)
        if late?.allowed(approval: .risky, aib: nil).source != ContinueRequest(target: found, barrack: barrack.path) { failures.append("the start forgets its session") }
        if let late, model.launch(late) != nil || !model.panes.isEmpty || model.notices.notices.last?.title != HandoffTarget.refusedTitle { failures.append("started after the question") }
        write(state: "done")
        try? FileManager.default.removeItem(at: record)
        if problem() != HandoffTarget.noRecordNote { failures.append("without a session file: \(problem() ?? "starts")") }
        model.selectedBarrackID = other.id
        if problem(found) != HandoffTarget.otherBarrackNote || problem(history) != HandoffTarget.otherBarrackNote { failures.append("starts in another barrack") }
        return ContextUsageTests.result("CX-02d", "상태 파일 → 단추 → 인계 시트 요청, 누르기만 해서는 아무것도 시작하지 않음, 작업을 시작하면 사라지고 열린 시트도 시작하지 않음", failures, start)
    }

    /// CX-02e: one Codex server runs the sessions of several windows (its pid
    /// is in all of them), so aib's note of the start tells the terminal.
    static func codex() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        // Terminals 100 and 200; the server was started from 100.
        let parents: [pid_t: pid_t] = [7: 100, 110: 100, 210: 200]
        let under = { (pid: pid_t, root: pid_t) in pid == root || parents[pid] == root }
        let a = session(.done, source: "codex_hook", launcher: 110), b = session(.done, source: "codex_hook", launcher: 210)
        let bare = session(.done, source: "codex_hook"), claude = session(.done)
        for (name, session, root, want) in [("A in its own", a, 100, true), ("B in the server's", b, 100, false), ("B in its own", b, 200, true),
                                            ("no note", bare, 100, false), ("Claude by its pid", claude, 100, true), ("no terminal", a, 0, false)] as [(String, LiveSession, pid_t, Bool)]
        where session.isIn(terminal: root, isDescendant: under) != want { failures.append(name) }
        for (name, session, closing, want) in [("A closes", a, [100], true), ("only A closes", b, [100], false), ("could be this one", bare, [200], true),
                                               ("nothing closes", bare, [], false), ("another Claude closes", claude, [200], false)] as [(String, LiveSession, [pid_t?], Bool)]
        where session.isClosing(in: closing, isDescendant: under) != want { failures.append(name) }
        // A stopped at 1000. /new in its window: aib files B apart, without a note.
        func at(_ updated: Int, run: Int, launcher: Int32 = 0, pid: Int32 = 7, event: String = "Stop") -> LiveSession {
            LiveSession(id: "codex-\(run)", state: .done, ageSeconds: 0, pid: pid, cwd: nil, runID: "\(run)-1-2", updatedAt: updated, event: event,
                        pidState: .alive, source: "codex_hook", launcher: launcher)
        }
        let first = at(1_000, run: 900, launcher: 110)
        for (name, others, want) in [("/new after it", [at(1_010, run: 1_005)], true), ("alone", [], false), ("one that ran beside it", [at(1_010, run: 950)], false),
                                     ("another window's", [at(1_010, run: 1_005, launcher: 210)], false), ("ChatGPT's server", [at(1_010, run: 1_005, pid: 8)], false),
                                     ("ended", [at(1_010, run: 1_005, event: "SessionEnd")], false)] as [(String, [LiveSession], Bool)]
        where first.mayHaveGoneOn(among: [first] + others) != want { failures.append("gone on: \(name)") }
        // aib's files.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-cx2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Int(Date().timeIntervalSince1970)
        let mine = ProcessTree.startSecond(of: getpid()) ?? 0
        if abs(mine - now) > 3_600 { failures.append("own start \(mine)") }
        for (file, event, id) in [("codex-1", "Stop", "codex-1"), ("codex-2", "SessionEnd", "codex-2"), ("codex-3", "Stop", "codex-3"), ("codex-4", "Stop", "../README")] {
            ContextUsageTests.write([#"{"session_id":"\#(id)","run_id":"r","state":"done","event":"\#(event)","ts":\#(now),"pid":\#(getpid()),"source":"codex_hook"}"#],
                                    to: root.appendingPathComponent("sessions/.live/\(file).status"))
            ContextUsageTests.write(["# Session"], to: root.appendingPathComponent("sessions/\(file).md"))
        }
        ContextUsageTests.write(["\(now * 1000) \(getpid()) " + Array(repeating: String(repeating: "a", count: 64), count: 2_000).joined(separator: " ")],
                                to: root.appendingPathComponent("sessions/.live/native/codex-1.wrapper"))
        // The start was killed, and this process, younger than the note, has its number.
        ContextUsageTests.write(["\((mine - 60) * 1000) \(getpid()) -"], to: root.appendingPathComponent("sessions/.live/native/codex-3.wrapper"))
        ContextUsageTests.write(["# Not a session"], to: root.appendingPathComponent("README.md"))
        let read = LivenessReader.read(barrackPath: root.path).sorted { $0.id < $1.id }
        if read.map(\.id) != ["../README", "codex-1", "codex-2", "codex-3"] || read.map(\.launcher) != [0, getpid(), 0, 0]
            || read.map(\.hasRecord) != [false, true, false, true] { failures.append("read \(read)") }
        return ContextUsageTests.result("CX-02e", "Codex 공용 서버: 세션이 도는 터미널은 aib의 시작 기록으로만 정함, 끝난 세션과 정리 중인 세션 구분", failures, start)
    }

    /// CX-02f: the record of a running session changes under the sheet; the
    /// searches that follow must not bring back what the user dropped.
    static func picks() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        /// Items by their text; aib's id is `path:line`. "text/hash" sets the hash.
        func preview(_ items: [String], usual: [Int]) -> HandoffPreview? {
            let list = items.enumerated().map { line, item in
                let parts = item.split(separator: "/")
                let hash = parts.count > 1 ? #","hash":"\#(parts[1])""# : ""
                return #"{"id":"p:\#(line)","path":"p","line":\#(line),"date":"","kind":"","text":"\#(parts[0])","score":1,"matched":[],"render_bytes":1\#(hash)}"#
            }.joined(separator: ",")
            let json = #"{"schema":1,"preview_id":"x","source":{"id":"s","path":"s","bytes":1},"query":"q","summary":{"task":"","log":[],"decisions":[],"blockers":[],"retries":[]},"groups":[{"path":"p","topic":"t","score":1,"items":[\#(list)]}],"default_picks":[\#(usual.map { "\"p:\($0)\"" }.joined(separator: ","))],"summary_bytes":1,"estimate":{"current_bytes":1,"handoff_bytes":1}}"#
            return try? JSONDecoder().decode(HandoffPreview.self, from: Data(json.utf8))
        }
        guard let first = preview(["a", "b", "c", "d"], usual: [0, 1]), let second = preview(["e", "a", "b", "c"], usual: [0, 1]),
              let third = preview(["e", "a", "b", "c"], usual: [0, 1, 2]), let hashed = preview(["b/1", "b/2"], usual: [0, 1]) else {
            return ContextUsageTests.result("CX-02f", "다시 불러온 근거", ["fixture"], start)
        }
        let items = first.groups[0].items
        // Dropped b, chose c and d by hand; then d is gone and a new e stands above the rest.
        let choices = [items[1].key: false, items[2].key: true, items[3].key: true]
        for (name, preview, want) in [("as shown", first, ["p:0", "p:2", "p:3"]), ("b not usual now", second, ["p:0", "p:1", "p:3"]),
                                      ("b usual again", third, ["p:0", "p:1", "p:3"])] as [(String, HandoffPreview, Set<String>)]
        where preview.picks(choices) != want { failures.append("\(name): \(preview.picks(choices).sorted())") }
        if third.picks([:]) != ["p:0", "p:1", "p:2"] { failures.append("no choices: aib's picks") }
        // The same words under another heading are other evidence.
        if hashed.picks([hashed.groups[0].items[0].key: false]) != ["p:1"] { failures.append("by aib's hash") }
        return ContextUsageTests.result("CX-02f", "세션 기록이 바뀌어 거듭 다시 불러와도 사용자가 뺀 근거는 빠진 채, 더한 근거는 그대로", failures, start)
    }
}
