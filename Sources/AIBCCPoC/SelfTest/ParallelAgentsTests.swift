import Foundation

/// CommandCenter 2.12 with aib 1.16 (`aib start --parallel`): the "병렬 에이전트"
/// checkbox, and History › Continue starting agents the way New Agent does.
@MainActor
enum ParallelAgentsTests {
    static func run() -> [TestResult] { [startLine(), allowed(), continueLine(), startOverAnEdit()] }

    /// PA-01a: the option reaches `aib start`, beside the others, before the request.
    static func startLine() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        func expect(_ got: String?, _ want: String) { if got != want { failures.append("\(got ?? "nil") ≠ \(want)") } }
        expect(AgentLauncher.start(.claude, skipPermissions: false, parallel: true), "aib start claude --parallel")
        expect(AgentLauncher.start(.codex, skipPermissions: true, parallel: true,
                                   profile: ProviderProfile(model: "m", effort: "high"), task: "'a' 해줘"),
               "aib start codex --skip-permissions --parallel '--model' 'm' '--effort' 'high' ''\\''a'\\'' 해줘'")
        expect(AgentLauncher.start(.claude, skipPermissions: false), "aib start claude")
        expect(AgentLauncher.command(for: .claude, skipPermissions: false, parallel: true),
               "/bin/zsh -lc " + AgentLauncher.shellQuote(UserShell.pathPrefix + "aib start claude --parallel; exec /bin/zsh -l"))
        if AgentLauncher.start(.terminal, skipPermissions: false, parallel: true) != nil { failures.append("a shell took --parallel") }
        expect(AgentLauncher.launchHelp(.claude, skipPermissions: true, parallel: true, approval: .risky),
               "aib start claude --skip-permissions --parallel")
        if !AgentLauncher.launchHelp(.claude, skipPermissions: false, parallel: true, approval: .all).contains("병렬") {
            failures.append("help in an approval: all barrack does not say it is parallel")
        }
        return result("PA-01a", "병렬 에이전트: aib start --parallel(다른 옵션·모델 뒤, 요청 앞) · 끄면 예전 명령 그대로", failures, start)
    }

    /// PA-01b: an aib before 1.16 refuses the option (the agent would not start), so
    /// it is never sent there; `approval: all` drops skip-permissions only.
    static func allowed() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let both = LaunchOptions(skipPermissions: true, parallel: true)
        for (aib, want) in [("1.15.0", false), ("1.16.0", true), ("1.16.1", true), ("2.0.0", true), ("1.9.0", false)] {
            if both.allowed(approval: .risky, aib: ReleaseVersion(aib)) != LaunchOptions(skipPermissions: true, parallel: want) {
                failures.append("aib \(aib)")
            }
        }
        if both.allowed(approval: .risky, aib: nil).parallel { failures.append("sent to an unknown aib") }
        if both.allowed(approval: .all, aib: ReleaseVersion("1.16.0")) != LaunchOptions(skipPermissions: false, parallel: true) {
            failures.append("approval: all")
        }
        if LaunchOptions().allowed(approval: .risky, aib: ReleaseVersion("1.16.0")) != LaunchOptions() { failures.append("off turned on") }
        if !ParallelAgents.help(aib: ReleaseVersion("1.15.0")).contains("1.16.0") || !ParallelAgents.help(aib: ReleaseVersion("1.15.0")).contains("1.15.0") {
            failures.append("help does not name both versions")
        }
        if !ParallelAgents.help(aib: ReleaseVersion("1.16.0")).contains("사용량") { failures.append("help does not mention usage") }
        let suite = "aibcc-parallel-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        if LaunchOptions.saved(defaults) != LaunchOptions() { failures.append("on by default") }
        defaults.set(true, forKey: AppConstants.Terminal.parallelKey)
        if LaunchOptions.saved(defaults) != LaunchOptions(parallel: true) { failures.append("saved choice not read") }
        return result("PA-01b", "병렬 에이전트: aib 1.16 미만·버전 모름이면 보내지 않음 · approval all은 건너뛰기만 끔 · 기본 꺼짐",
                      failures, start)
    }

    /// PA-01c: Continue = the same start line as New Agent (2.11 and before: no
    /// skip-permissions and no model profile), with the prompt as the request.
    static func continueLine() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let prompt = SessionRecords.continuePrompt(sessionID: "claude-1")
        if prompt != "이전 세션 claude-1의 작업을 이어서 진행해주세요. sessions/claude-1.md 파일을 읽고 작업을 계속하세요." { failures.append("prompt: \(prompt)") }
        // What the sheet hands to WorkspaceModel.launch, and what that runs.
        let picked = LaunchOptions(skipPermissions: true, parallel: true)
        let sheet = AgentStart.continuing(HandoffTarget(sessionID: "claude-1", client: "codex"), prompt: prompt, options: picked)
        let profile = ProviderProfile(model: "m")
        let line = sheet?.allowed(approval: .risky, aib: ReleaseVersion("1.16.0")).line(profile: profile)
        if line != "aib start codex --skip-permissions --parallel '--model' 'm' '\(prompt)'" { failures.append("line: \(line ?? "nil")") }
        let strict = sheet?.allowed(approval: .all, aib: ReleaseVersion("1.15.0"))
        if strict?.line(profile: profile) != "aib start codex '--model' 'm' '\(prompt)'" { failures.append("approval: all, aib 1.15") }
        // The Codex guidance question keeps the whole start: request, options, pane title.
        if let strict, CodexGuidance(barrackPath: "/t/b", barrackName: "b", start: strict).start != strict || strict.title != "continue" {
            failures.append("changed over the Codex guidance question")
        }
        for client in SessionRecords.continueClients where HandoffTarget(sessionID: "s", client: client).agent?.rawValue != client {
            failures.append("\(client) cannot be started")
        }
        if AgentStart.continuing(HandoffTarget(sessionID: "s", client: "gemini"), prompt: "p", options: picked) != nil { failures.append("gemini is startable") }
        return result("PA-01c", "이어하기 시작 = 새 에이전트와 같은 옵션·모델 프로필·승인 규칙 + 이전 세션 요청 · Codex 안내 뒤에도 그대로", failures, start)
    }

    /// PA-01d: with an edit open the whole start waits for the question. Asked of
    /// a start that stops before any agent runs (Codex in an `approval: all`
    /// barrack): its own question comes after the edit's, and not on cancel.
    static func startOverAnEdit() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-pa01d-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? "name: pa\napproval: all\n".write(to: directory.appendingPathComponent("agent.yaml"), atomically: true, encoding: .utf8)
        let barrack = Barrack(name: "pa", path: directory.path, description: nil)
        let model = WorkspaceModel(barracks: [barrack], daemon: nil)
        model.selectedBarrackID = barrack.id
        for confirm in [false, true] {
            model.editInProgress = true
            if model.launchAgent(.codex, skipPermissions: false, parallel: false) != nil { failures.append("started over an edit") }
            if !model.isConfirmingNavigation || model.codexGuidance != nil { failures.append("the start went on before the edit's question") }
            if confirm { model.confirmNavigation() } else { model.cancelNavigation(); model.editInProgress = false }
            if (model.codexGuidance != nil) != confirm { failures.append(confirm ? "confirmed, but the start did not go on" : "cancelled, but the start went on") }
        }
        if model.codexGuidance?.start.client != .codex || !model.panes.isEmpty { failures.append("the start after the question: \(model.panes.count) panes") }
        return result("PA-01d", "편집 중 시작: 편집을 버릴지 먼저 묻고, 확인하면 시작 전체(모델 표시·Codex 안내 포함)가 이어지고 취소하면 아무것도 안 함", failures, start)
    }

    private static func result(_ id: String, _ title: String, _ failures: [String], _ start: ContinuousClock.Instant) -> TestResult {
        .make(id, title, status: failures.isEmpty ? .pass : .fail, cause: .app,
              evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }
}
