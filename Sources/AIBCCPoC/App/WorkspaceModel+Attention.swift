import AppKit

/// What a notice about a session says.
enum AttentionNotice {
    /// The session's task; its id when it has none yet, or the user wants no names.
    static func body(sessionID: String, barrackPath: String?, showsTask: Bool) -> String {
        guard showsTask, let barrackPath, CrossCheck.validID(sessionID),
              case let .success(head) = BoundedFile.head("\(barrackPath)/sessions/\(sessionID).md", limit: AppConstants.Health.taskHeadBytes),
              let task = AgentWork.shown(SessionRecords.field("Task", in: String(decoding: head, as: UTF8.self))) else { return sessionID }
        let line = ShownLine.of(task)
        return line.isEmpty ? sessionID : line
    }
}

/// Sessions that need the user: telling about them, and going to them.
extension WorkspaceModel {
    func announce(_ sessions: [LiveSession]) {
        let showsTask = AppSettings.showsTaskInNotices()
        for session in sessions {
            let barrack = liveness.barrackID(of: session).flatMap { id in barracks.first { $0.id == id } }
            notices.post(AppNotice(kind: .attention, title: "\(barrack?.name ?? ""): \(session.state.label)",
                                   body: AttentionNotice.body(sessionID: session.id, barrackPath: barrack?.path, showsTask: showsTask),
                                   actionLabel: "이동", barrackID: barrack?.id, sessionID: session.id,
                                   target: barrack.map { NoticeTarget(barrackID: $0.id, sessionID: session.id, wasRunning: session.pidState != .dead) }))
        }
    }

    /// ⌘⇧A: the first session of the 주의 list, or the one after it when the
    /// user is already looking at it: only a `done` leaves the list by being
    /// looked at. Selects its barrack and focuses the pane that runs it.
    @discardableResult
    func goToNextAttention() -> LiveSession? {
        let items = attentionItems
        let viewed = items.firstIndex { isViewing($0.session, in: $0.barrack) }
        guard let next = viewed.map({ items[($0 + 1) % items.count] }) ?? items.first else { return nil }
        return goTo(next.session, in: next.barrack)
    }

    private func isViewing(_ session: LiveSession, in barrack: Barrack) -> Bool {
        guard selectedBarrackID == barrack.id else { return false }
        switch destination {
        case .sessions: return pane(running: session, in: barrack.id).map { $0.id == focusedPane?.id } ?? false
        case .history: return lastShownSession == session.id
        default: return false
        }
    }

    /// A clicked notification: the app comes to the front, then the session.
    func open(clicked target: NoticeTarget?) {
        showMainWindow?()
        NSApp.activate()
        guard let target else { return }
        Task { await follow(target) }
    }

    /// Shows the session a notification was about. A barrack off the list, a
    /// session that ended or a terminal that was closed since: nothing moves,
    /// and nothing is said.
    func follow(_ target: NoticeTarget) async {
        liveness.refresh()
        let deadline = ContinuousClock.now + AppConstants.Health.attachWait
        while let session = current(target) {
            // Just launched: the restored terminals learn their processes in a moment.
            guard pane(running: session, in: target.barrackID) == nil, isAttaching(target.barrackID), ContinuousClock.now < deadline else {
                return perform(AppNotice(kind: .attention, title: "", body: "", actionLabel: nil, barrackID: target.barrackID, sessionID: session.id))
            }
            try? await Task.sleep(for: AppConstants.Health.attachPoll)
        }
    }

    /// The session as it is now; after /clear or /compact, the one its window went on to.
    private func current(_ target: NoticeTarget) -> LiveSession? {
        guard barracks.contains(where: { $0.id == target.barrackID }) else { return nil }
        let id = liveness.moved[target.barrackID]?[target.sessionID] ?? target.sessionID
        return liveness.sessions(of: target.barrackID).first { $0.id == id && ($0.pidState != .dead || !target.wasRunning) }
    }

    private func isAttaching(_ barrackID: Barrack.ID) -> Bool {
        grids[barrackID]?.panes.contains { $0.remote != nil && $0.processID == nil && !$0.hasExited } ?? false
    }
}
