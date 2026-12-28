import Foundation

/// Sessions a launch leaves running without showing them.
enum KeptSessions: Equatable {
    case none
    /// The daemon did not list its sessions: every saved pane was kept.
    case unconfirmed
    /// Running terminals of barracks missing from the list, by folder.
    case away([String: Int])

    /// A kept pane of a `listed` barrack is not told here: it is on screen and says itself that it could not connect.
    init(_ kept: SavedWorkspace?, running: Set<UUID>, listed: Set<String>) {
        let counts = (kept?.grids ?? [:]).filter { !listed.contains($0.key) }
            .mapValues { grid in grid.panes.filter { running.contains($0.session) }.count }
            .filter { $0.value > 0 }
        self = counts.isEmpty ? .none : .away(counts)
    }
}

/// What the launch found out about the daemon and its sessions.
extension WorkspaceModel {
    func announceDaemon() {
        if case let .outdated(count)? = daemon?.upgrade, count > 0 {
            postDaemon("이전 버전 PTY 데몬이 세션 \(count)개를 유지 중",
                       "그 세션들이 모두 끝나면(또는 에이전트 메뉴 → 세션 모두 종료…) 다음 실행부터 새 데몬을 씁니다.")
        }
        switch keptSessions {
        case .none: break
        case .unconfirmed:
            postDaemon("PTY 데몬이 답하지 않습니다", "실행 중인 세션을 확인하지 못해 그대로 두었습니다. 앱을 다시 켜면 다시 확인합니다.")
        case let .away(counts):
            let names = counts.keys.sorted().map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
            postDaemon("목록에 없는 배럭에서 터미널 \(counts.values.reduce(0, +))개가 실행 중",
                       "\(names) — 배럭을 다시 추가하고 앱을 다시 켜면 이어집니다.")
        }
    }

    private func postDaemon(_ title: String, _ body: String) {
        notices.post(AppNotice(kind: .daemon, title: title, body: body, actionLabel: nil, barrackID: nil, sessionID: nil))
    }
}
