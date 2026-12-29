import Foundation

/// `aibcc://session?barrack=<folder>&id=<session>`: WatchTower (or a script) shows
/// one session here. It only moves the view: nothing is started, attached or
/// changed, and an open edit is asked about as with any other move.
enum SessionLink {
    static let scheme = "aibcc"
    static let maxLength = 2048

    struct Target: Equatable { let barrack: Barrack; let sessionID: String }

    enum Problem: Error, Equatable {
        case malformed, unknownBarrack, noSession

        var text: String {
            switch self {
            case .malformed: "링크를 읽을 수 없습니다"
            case .unknownBarrack: "이 앱에 등록되지 않은 배럭입니다"
            case .noSession: "그 세션의 기록이 없습니다"
            }
        }
    }

    /// Exactly this shape, a registered barrack, and a session that is really
    /// in it. No nearest match: a wrong place is worse than none.
    static func parse(_ url: URL, barracks: [Barrack]) -> Result<Target, Problem> {
        guard url.absoluteString.count <= maxLength, url.scheme?.lowercased() == scheme, url.host() == "session",
              url.path().isEmpty || url.path() == "/", url.user() == nil, url.port == nil, url.fragment() == nil,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              items.count == 2, Set(items.map(\.name)) == ["barrack", "id"],
              let path = items.first(where: { $0.name == "barrack" })?.value, let id = items.first(where: { $0.name == "id" })?.value,
              CrossCheck.validID(id) else { return .failure(.malformed) }
        guard let barrack = barracks.first(where: { $0.path == path }) else { return .failure(.unknownBarrack) }
        let file = barrack.path + "/sessions/\(id).md"
        guard let type = try? FileManager.default.attributesOfItem(atPath: file)[.type] as? FileAttributeType, type == .typeRegular else {
            return .failure(.noSession)
        }
        return .success(Target(barrack: barrack, sessionID: id))
    }
}

/// A session of one barrack. Its id alone does not say which: a copied folder
/// or a git worktree has sessions of the same id.
struct SessionKey: Hashable, Sendable {
    let barrackID: Barrack.ID
    let sessionID: String
}

extension WorkspaceModel {
    /// The pane that runs the session, else its record in History (which says
    /// where it is open).
    func open(link url: URL) {
        switch SessionLink.parse(url, barracks: barracks) {
        case let .failure(problem):
            notices.post(AppNotice(kind: .panes, title: "링크를 열지 못했습니다", body: problem.text, actionLabel: nil, barrackID: nil, sessionID: nil))
        case let .success(target):
            navigate { [weak self] in self?.show(session: target.sessionID, in: target.barrack.id) }
        }
    }

    func show(session id: String, in barrackID: Barrack.ID) {
        selectedBarrackID = barrackID
        if let live = liveness.sessions(of: barrackID).first(where: { $0.id == id }), live.pidState != .dead, let pane = pane(running: live, in: barrackID) {
            selectPane(id: pane.id)
        } else {
            showRecord(id)
        }
    }

    /// A record of the selected barrack, in History's own list: the screen may
    /// have been left on the terminal output tab.
    func showRecord(_ id: String) {
        historyShowsArchive = false
        pendingSessionID = id
        viewedRecord = selectedBarrackID.map { SessionKey(barrackID: $0, sessionID: id) }
        destination = .history
    }
}
