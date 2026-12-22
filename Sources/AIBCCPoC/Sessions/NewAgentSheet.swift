import SwiftUI

/// ⌘N sheet (spec §7): client → options → Enter.
struct NewAgentSheet: View {
    let workspace: WorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State private var client: AgentClient = .claude
    /// 병렬 에이전트 starts from the Agents bar's checkbox; skip-permissions stays off here.
    @State private var options = LaunchOptions(parallel: LaunchOptions.saved().parallel)
    @State private var full = false

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.l) {
            Text("새 에이전트").font(Tokens.Font.title)
            Text(workspace.selectedBarrack.map { "\($0.name) 배럭에서 시작" } ?? "배럭을 먼저 선택하세요")
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            Picker("클라이언트", selection: $client) {
                ForEach(AgentClient.launchable) { Label($0.label, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            LaunchOptionsView(client: client, approval: workspace.selectedBarrack == nil ? nil : workspace.selectedApproval, options: $options)
            if full {
                Text("터미널 4개가 모두 사용 중입니다. pane 하나를 닫거나 다른 배럭에서 시작하세요.")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.orange)
            }
            HStack {
                Spacer()
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("시작") {
                    // Waiting for "leave the open edit?" is not a full grid.
                    // Waiting for Codex's "guidance only" answer is not a full grid either.
                    if workspace.launchAgent(client, skipPermissions: options.skipPermissions, parallel: options.parallel) != nil || workspace.isConfirmingNavigation
                        || workspace.codexGuidance != nil {
                        dismiss()
                    } else {
                        full = true
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(workspace.selectedBarrack == nil)
            }
        }
        .padding(Tokens.Spacing.l * 1.5)
        .frame(width: 420)
    }
}
