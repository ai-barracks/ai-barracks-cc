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

    /// The first terminal to get the keyboard got it from a window opening, not
    /// from the user, unless it is not one of `known` (⌘T opened it since).
    func isLeft(for next: UserPlace, known: Set<UUID>) -> Bool {
        barrackID != next.barrackID || destination != next.destination || record != next.record
            || (terminal != next.terminal && (terminal != nil || next.terminal.map(known.contains) != true))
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
        go(to: target)
    }

    /// Numbered when it is clicked, not when its turn comes: the last click
    /// counts, also one that leads nowhere (nil).
    func go(to target: NoticeTarget?) {
        clicks += 1
        let click = clicks
        if let target { Task { await follow(target, click: click) } }
    }

    /// Shows the session a notification was about, as if it was picked in the
    /// 주의 list. A barrack off the list, a session that ended or a terminal
    /// that was closed since: nothing moves, and nothing is said.
    func follow(_ target: NoticeTarget) async {
        clicks += 1
        await follow(target, click: clicks)
    }

    private func follow(_ target: NoticeTarget, click: Int) async {
        let deadline = ContinuousClock.now + AppConstants.Health.attachWait
        let known = Set(grids.values.flatMap(\.panes).map(\.id))
        var place = UserPlace(self)
        liveness.refresh()
        // Just launched: the restored terminals learn their processes in a moment.
        while let session = current(target), pane(running: session, in: target.barrackID) == nil,
              isAttaching(target.barrackID), ContinuousClock.now < deadline {
            try? await Task.sleep(for: AppConstants.Health.attachPoll)
            let next = UserPlace(self)
            guard click == clicks, !place.isLeft(for: next, known: known) else { return }
            place = next
        }
        let leads = { @MainActor [weak self] in self?.stillLeads(target, click: click) ?? false }
        guard leads() else { return }
        navigate(while: leads) { [weak self] in
            guard let self, let session = current(target) else { return }
            goTo(sessionID: session.id, in: target.barrackID)
        }
    }

    /// Looked at anew after the wait, and again after the edit's question,
    /// which may have been open for long.
    private func stillLeads(_ target: NoticeTarget, click: Int) -> Bool {
        liveness.refresh()
        return click == clicks && current(target) != nil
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
