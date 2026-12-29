import AppKit

/// What a notice about a session says.
enum AttentionNotice {
    /// The session's task as its record has it.
    static func body(sessionID: String, barrackPath: String?, showsTask: Bool) -> String {
        guard showsTask, let barrackPath, CrossCheck.validID(sessionID),
              case let .success(head) = BoundedFile.head("\(barrackPath)/sessions/\(sessionID).md", limit: AppConstants.Health.taskHeadBytes)
        else { return sessionID }
        return name(sessionID: sessionID, task: SessionRecords.field("Task", in: String(decoding: head, as: UTF8.self)), showsTask: showsTask)
    }

    /// The task in one line; the session's id when it has none yet, or the
    /// user wants no names in notices.
    static func name(sessionID: String, task: String, showsTask: Bool) -> String {
        guard showsTask, task != HealthRules.noTask, let task = AgentWork.shown(task) else { return sessionID }
        let line = ShownLine.of(task)
        return line.isEmpty ? sessionID : line
    }
}

/// Where the user is, to tell whether they have moved while a click waited.
private struct UserPlace {
    let barrackID: Barrack.ID?
    let destination: Destination
    /// The terminal that last had the keyboard.
    let terminal: UUID?
    let record: SessionKey?

    @MainActor
    init(_ model: WorkspaceModel) {
        (barrackID, destination, terminal, record) = (model.selectedBarrackID, model.destination, model.lastFocusedPaneID, model.viewedRecord)
    }

    /// A terminal that gets the keyboard when none had it is a window opening, not the user.
    func isLeft(for next: UserPlace) -> Bool {
        barrackID != next.barrackID || destination != next.destination || record != next.record || (terminal != nil && terminal != next.terminal)
    }
}

/// Sessions that need the user: telling about them, and going to them.
extension WorkspaceModel {
    func announce(_ news: [NewAttention]) {
        let showsTask = notices.showsTask
        for (barrackID, session) in news.map({ ($0.barrackID, $0.session) }) {
            let barrack = barracks.first { $0.id == barrackID }
            notices.post(AppNotice(kind: .attention, title: "\(barrack?.name ?? ""): \(session.state.label)",
                                   body: AttentionNotice.body(sessionID: session.id, barrackPath: barrack?.path, showsTask: showsTask),
                                   actionLabel: "이동", barrackID: barrackID, sessionID: session.id,
                                   target: NoticeTarget(barrackID: barrackID, sessionID: session.id, wasRunning: session.pidState != .dead)))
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
        case .history: return !historyShowsArchive && viewedRecord == SessionKey(barrackID: barrack.id, sessionID: session.id)
        default: return false
        }
    }

    /// A clicked notification: the app comes to the front, then the session.
    func open(clicked target: NoticeTarget?) {
        showMainWindow?()
        NSApp.activate()
        guard let target else { return clicks += 1 }
        Task { await follow(target) }
    }

    /// Shows the session a notification was about, as if it was picked in the
    /// 주의 list. A barrack off the list, a session that ended or a terminal
    /// that was closed since: nothing moves, and nothing is said.
    func follow(_ target: NoticeTarget) async {
        clicks += 1
        let click = clicks, deadline = ContinuousClock.now + AppConstants.Health.attachWait
        var place = UserPlace(self)
        liveness.refresh()
        // Just launched: the restored terminals learn their processes in a moment.
        while let session = current(target), pane(running: session, in: target.barrackID) == nil,
              isAttaching(target.barrackID), ContinuousClock.now < deadline {
            try? await Task.sleep(for: AppConstants.Health.attachPoll)
            let next = UserPlace(self)
            guard click == clicks, !place.isLeft(for: next) else { return }
            place = next
        }
        guard current(target) != nil else { return }
        navigate(while: { [weak self] in self?.stillLeads(target) ?? false }) { [weak self] in
            guard let self, let session = current(target) else { return }
            goTo(sessionID: session.id, in: target.barrackID)
        }
    }

    /// Asked again after the edit's question, which may have been open for long.
    private func stillLeads(_ target: NoticeTarget) -> Bool {
        liveness.refresh()
        return current(target) != nil
    }

    /// A session by its id, from a notice: gone to as from the 주의 list (a
    /// finished one counts as seen), or its record when it is no longer live.
    func goTo(sessionID id: String, in barrackID: Barrack.ID) {
        guard let barrack = barracks.first(where: { $0.id == barrackID }) else { return }
        guard let session = liveness.sessions(of: barrackID).first(where: { $0.id == id }) else { return show(session: id, in: barrackID) }
        goTo(session, in: barrack)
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
