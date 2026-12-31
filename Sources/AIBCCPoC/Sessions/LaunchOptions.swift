import Foundation

/// What the user picked for an agent about to start: the Agents bar's two
/// checkboxes, also shown (starting from the bar's values) in the New Agent and
/// Continue sheets.
struct LaunchOptions: Equatable, Sendable {
    /// `aib start --skip-permissions`.
    var skipPermissions = false
    /// `aib start --parallel` (aib 1.16): this session is asked to split
    /// independent work across subagents.
    var parallel = false

    /// The Agents bar's checkboxes (both off until the user turns them on).
    static func saved(_ defaults: UserDefaults = .standard) -> LaunchOptions {
        LaunchOptions(skipPermissions: defaults.bool(forKey: AppConstants.Terminal.skipPermissionsKey),
                      parallel: defaults.bool(forKey: AppConstants.Terminal.parallelKey))
    }

    /// What may be sent: `approval: all` never skips permissions (aib refuses
    /// it), and an aib before 1.16 stops at an option it does not know.
    func allowed(approval: Approval, aib: ReleaseVersion?) -> LaunchOptions {
        LaunchOptions(skipPermissions: skipPermissions && approval != .all,
                      parallel: parallel && ParallelAgents.supported(aib: aib))
    }
}

/// One agent start as the user asked for it. New Agent, Continue and the Codex
/// guidance question all hand this over whole, so no option is lost on the way.
struct AgentStart: Equatable, Sendable {
    let client: AgentClient
    var options = LaunchOptions()
    /// The agent's first request.
    var task: String? = nil
    /// The pane's title; nil: the client's name.
    var title: String? = nil
    /// The session it goes on from, looked at again when the agent starts: a
    /// question (Codex's guidance, an unsaved edit) can come between.
    var source: ContinueRequest? = nil

    /// History › Continue. nil: a client the app no longer starts (Gemini).
    static func continuing(_ target: HandoffTarget, prompt: String, options: LaunchOptions, barrack: String? = nil) -> AgentStart? {
        target.agent.map { client in
            AgentStart(client: client, options: options, task: prompt, title: "continue", source: barrack.map { ContinueRequest(target: target, barrack: $0) })
        }
    }

    func allowed(approval: Approval, aib: ReleaseVersion?) -> AgentStart {
        AgentStart(client: client, options: options.allowed(approval: approval, aib: aib), task: task, title: title, source: source)
    }

    /// The `aib start …` line; nil for a plain shell.
    func line(profile: ProviderProfile) -> String? {
        AgentLauncher.start(client, skipPermissions: options.skipPermissions, parallel: options.parallel, profile: profile, task: task)
    }

    /// `line` as the pane runs it.
    func command(profile: ProviderProfile) -> String? {
        AgentLauncher.command(for: client, skipPermissions: options.skipPermissions, parallel: options.parallel, profile: profile, task: task)
    }
}

/// "병렬 에이전트" (aib 1.16.0 `aib start --parallel`).
enum ParallelAgents {
    static let minimumAib = "1.16.0"

    static func supported(aib: ReleaseVersion?) -> Bool {
        guard let aib, let minimum = ReleaseVersion(minimumAib) else { return false }
        return aib >= minimum
    }

    static func help(aib: ReleaseVersion?) -> String {
        guard supported(aib: aib) else {
            return "병렬 에이전트는 aib \(minimumAib) 이상이 필요합니다 (지금 \(aib?.description ?? "버전 확인 중"))"
        }
        return "나눌 수 있는 조사·구현·검토를 서브에이전트로 동시에 하도록 요청하며 시작 (aib start --parallel). 요청이지 강제가 아니고, 사용량이 더 빨리 줄 수 있습니다"
    }
}
