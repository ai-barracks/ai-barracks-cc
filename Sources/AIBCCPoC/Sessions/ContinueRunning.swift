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
    /// whose conversation it is. A Codex session that ended is `done` in a
    /// server that lives on: the event tells. `isWrappingUp` is asked last
    /// (it may walk the process tree).
    static func running(_ session: LiveSession, hasContext: Bool, isWrappingUp: @autoclosure () -> Bool) -> HandoffTarget? {
        guard hasContext, [.done, .idle, .blocked].contains(session.state), session.pidState == .alive, session.event != "SessionEnd",
              session.movedTo == nil, session.hasRecord, let client = session.client, !isWrappingUp() else { return nil }
        return HandoffTarget(sessionID: session.id, client: client.rawValue, runID: session.runID)
    }

    /// The summary comes from the session's record, and an agent that was not
    /// asked to finish may not have written the last of it.
    static let runningNote = "대화 내용은 넘어가지 않습니다. '시작'은 세션 기록의 요약, 검색어, 아래에서 고른 근거를 전달하고, '기존 방식'은 세션 기록 전체를 읽게 합니다. Log에 최근 작업이 없으면 먼저 그 에이전트에게 적어 달라고 하세요. 지금 대화는 닫지 않습니다."
    static let refusedTitle = "이어받아 시작하지 않았습니다"
    static let noRecordNote = "세션 파일이 없어 이어받을 수 없습니다."
    static let changedNote = "그 에이전트가 다시 일하고 있거나 정리 중이거나 끝나서 시작하지 않았습니다. 쉬고 있을 때 다시 시작하세요. 이미 끝난 세션은 History의 Continue로 이어 갑니다."
    static let otherConversationNote = "그 에이전트가 다른 대화로 넘어가서 시작하지 않았습니다. 이 창을 닫고 단추를 다시 누르세요."
    static let otherBarrackNote = "선택한 배럭이 바뀌어 시작하지 않았습니다. 이 세션의 배럭에서 다시 이어가세요."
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

    /// Whether it is the session of the terminal with this root process. For
    /// Codex only aib's note says so, never the pid (see `launcher`).
    func isIn(terminal root: pid_t?, isDescendant: (pid_t, pid_t) -> Bool = { ProcessTree.isDescendant($0, of: $1) }) -> Bool {
        let process = client == .codex ? launcher : pid
        guard let root, root > 0, process > 0 else { return false }
        return isDescendant(process, root)
    }

    /// Whether its Codex window went on to another conversation: on a shared
    /// server aib files a /new as a session of its own, without a note, and
    /// this one stays `done` with the window's. Any that began in the same
    /// server after this one last spoke could be it.
    func mayHaveGoneOn(among sessions: [LiveSession]) -> Bool {
        sessions.contains {
            $0.client == .codex && $0.id != id && $0.launcher == 0 && $0.pid == pid && $0.pidState == .alive && $0.event != "SessionEnd"
                && ($0.runStart ?? $0.updatedAt) > updatedAt
        }
    }

    /// aib's run ID starts with the second the conversation began.
    private var runStart: Int? { runID.split(separator: "-").first.flatMap { Int($0) } }

    /// Whether one of the terminals about to close is this one's. A Codex
    /// session without a note could be in any of them.
    func isClosing(in terminals: [pid_t?], isDescendant: (pid_t, pid_t) -> Bool = { ProcessTree.isDescendant($0, of: $1) }) -> Bool {
        if client == .codex, launcher == 0 { return !terminals.isEmpty }
        return terminals.contains { isIn(terminal: $0, isDescendant: isDescendant) }
    }
}

extension WorkspaceModel {
    func continueTarget(of session: LiveSession, in barrack: Barrack) -> HandoffTarget? {
        .running(session, hasContext: context(of: session, in: barrack) != nil, isWrappingUp: isWrappingUp(session, in: barrack))
    }

    /// The button's action for the agent in a pane; nil: no button.
    func continueAction(of pane: TerminalPane, session: LiveSession?) -> (() -> Void)? {
        guard !pane.hasExited, let barrack = selectedBarrack,
              let session = session.flatMap({ $0.client == .codex ? nil : $0 }) ?? codexSession(in: pane, of: barrack),
              let target = continueTarget(of: session, in: barrack) else { return nil }
        return { [weak self] in self?.continueRunning(target, in: barrack) }
    }

    func continueRunning(_ target: HandoffTarget, in barrack: Barrack) {
        continueRequest = ContinueRequest(target: target, barrack: barrack.path)
    }

    /// Why the next agent must not start now; nil: go on. While the sheet (or
    /// Codex's question after it) is open, the barrack can change, and a running
    /// agent can go back to work or start another conversation (a new run).
    func continueProblem(_ target: HandoffTarget, barrack path: String) -> String? {
        guard let barrack = selectedBarrack, barrack.path == path else { return HandoffTarget.otherBarrackNote }
        guard target.isRunning else { return nil }
        guard let session = LivenessReader.read(barrackPath: path).first(where: { $0.id == target.sessionID }) else { return HandoffTarget.changedNote }
        if HandoffTarget.running(session, hasContext: true, isWrappingUp: isWrappingUp(session, in: barrack)) == target { return nil }
        if session.runID != target.runID || session.movedTo != nil { return HandoffTarget.otherConversationNote }
        return session.pidState == .alive && session.event != "SessionEnd" && !session.hasRecord ? HandoffTarget.noRecordNote : HandoffTarget.changedNote
    }

    private func codexSession(in pane: TerminalPane, of barrack: Barrack) -> LiveSession? {
        let sessions = liveness.sessions(of: barrack.id)
        return sessions.first { $0.client == .codex && $0.isIn(terminal: pane.processID) }.flatMap { $0.mayHaveGoneOn(among: sessions) ? nil : $0 }
    }

    private func isWrappingUp(_ session: LiveSession, in barrack: Barrack) -> Bool {
        guard !wrapUps.isEmpty else { return false }
        return session.isClosing(in: (grids[barrack.id]?.panes ?? []).filter { wrapUps[$0.id] != nil }.map(\.processID))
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
