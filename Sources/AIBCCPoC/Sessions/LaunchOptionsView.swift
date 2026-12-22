import SwiftUI

/// The "병렬 에이전트" checkbox: off and disabled while the installed aib is
/// older than 1.16 or not read yet (it is read here, not only at the app's
/// update check 10 s after launch).
struct ParallelToggle: View {
    @Binding var isOn: Bool
    private let aib = AibUpdate.shared

    var body: some View {
        let supported = ParallelAgents.supported(aib: aib.installed)
        Toggle("병렬 에이전트", isOn: supported ? $isOn : .constant(false))
            .toggleStyle(.checkbox)
            .disabled(!supported)
            .help(ParallelAgents.help(aib: aib.installed))
            .task { if aib.installed == nil { await aib.refreshInstalled() } }
    }
}

/// The start options in a sheet (New Agent, Continue): both checkboxes, then
/// the barrack's approval policy and the model the agent starts with.
struct LaunchOptionsView: View {
    let client: AgentClient
    /// nil: no barrack is selected yet.
    let approval: Approval?
    @Binding var options: LaunchOptions

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            row { toggles }
            row { notes }
        }
        .font(Tokens.Font.body)
    }

    /// Side by side where the sheet is wide enough (Continue), else stacked.
    private func row(@ViewBuilder _ content: () -> some View) -> some View {
        let content = content()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Tokens.Spacing.l) { content }
            VStack(alignment: .leading, spacing: Tokens.Spacing.s) { content }
        }
    }

    @ViewBuilder private var toggles: some View {
        Toggle("권한 확인 건너뛰기 (--skip-permissions)", isOn: approval == .all ? .constant(false) : $options.skipPermissions)
            .disabled(client == .terminal || approval == .all)
        ParallelToggle(isOn: $options.parallel).disabled(client == .terminal)
    }

    @ViewBuilder private var notes: some View {
        if client != .terminal, let approval {
            HStack(spacing: Tokens.Spacing.s) {
                ApprovalBadge(approval: approval)
                if approval == .all {
                    Text(client == .claude ? "plan mode로 시작" : "Codex: 안내만 가능")
                        .font(Tokens.Font.meta).foregroundStyle(client == .claude ? Tokens.textSecondary : Tokens.orange)
                }
            }
        }
        if ProviderProfiles.clients.contains(client) {
            HStack(spacing: Tokens.Spacing.s) {
                Text("모델: \(ProviderProfiles.summary(ProviderProfiles.load(client)))")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
                SettingsLink { Text("설정에서 변경") }.font(Tokens.Font.meta).buttonStyle(.link)
            }
        }
    }
}
