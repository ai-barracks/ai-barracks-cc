import SwiftUI

/// History's session header: where this live session is open, and one button
/// to get there. Looked up when the session is shown and again on the click
/// (a tmux may have changed in between), never on a timer.
struct SessionPlaceRow: View {
    let workspace: WorkspaceModel
    let live: LiveSession
    let barrack: Barrack
    var finder = SessionPlaceFinder()
    @State private var place: SessionPlace?
    @State private var note: String?

    var body: some View {
        HStack(spacing: Tokens.Spacing.s) {
            if let pane = pane {
                label("이 앱의 칸 — \(pane.title)\(isGuess ? guessNote : "")")
                button("그 칸으로") { await open() }
            } else if let place {
                label(text(place))
                switch certain(place) {
                case let .tmux(tmux) where tmux.attachCommand != nil: button(tmux.pane?.attached == 0 ? "여기서 열기" : "함께 보기") { await open() }
                case let .tmux(tmux) where tmux.canRevive: button("되살리고 열기…") { await open() }
                case let .app(name, _): button("\(name) 열기") { await open() }
                default: EmptyView()
                }
            } else {
                label("찾는 중…")
            }
            if let note { Text(note).foregroundStyle(Tokens.orange) }
        }
        .font(Tokens.Font.meta).lineLimit(1)
        .task(id: "\(live.id)-\(live.pid)") { await look() }
    }

    private func look() async {
        place = nil
        note = nil
        let found = await find()
        if !Task.isCancelled { place = found }   // another session is shown by now
    }

    private func find() async -> SessionPlace {
        await finder.find(pid: live.pid, started: live.processStart, barrackPath: barrack.path)
    }

    private var isGuess: Bool { if case .guess? = place { true } else { false } }
    private var guessNote: String { " (추정 — 이 배럭의 Codex 창이 하나뿐)" }

    /// The pane here that runs it, shows its tmux, or — for a guess — has that window.
    private var pane: TerminalPane? {
        if let pane = workspace.pane(running: live, in: barrack.id) { return pane }
        if case let .tmux(tmux)? = place.map(certain), let pane = workspace.pane(showing: tmux) { return pane }
        guard case let .guess(_, window)? = place else { return nil }
        return workspace.panes.first { $0.processID.map { ProcessTree.isDescendant(window, of: $0) } ?? false }
    }

    private func certain(_ place: SessionPlace) -> SessionPlace { if case let .guess(inner, _) = place { inner } else { place } }

    private func label(_ text: String) -> some View {
        Label("열린 곳: \(text)", systemImage: "macwindow").foregroundStyle(Tokens.textSecondary).help(help)
    }

    private func button(_ title: String, _ action: @escaping @MainActor () async -> Void) -> some View {
        Button(title) { Task { await action() } }.controlSize(.small)
    }

    private func text(_ place: SessionPlace) -> String {
        switch place {
        case let .guess(inner, _): return self.text(inner) + guessNote
        case let .tmux(tmux):
            if tmux.isSocketMissing { return "\(tmux.label) — 연결 파일이 지워져 붙을 수 없음" }
            guard let pane = tmux.pane else { return "\(tmux.label) — tmux가 답하지 않음" }
            if pane.attached > 0, !pane.isCurrentWindow { return "\(tmux.label) · 다른 터미널이 이 tmux의 다른 창을 보는 중이라 여기서 열지 않음" }
            return tmux.label + (pane.attached > 0 ? " · 다른 터미널에서 보는 중" : "")
        case let .app(name, _): return "\(name) 앱"
        case .codexServer: return "Codex 공용 서버 — 어느 창인지 알 수 없음"
        case .unknown: return "알 수 없음 (pid \(live.pid))"
        case .ended: return "프로세스가 끝남"
        }
    }

    private var help: String {
        guard case let .tmux(tmux)? = place.map(certain) else { return "aib hook이 남긴 pid \(live.pid)의 부모 프로세스로 찾았습니다" }
        return tmux.attachCommand.map { "\($0)\n이 칸을 닫아도 tmux 안의 작업은 계속됩니다" } ?? "tmux 서버 pid \(tmux.server)"
    }

    private func open() async {
        if let pane = workspace.pane(running: live, in: barrack.id) { return workspace.selectPane(id: pane.id) }
        let now = await find()
        // The user went elsewhere while this was looked up: leave them there.
        guard workspace.destination == .history, workspace.selectedBarrackID == barrack.id else { return }
        guard now == place else { place = now; note = "그 사이 바뀌었습니다. 다시 눌러 주세요"; return }
        if let pane { return workspace.selectPane(id: pane.id) }
        note = workspace.open(now) ? nil : "열지 못했습니다"
    }
}

extension WorkspaceModel {
    /// A terminal of this barrack that was opened on this tmux pane.
    func pane(showing tmux: TmuxPlace) -> TerminalPane? {
        let commands = [tmux.exactCommand, tmux.attachCommand].compactMap { $0 }
        return panes.first { !$0.hasExited && $0.userCommand.map(commands.contains) == true }
    }

    /// Goes to where the session is. A pane that already shows this tmux is
    /// used again instead of a second one.
    @discardableResult
    func open(_ place: SessionPlace) -> Bool {
        switch place {
        case let .guess(inner, _):
            return open(inner)
        case let .tmux(tmux):
            if let pane = pane(showing: tmux) {
                selectPane(id: pane.id)
                return true
            }
            guard let command = tmux.attachCommand ?? (tmux.canRevive ? tmux.reviveCommand : nil) else { return false }
            return openPane(title: tmux.label, command: "/bin/zsh -lc " + AgentLauncher.shellQuote(UserShell.pathPrefix + command), userCommand: command) != nil
                || isConfirmingNavigation
        case let .app(_, path):
            return NSWorkspace.shared.open(URL(fileURLWithPath: path))
        case .codexServer, .unknown, .ended:
            return false
        }
    }
}
