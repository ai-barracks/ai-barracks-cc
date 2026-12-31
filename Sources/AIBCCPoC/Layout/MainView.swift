import SwiftUI

/// Thin 3-column skeleton: barracks (left) · terminal grid (center) ·
/// artifact .md viewer (right inspector, the user's preferred side).
struct MainView: View {
    @Bindable var workspace: WorkspaceModel
    let artifacts: ArtifactStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        NavigationSplitView {
            BarrackSidebar(workspace: workspace)
                .navigationSplitViewColumnWidth(
                    min: AppConstants.Layout.sidebarMinWidth,
                    ideal: AppConstants.Layout.sidebarMinWidth + 40
                )
        } detail: {
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    center
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if workspace.isArtifactPanelVisible {
                        OutputsColumn(workspace: workspace, artifacts: artifacts, available: proxy.size.width)
                    }
                }
            }
        }
        .toolbar { toolbarContent }
        .sheet(isPresented: $workspace.isNewAgentSheetPresented) { NewAgentSheet(workspace: workspace) }
        .sheet(isPresented: $workspace.isCouncilSheetPresented) { CouncilSheet(workspace: workspace) }
        .sheet(isPresented: $workspace.isLearningSheetPresented) { LearningSheet(workspace: workspace) }
        .sheet(isPresented: $workspace.isDeepenSheetPresented) { LearningSheet(workspace: workspace, skill: .deepen) }
        .sheet(isPresented: $workspace.isSyncSheetPresented) {
            BarrackSyncSheet(workspace: workspace,
                             model: BarrackSyncModel(barracks: workspace.barracks, cliVersion: workspace.health?.cliVersion ?? ""))
        }
        .sheet(isPresented: $workspace.isUsageSheetPresented) { UsageSheet() }
        .alert("편집 중입니다", isPresented: Binding(get: { workspace.isConfirmingNavigation },
                                                set: { if !$0 { workspace.cancelNavigation() } })) {
            Button("편집 버리고 이동", role: .destructive) { workspace.confirmNavigation() }
            Button("계속 편집", role: .cancel) { workspace.cancelNavigation() }
        } message: {
            Text("저장하지 않은 편집이 있습니다.")
        }
        .sheet(isPresented: $workspace.isPalettePresented) { CommandPalette(workspace: workspace) }
        .sheet(isPresented: $workspace.isFirstRunPresented) { FirstRunSheet() }
        .alert(CodexGuidance.title, isPresented: Binding(get: { workspace.codexGuidance != nil },
                                                         set: { if !$0 { workspace.codexGuidance = nil } })) {
            Button("Codex 시작") { workspace.confirmCodexGuidance() }
            Button("취소", role: .cancel) { workspace.codexGuidance = nil }
        } message: {
            Text(CodexGuidance.message)
        }
        .overlay(alignment: .topTrailing) { ToastStack(workspace: workspace) }
        .sheet(item: $workspace.quickCommandDraft) { draft in QuickCommandSheet(workspace: workspace, draft: draft) }
        .sheet(item: $workspace.continueRequest) { request in
            HandoffSheet(workspace: workspace, target: request.target, barrack: request.barrack)
        }
        .modifier(QuickCommandPrompts(workspace: workspace))
        .modifier(CloseRequestDialog(workspace: workspace))
        .modifier(UpdatePrompt())
        .navigationTitle(workspace.selectedBarrack?.name ?? "AIBCC")
        .navigationSubtitle(workspace.destination.label)
        .onChange(of: workspace.selectedBarrackID, initial: true) {
            artifacts.watch(root: workspace.selectedBarrack?.url)
        }
        .task {
            workspace.showMainWindow = { openWindow(id: "main") }
            ShortcutCenter.install(workspace: workspace)
            AppUpdater.shared.startAutomaticChecks()
            await FirstRunSheet.offerIfNeeded(workspace)
            await SelfTestLauncher.runIfRequested(workspace: workspace, artifacts: artifacts)
        }
    }

    private var center: some View {
        CenterView(workspace: workspace, artifacts: artifacts)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("레이아웃", selection: layoutBinding) {
                ForEach(PaneLayout.allCases) { preset in
                    Image(systemName: preset.symbol).help(preset.title).tag(preset)
                }
            }
            .pickerStyle(.segmented)
            .help("터미널 분할")
            .disabled(workspace.destination != .sessions)
        }
        ToolbarItem(placement: .primaryAction) {
            TerminalListMenu(workspace: workspace)
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                workspace.isArtifactPanelVisible.toggle()
            } label: {
                Image(systemName: "doc.richtext")
            }
            .help("Outputs 패널")
        }
    }

    private var layoutBinding: Binding<PaneLayout> {
        Binding(
            get: { workspace.layout },
            set: { workspace.setLayout($0) }
        )
    }
}

