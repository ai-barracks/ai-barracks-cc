import Observation
import SwiftUI

/// Conversation sizes by target ID, for the agents on screen.
@MainActor
@Observable
final class ContextStore {
    private(set) var usage: [String: ContextUsage] = [:]
    @ObservationIgnored private let reader: ContextReader

    init(reader: ContextReader = ContextReader()) { self.reader = reader }

    func refresh(_ targets: [ContextTarget]) async {
        let read = await reader.read(targets)
        if !Task.isCancelled, read != usage { usage = read }
    }
}

/// What a row or a pane header shows of one agent.
struct AgentContext: Equatable {
    let usage: ContextUsage
    /// While it works (or when nobody says whether it does) only the size.
    let isWorking: Bool
}

extension WorkspaceModel {
    /// The selected barrack's live agents, in this app's terminals or not,
    /// and Codex terminals aib hears nothing of.
    var contextTargets: [ContextTarget] {
        guard let barrack = selectedBarrack else { return [] }
        let live = liveness.sessions(of: barrack.id).filter { $0.pidState != .dead }
        let reported = live.compactMap { session in
            ContextTarget.source(of: session, barrackPath: barrack.path).map {
                ContextTarget(id: contextID(session, in: barrack), source: $0, pid: session.pid,
                              paneRoot: pane(running: session, in: barrack.id)?.processID)
            }
        }
        let silent = panes.filter { $0.agent == .codex && !$0.hasExited && liveSession(of: $0) == nil }.map { pane in
            ContextTarget(id: pane.id.uuidString, source: .codex(session: nil, barrackPath: barrack.path), pid: 0, paneRoot: pane.processID)
        }
        return reported + silent
    }

    func context(of session: LiveSession, in barrack: Barrack) -> AgentContext? {
        contexts.usage[contextID(session, in: barrack)].map { AgentContext(usage: $0, isWorking: session.state.isRunning) }
    }

    func context(of pane: TerminalPane, session: LiveSession?) -> AgentContext? {
        guard !pane.hasExited, let barrack = selectedBarrack else { return nil }
        if let session { return context(of: session, in: barrack) }
        return contexts.usage[pane.id.uuidString].map { AgentContext(usage: $0, isWorking: true) }
    }

    private func contextID(_ session: LiveSession, in barrack: Barrack) -> String { "\(barrack.id)|\(session.id)" }
}

/// "문맥 182K · 12분 쉼". Its colour is the text's around it: a fact, not a warning.
struct ContextLabel: View {
    let context: AgentContext
    var prefix = ""

    var body: some View {
        TimelineView(.periodic(from: .now, by: AppConstants.Context.clock)) { timeline in
            Text(prefix + context.usage.text(isWorking: context.isWorking, now: timeline.date))
                .monospacedDigit().lineLimit(1)
        }
        .help(ContextUsage.help)
    }
}

extension View {
    /// Keeps the sizes current while this view is on screen.
    func readsContexts(of workspace: WorkspaceModel) -> some View {
        task(id: workspace.selectedBarrackID) {
            while !Task.isCancelled {
                await workspace.contexts.refresh(workspace.contextTargets)
                try? await Task.sleep(for: AppConstants.Context.refresh)
            }
        }
    }
}
