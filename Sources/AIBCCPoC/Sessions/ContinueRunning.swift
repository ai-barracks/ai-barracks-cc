import SwiftUI

/// "이어받아 새로 시작" beside a conversation's size (CX-02): the same sheet as
/// History › Continue, for a conversation that still runs. A long one is sent
/// again with every request, and until now the size stood there with nothing
/// to do about it: its terminal had to be closed first. Nothing starts and
/// nothing closes by itself, and the app does not say when to use it.
struct ContinueRequest: Identifiable, Equatable {
    let target: HandoffTarget
    /// The session's barrack: the sheet reads and writes there.
    let barrack: String
    var id: String { barrack + "|" + target.id }
}

extension HandoffTarget {
    /// nil: it works, is about to close, has ended, or the app cannot tell
    /// whose conversation it is.
    static func running(_ session: LiveSession, hasContext: Bool, isWrappingUp: Bool) -> HandoffTarget? {
        guard hasContext, !isWrappingUp, !session.state.isRunning, session.pidState != .dead, session.movedTo == nil,
              let client = session.client else { return nil }
        return HandoffTarget(sessionID: session.id, client: client.rawValue, isRunning: true)
    }

    /// The summary comes from the session's record, and an agent that was not
    /// asked to finish may not have written the last of it.
    static let runningNote = "세션 기록에 적힌 것만 넘어갑니다. 아래 Log에 최근 작업이 없으면 먼저 그 에이전트에게 적어 달라고 하세요. 지금 대화는 닫지 않습니다."
}

extension LiveSession {
    /// The client whose hook reports it; nil: one the app does not start.
    var client: AgentClient? {
        switch source {
        case "claude_hook": .claude
        case "codex_hook": .codex
        default: nil
        }
    }
}

extension WorkspaceModel {
    /// `pane`: where it runs, when the caller knows (else looked up).
    func continueTarget(of session: LiveSession, in barrack: Barrack, pane known: TerminalPane? = nil) -> HandoffTarget? {
        let pane = known ?? pane(running: session, in: barrack.id)
        return .running(session, hasContext: context(of: session, in: barrack) != nil, isWrappingUp: pane.map { wrapUps[$0.id] != nil } ?? false)
    }

    /// The button's action for the agent in a pane; nil: no button.
    func continueAction(of pane: TerminalPane, session: LiveSession?) -> (() -> Void)? {
        guard !pane.hasExited, let session, let barrack = selectedBarrack, let target = continueTarget(of: session, in: barrack, pane: pane) else { return nil }
        return { [weak self] in self?.continueRunning(target, in: barrack) }
    }

    func continueRunning(_ target: HandoffTarget, in barrack: Barrack) {
        continueRequest = ContinueRequest(target: target, barrack: barrack.path)
    }
}

struct ContinueButton: View {
    /// Only the icon (a slot's header).
    var isCompact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if isCompact {
                Image(systemName: Self.icon)
            } else {
                Label(Self.title, systemImage: Self.icon).lineLimit(1)
            }
        }
        .buttonStyle(.borderless)
        .font(Tokens.Font.meta)
        .help(Self.help)
        .accessibilityLabel(Self.title)
    }

    static let icon = "arrow.turn.up.right"
    static let title = "이어받아 새로 시작…"
    static let help = "이 세션의 기록 요약과 관련 근거를 골라 새 대화로 이어 갑니다. 먼저 확인 창이 열리고, 지금 대화는 닫지 않습니다."
}
