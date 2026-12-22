import Foundation

extension WorkspaceModel {
    /// ⌘N: a new pane running `aib start <client>` in the selected barrack.
    /// It takes an empty slot or the focused one; the layout stays as set.
    /// A missing claude/codex is offered for install by aib in the pane.
    ///
    /// A barrack with `approval: all` (aib 1.9.0): never --skip-permissions
    /// (aib refuses it there); Claude starts in plan mode (aib start adds
    /// it). Codex has no documented switch for plan mode, so the first Codex
    /// in such a barrack waits for the user to confirm it is guidance only
    /// (`codexGuidance`, asked once per barrack) and this returns nil.
    /// `task` is the agent's first request (learning mode: the explicit skill
    /// call; Continue: the previous session). `title` and `directory` are
    /// Continue's: the pane's name, and the barrack its sheet was opened in.
    @discardableResult
    func launchAgent(_ client: AgentClient, skipPermissions: Bool, parallel: Bool = false, task: String? = nil,
                     title: String? = nil, directory: String? = nil) -> TerminalPane? {
        guard AgentClient.launchable.contains(client) else { return nil }
        let approval = directory.map { ApprovalCache.shared.approval(barrackPath: $0) } ?? selectedApproval
        let options = LaunchOptions(skipPermissions: skipPermissions, parallel: parallel)
            .allowed(approval: approval, aib: AibUpdate.shared.installed)
        if client == .codex, approval == .all, let barrack = selectedBarrack, !CodexGuidance.acknowledged(barrack.path) {
            codexGuidance = CodexGuidance(barrackPath: barrack.path, barrackName: barrack.name, task: task, parallel: options.parallel)
            return nil
        }
        let profile = ProviderProfiles.load(client)
        let pane = openPane(title: title ?? client.label,
                            command: AgentLauncher.command(for: client, skipPermissions: options.skipPermissions, parallel: options.parallel,
                                                           profile: profile, task: task),
                            directory: directory,
                            userCommand: AgentLauncher.start(client, skipPermissions: options.skipPermissions, parallel: options.parallel,
                                                             profile: profile, task: task),
                            agent: client == .terminal ? nil : client)
        if client == .codex, let pane, let barrack = selectedBarrackID { watchCodexHooks(pane, in: barrack) }
        let codexConfigModel = AgentModel.usesCodexConfig(client: client, profile: profile) ? AgentModel.codexConfigModel() : nil
        pane?.modelLabel = AgentModel.label(client: client, profile: profile, codexConfigModel: codexConfigModel)
        if codexConfigModel != nil, let barrack = selectedBarrackID { checkCodexModel(in: barrack) }
        return pane
    }

    /// aib 1.12: a Codex agent on config.toml's model gets one notice per app
    /// run when the account has no such model (aib doctor checks the list).
    private func checkCodexModel(in barrack: Barrack.ID) {
        guard !AgentModel.checked else { return }
        AgentModel.checked = true
        Task { @MainActor [weak self] in
            guard let doctor = await AibSetup.doctor(), let notice = AgentModel.notice(doctor), let self else { return }
            self.notices.post(AppNotice(kind: .panes, title: notice.title, body: notice.body, actionLabel: nil,
                                        barrackID: barrack, sessionID: nil))
        }
    }

    /// Codex reports to aib only through hooks it trusts. A Codex pane with
    /// no aib state after a while gets one hint per app run: install them,
    /// or trust them in /hooks (2026-11-25: Codex agents showed no state and
    /// 정리하고 닫기 could not close them).
    private func watchCodexHooks(_ pane: TerminalPane, in barrack: Barrack.ID) {
        guard !CodexHookHint.shown else { return }
        let barrackPath = barracks.first { $0.id == barrack }?.path
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: AppConstants.CodexHooks.hintDelay)
            guard let self, !CodexHookHint.shown, !pane.hasExited, self.liveSession(of: pane, in: barrack) == nil else { return }
            CodexHookHint.shown = true
            let hint = CodexHookHint.message(installed: CodexHookHint.installed(barrackPath: barrackPath))
            self.notices.post(AppNotice(kind: .panes, title: hint.title, body: hint.body, actionLabel: nil,
                                        barrackID: barrack, sessionID: nil))
        }
    }
}

