import SwiftUI

/// Barrack ▸ Info: "템플릿 점검" (aib 1.13 `aib barracks audit`), read from
/// the same scan as the Status column. Each open gap has one button to the
/// screen that already fixes it; agents only propose, the person adopts.
struct BarrackAuditSection: View {
    let workspace: WorkspaceModel
    let barrack: Barrack
    @AppStorage(AppConstants.Terminal.skipPermissionsKey) private var skipPermissions = false
    @AppStorage(AppConstants.Terminal.parallelKey) private var parallel = false

    var body: some View {
        switch workspace.maintenance.audit(for: barrack) {
        case nil:
            Section("템플릿 점검") {
                Text(workspace.maintenance.isScanning(barrack) ? "점검 중…" : "Status 열의 다시 점검으로 읽습니다")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
            }
        case let .failure(failure):
            Section("템플릿 점검") {
                Text(failure.message).font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            }
        case let .success(audit):
            Section {
                if audit.todo.isEmpty {
                    Text("이 배럭은 지금 aib의 템플릿 기능을 모두 씁니다").foregroundStyle(Tokens.textSecondary)
                }
                ForEach(audit.todo) { item in row(item, audit: audit) }
                ForEach(audit.info) { item in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(Tokens.Font.meta)
                        if let detail = item.detailText {
                            Text(detail).font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary).lineLimit(2)
                        }
                    }
                    .help(item.why)
                }
            } header: {
                Text("템플릿 점검 — \(audit.headline)")
            } footer: {
                if let barrackVersion = audit.aibVersion.barrack, barrackVersion != audit.aibVersion.current {
                    Text("마지막 sync aib \(barrackVersion) · 지금 aib \(audit.aibVersion.current)")
                        .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                }
            }
        }
    }

    private func row(_ item: BarrackAudit.Item, audit: BarrackAudit) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: Tokens.Spacing.s) {
                Image(systemName: "diamond").foregroundStyle(Tokens.orange)
                Text(item.title).font(Tokens.Font.bodyMedium)
                Text(item.stateLabel).font(Tokens.Font.meta).foregroundStyle(Tokens.orange)
                if item.new, let since = item.since {
                    Text("aib \(since)에서 생김").font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                }
            }
            Text(item.why).font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary).lineLimit(2)
            if let detail = item.detailText {
                Text(detail).font(.system(size: 10.5).monospaced()).foregroundStyle(Tokens.textTertiary).lineLimit(2)
            }
            HStack(spacing: Tokens.Spacing.s) {
                if let title = item.route.buttonTitle, item.route != .agent {
                    Button(title) { workspace.openAuditRoute(item.route, barrack: barrack, request: audit.request) }
                }
                if item.fix.agent, audit.request != nil {
                    Menu(BarrackAuditRoute.agent.buttonTitle ?? "") {
                        ForEach(AgentClient.agents) { client in
                            Button(client.label) {
                                workspace.openAuditRoute(.agent, barrack: barrack, request: audit.request,
                                                         client: client, skipPermissions: skipPermissions, parallel: parallel)
                            }
                        }
                    }
                    .fixedSize()
                    .help("에이전트가 이 폴더를 읽고 빈 곳마다 안을 냅니다. 파일은 고른 안만 반영합니다.")
                }
            }
            .controlSize(.small)
        }
        .padding(.vertical, 2)
    }
}

extension WorkspaceModel {
    /// Where an audit item is fixed (RFC v1.13 §5). Only for the selected
    /// barrack: the panel shows that barrack's audit.
    func openAuditRoute(_ route: BarrackAuditRoute, barrack: Barrack, request: String?,
                        client: AgentClient = .claude, skipPermissions: Bool = false, parallel: Bool = false) {
        guard selectedBarrack?.id == barrack.id else { return }
        switch route {
        case .sync, .growthPolicy:
            if let command = BarrackAuditClient.paneCommand(route) {
                runInPane(title: route == .sync ? "Sync - \(barrack.name)" : "교정 정책 - \(barrack.name)", command: command)
            }
        case .soul, .agentYaml:
            let file = barrack.url.appendingPathComponent(route == .soul ? "SOUL.md" : "agent.yaml")
            navigate { [weak self] in
                self?.pendingDocument = file
                self?.pendingStructuredEdit = true
                self?.destination = .rules
            }
        case .agent:
            guard let request else { return }
            if launchAgent(client, skipPermissions: skipPermissions, parallel: parallel, task: request) != nil { destination = .sessions }
        case .gitInit:
            navigate { [weak self] in self?.destination = .git }
        case .none:
            break
        }
    }
}
