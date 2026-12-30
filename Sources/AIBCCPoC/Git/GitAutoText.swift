import Foundation

/// aib's codes and one job's state in words. Nothing here says that a commit
/// or push will happen: that is up to the schedule, which may be off.
enum GitAutoText {
    enum Kind: Sendable { case commit, push }

    /// Every `reason` and `error` of RFC v1.20 §8.
    static let codes: [String: String] = [
        "staged": "이 배럭 안에 stage해 둔 변경이 있습니다. 직접 커밋하거나 stage를 푸세요",
        "operation": "merge·rebase 같은 작업이 끝나지 않았습니다",
        "conflict": "풀지 않은 충돌이 있습니다",
        "index_locked": "다른 git 작업이 저장소를 쓰고 있습니다(index.lock)",
        "branch_changed": "켤 때와 브랜치가 다릅니다",
        "repo_changed": "켤 때와 저장소가 다릅니다",
        "remote_changed": "켤 때와 remote 주소가 다릅니다",
        "no_commits": "아직 커밋이 없는 저장소입니다. 첫 커밋은 직접 하세요",
        "settling": "파일이 방금 바뀌었습니다. 2분 넘게 그대로여야 커밋합니다",
        "sensitive": "비밀일 수 있는 파일이나 값이 있어 전체를 멈췄습니다",
        "too_large": "10MB가 넘는 파일이 있습니다",
        "too_many": "한 번에 검사할 수 있는 양을 넘었습니다",
        "wt_busy": "WatchTower에 맡긴 일이 이 폴더나 저장소를 쓰고 있습니다",
        "wt_unreviewed": "WatchTower에 맡긴 일이 끝났습니다. 결과를 확인하기 전에는 push하지 않습니다",
        "wt_unknown": "WatchTower가 이 폴더를 쓰는지 알 수 없습니다(기록을 읽지 못했거나 옛 버전)",
        "hooks": "커밋이나 push 때 도는 hook이 있는 저장소는 지원하지 않습니다",
        "signing": "커밋 서명을 쓰는 저장소는 지원하지 않습니다",
        "filter": "외부 filter를 쓰는 저장소는 지원하지 않습니다",
        "nested_repo": "안에 다른 저장소가 들어 있습니다",
        "index_state": "지원하지 않는 index 상태입니다(sparse, skip-worktree 등)",
        "partial_clone": "부분 복제한 저장소는 지원하지 않습니다",
        "identity": "커밋 작성자(user.name, user.email)가 정해져 있지 않습니다",
        "busy": "다른 aib 작업이 진행 중입니다",
        "remote_branch_missing": "고른 remote에 이 브랜치가 없습니다. 첫 push는 직접 하세요(git push <remote> <브랜치>)",
        "remote_ahead": "원격에 여기 없는 커밋이 있습니다. 직접 pull하세요",
        "diverged": "원격과 서로 다른 커밋이 있습니다. 직접 합치세요",
        "auth": "원격에 로그인하지 못했습니다",
        "rejected": "원격이 push를 거절했습니다",
        "network": "원격에 연결하지 못했습니다",
        "timeout": "제한 시간 안에 끝나지 않았습니다",
        "journal": "커밋이 중간에 멈춘 기록이 남아 있습니다",
        "git_failed": "git 명령이 실패했습니다",
        "not_barrack": "aib 배럭이 아닙니다",
        "not_repo": "Git 저장소가 아닙니다",
        "detached": "브랜치 위에 있지 않습니다(분리된 HEAD)",
        "no_remote": "remote를 먼저 연결하세요",
        "push_urls": "remote의 push 주소가 하나가 아닙니다",
        "url_credentials": "remote 주소에 비밀번호가 들어 있습니다",
        "whole_branch": "push는 브랜치 전체를 올리므로 다른 배럭·폴더의 커밋도 올린다는 확인이 필요합니다",
        "overlap": "다른 배럭의 자동 설정과 겹칩니다",
        "agent": "WatchTower가 띄운 에이전트 안에서는 바꿀 수 없습니다",
        "settings": "aib의 자동 설정 파일(~/.aib/git-auto.json)을 쓸 수 없습니다",
        "off": "이 기능이 꺼져 있습니다",
        "usage": "이 aib가 앱의 명령을 이해하지 못했습니다",
    ]

