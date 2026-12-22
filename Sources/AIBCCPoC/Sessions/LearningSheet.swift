import SwiftUI

/// ⌘⇧L (learning) or ⌘K "깊게 시작" (deepen): text and client → a new pane
/// whose agent starts with the skill.
struct LearningSheet: View {
    let workspace: WorkspaceModel
    var skill: StarterSkill = .learning
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppConstants.Terminal.skipPermissionsKey) private var skipPermissions = false
    @AppStorage(AppConstants.Terminal.parallelKey) private var parallel = false
    @State private var topic = ""
    @State private var client = AgentClient.claude

    var body: some View {
        let available = workspace.selectedBarrack.map { skill.available(barrackPath: $0.path) } ?? false
        VStack(alignment: .leading, spacing: Tokens.Spacing.l) {
            Text(skill.title).font(Tokens.Font.title)
            Text(skill.blurb)
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            TextField(skill.placeholder, text: $topic, axis: .vertical).lineLimit(2...4)
            Picker("에이전트", selection: $client) {
                ForEach(AgentClient.agents) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            if workspace.selectedBarrack != nil, !available {
                Text(skill.unavailable)
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            }
            HStack {
                Spacer()
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("시작") {
                    _ = workspace.launchAgent(client, skipPermissions: skipPermissions, parallel: parallel,
                                              task: skill.firstRequest(topic, client: client))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!StarterSkill.canStart(text: topic, barrackSelected: workspace.selectedBarrack != nil, available: available))
            }
        }
        .padding(Tokens.Spacing.l * 1.5)
        .frame(width: 460)
    }
}