/// The detail column's content for the current destination. Its minimum
/// width must stay within `Layout.detailMinWidth` (LY-01).
struct CenterView: View {
    @Bindable var workspace: WorkspaceModel
    let artifacts: ArtifactStore
    @AppStorage(AppConstants.Terminal.agentListShownKey) private var agentListShown = true

    /// Terminals leave the hierarchy while a document is shown; panes keep
    /// their views and shells (same as a barrack switch, WS-01).
    var body: some View {
        if workspace.destination == .sessions || workspace.selectedBarrack == nil {
            VStack(spacing: 0) {
                if workspace.selectedBarrack != nil {
                    AgentBar(workspace: workspace)
                    Divider()
                }
                ListDetailSplit(widthKey: AppConstants.Terminal.agentListWidthKey,
                                defaultWidth: AppConstants.Terminal.agentListWidth,
                                showsList: workspace.selectedBarrack != nil && agentListShown && !workspace.panes.isEmpty,
                                detailMinWidth: AppConstants.Terminal.gridMinWidthBesideList, foldsList: true) {
                    AgentListView(workspace: workspace)
                } detail: {
                    TerminalGridView(workspace: workspace)
                }
            }
            .readsContexts(of: workspace)
        } else if workspace.destination == .barrack {
            BarrackView(workspace: workspace, changes: artifacts.fileEvents)
        } else if let barrack = workspace.selectedBarrack, workspace.destination == .history {
            HistoryDestinationView(workspace: workspace, barrack: barrack, changes: artifacts.fileEvents)
        } else if let barrack = workspace.selectedBarrack, workspace.destination == .files {
            FilesView(workspace: workspace, barrack: barrack, changes: artifacts.fileEvents)
        } else if let barrack = workspace.selectedBarrack, workspace.destination == .git {
            GitView(workspace: workspace, barrack: barrack, changes: artifacts.fileEvents)
        } else if let barrack = workspace.selectedBarrack, workspace.destination == .skills {
            SkillsView(barrack: barrack, changes: artifacts.fileEvents,
                       pending: Binding(get: { workspace.pendingDocument }, set: { workspace.pendingDocument = $0 }),
                       pendingEdit: Binding(get: { workspace.pendingStructuredEdit }, set: { workspace.pendingStructuredEdit = $0 }))
        } else if let barrack = workspace.selectedBarrack {
            DocumentView(barrack: barrack, destination: workspace.destination,
                         startCouncil: { workspace.isCouncilSheetPresented = true },
                         changes: artifacts.fileEvents,
                         pending: Binding(get: { workspace.pendingDocument }, set: { workspace.pendingDocument = $0 }),
                         pendingEdit: Binding(get: { workspace.pendingStructuredEdit }, set: { workspace.pendingStructuredEdit = $0 }),
                         editInProgress: Binding(get: { workspace.editInProgress }, set: { workspace.editInProgress = $0 }),
                         discardRevision: workspace.discardRevision,
                         openSession: { workspace.openSessionRecord($0) })
        }
    }

}