    /// An unknown code as it is.
    static func code(_ code: String) -> String { codes[code] ?? ShownLine.of(code) }

    static func result(_ result: String, _ kind: Kind) -> String {
        switch result {
        case "committed": "커밋함"
        case "pushed": "push함"
        case "no_changes": kind == .commit ? "커밋할 변경 없음" : "올릴 커밋 없음"
        case "deferred": "미룸"
        case "blocked": "멈춤"
        case "retry": "실패"
        case "needs_attention": "확인 필요"
        case "recovery_required": "복구 필요"
        default: ShownLine.of(result)
        }
    }

    /// The last result, when, and why it stands still. nil: off.
    static func line(_ job: GitAuto.Job, _ kind: Kind, now: Date = Date()) -> String? {
        guard job.isOn else { return nil }
        let reason = job.reason.map(code)
        let head: String
        if job.state == "reconfirm" {
            head = "다시 확인 필요 — " + (reason ?? "켤 때와 저장소나 remote가 다릅니다")
        } else if let result = job.result {
            head = Self.result(result, kind) + (reason.map { " — \($0)" } ?? "")
        } else {
            head = reason ?? (job.at == nil ? "아직 실행한 적 없음" : "다시 시도하기 전")
        }
        let times = [job.since.map { "\(time($0, now: now))부터" }, job.at.map { "마지막 시도 \(time($0, now: now))" }]
        return ([head] + times.compactMap { $0 }).joined(separator: " · ")
    }

    /// File names come from the folder: one line each, not too many.
    static func files(_ job: GitAuto.Job) -> [String] {
        guard job.isOn else { return [] }
        let limit = AppConstants.Git.visibleAutoFiles
        let shown = job.files.prefix(limit).map { ShownLine.of($0, limit: AppConstants.Git.problemLength) }
        // aib sends 20 names at most, then a line that says there are more.
        return shown + (job.files.count > limit ? ["그 밖에 더 있음"] : [])
    }

    static func time(_ date: Date, now: Date = Date()) -> String {
        Calendar.current.isDate(date, inSameDayAs: now) ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.defaultDigits).day().hour().minute())
    }

    // MARK: What cannot be turned on, and why

    static func commitBlock(_ auto: GitAuto) -> String? {
        auto.repo.ok ? nil : auto.repo.problem.map(code) ?? "aib가 이 저장소를 쓸 수 없다고 합니다"
    }

    static func pushBlock(_ auto: GitAuto) -> String? {
        if let block = commitBlock(auto) { return block }
        if auto.repo.remotes.isEmpty { return code("no_remote") }
        return auto.usableRemotes.isEmpty ? "쓸 수 있는 remote가 없습니다. push 주소가 여러 개이거나 주소에 비밀번호가 들어 있습니다" : nil
    }

    /// Something is on and nothing will run it.
    static func scheduleWarning(_ auto: GitAuto) -> String? {
        guard auto.isOn, !auto.schedule.active else { return nil }
        return auto.schedule.installed ? "예약이 설치돼 있지만 꺼져 있어 실행되지 않습니다" : "예약이 설치되지 않아 실행되지 않습니다"
    }

    static func scheduleLine(_ auto: GitAuto, now: Date = Date()) -> String? {
        guard auto.isOn, auto.schedule.active else { return nil }
        return "예약 켜짐 · " + (auto.schedule.lastTick.map { "마지막 확인 \(time($0, now: now))" } ?? "아직 돈 적 없음")
    }
}