/// The selected barrack's approval policy (agent.yaml), re-read only when
/// the file changes (the Agents bar asks on every redraw).
extension WorkspaceModel {
    var selectedApproval: Approval {
        guard let path = selectedBarrack?.path else { return .risky }
        return ApprovalCache.shared.approval(barrackPath: path)
    }

    /// The user confirmed Codex is guidance only in this barrack: remember, start.
    func confirmCodexGuidance() {
        guard let request = codexGuidance else { return }
        codexGuidance = nil
        CodexGuidance.acknowledge(request.barrackPath)
        guard selectedBarrack?.path == request.barrackPath else { return }
        _ = launchAgent(.codex, skipPermissions: false, parallel: request.parallel, task: request.task)
    }
}

@MainActor
final class ApprovalCache {
    static let shared = ApprovalCache()
    private var entries: [String: (modified: Date, approval: Approval)] = [:]

    func approval(barrackPath: String) -> Approval {
        let file = barrackPath + "/agent.yaml"
        let modified = (try? FileManager.default.attributesOfItem(atPath: file))?[.modificationDate] as? Date ?? .distantPast
        if let entry = entries[barrackPath], entry.modified == modified { return entry.approval }
        let approval = Approval.of(barrackPath: barrackPath)
        entries[barrackPath] = (modified, approval)
        return approval
    }
}

/// A Codex start waiting for "guidance only" to be confirmed (`approval: all`).
struct CodexGuidance: Identifiable, Equatable {
    let barrackPath: String
    let barrackName: String
    /// The first request to start Codex with once the user confirms (learning mode).
    var task: String? = nil
    var parallel = false
    var id: String { barrackPath }

    static let key = "codexGuidanceAcknowledged"
    static let title = "Codex는 실행 전 승인을 안내만 합니다"
    static let message = "이 배럭은 모든 실행 요청 전에 계획과 승인을 요구합니다(agent.yaml approval: all). Claude는 plan mode로 시작해 실제로 멈추지만, Codex에는 plan mode를 기본으로 켜는 공식 설정이 없어 세션 시작 안내([AIB POLICY])로만 전합니다. 이 배럭에서 Codex를 계속 쓸까요? (배럭마다 한 번만 묻습니다)"

    static func acknowledged(_ path: String, defaults: UserDefaults = .standard) -> Bool {
        (defaults.stringArray(forKey: key) ?? []).contains(path)
    }

    static func acknowledge(_ path: String, defaults: UserDefaults = .standard) {
        let current = defaults.stringArray(forKey: key) ?? []
        if !current.contains(path) { defaults.set(current + [path], forKey: key) }
    }
}

/// What to tell a user whose Codex reports nothing to aib.
enum CodexHookHint {
    @MainActor static var shown = false
    static let command = "aib hook native codex"

    /// aib's handler is in Codex's user hooks, or in the barrack's own.
    static func installed(barrackPath: String?, home: URL = CodexTranscript.home) -> Bool {
        let files = [home.appendingPathComponent("hooks.json")]
            + (barrackPath.map { [URL(fileURLWithPath: $0).appendingPathComponent(".codex/hooks.json")] } ?? [])
        return files.contains { file in
            guard let data = try? Data(contentsOf: file),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let hooks = json["hooks"] as? [String: Any] else { return false }
            return hooks.values.contains { entries in
                (entries as? [[String: Any]] ?? []).contains { entry in
                    (entry["hooks"] as? [[String: Any]] ?? []).contains { $0["command"] as? String == command }
                }
            }
        }
    }

    static func message(installed: Bool) -> (title: String, body: String) {
        installed
            ? ("Codex hook 승인이 필요합니다",
               "Codex가 aib에 상태를 알리지 않습니다. 이 Codex에서 /hooks를 입력하고 '\(command)'를 신뢰하세요(한 번이면 모든 배럭). 그 뒤 새로 띄운 Codex부터 작업 중·완료가 보입니다.")
            : ("Codex hook이 없습니다",
               "Codex가 aib에 상태를 알리지 않습니다. 배럭에서 aib sync(또는 aib hooks codex install --user)로 설치한 뒤, Codex에서 /hooks로 한 번 신뢰하세요.")
    }
}
