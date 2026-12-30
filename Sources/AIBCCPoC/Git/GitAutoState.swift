import Foundation
import Observation

/// Asked before aib is told: what leaves this Mac, or starts to run on it.
struct GitAutoQuestion: Equatable, Sendable {
    let barrackID: Barrack.ID
    /// The real folder that was shown: a link may lead elsewhere by the answer.
    let path: String
    let action: GitAutoAction
    let title: String
    let lines: [String]
    let button: String

    /// nil: done without asking (off, and commits, which stay on this Mac).
    static func about(_ action: GitAutoAction, in barrackID: Barrack.ID, _ auto: GitAuto) -> GitAutoQuestion? {
        let path = auto.path ?? barrackID
        return switch action {
        case .commit, .push(every: nil, _, _, _): nil
        case let .push(every?, remote, wholeBranch, _):
            GitAutoQuestion(barrackID: barrackID, path: path, action: action, title: "자동 push 주기를 \(GitAutoInterval.label(every))(으)로 정할까요?",
                            lines: pushLines(auto, remote: remote, wholeBranch: wholeBranch), button: "정하기")
        case .acknowledge:
            GitAutoQuestion(barrackID: barrackID, path: path, action: action, title: "WatchTower가 한 일의 결과를 확인했나요?",
                            lines: ["지금까지 이 저장소에서 끝난 WatchTower 일감 모두를 확인한 것으로 합니다. 저장소를 함께 쓰는 다른 배럭의 일감도 들어갑니다.",
                                    "그 일들이 남긴 커밋도 자동 push 대상이 됩니다. 아직이면 취소하고 변경과 커밋을 먼저 보세요."], button: "결과를 확인했습니다")
        case .installSchedule:
            GitAutoQuestion(barrackID: barrackID, path: path, action: action, title: "자동 커밋·push 예약을 설치할까요?",
                            lines: ["이 맥의 사용자 계정에 LaunchAgent com.aibarracks.git-auto를 설치합니다. 5분마다 aib git auto tick을 실행하고, CommandCenter를 꺼도 계속 돕니다.",
                                    "예약은 모든 배럭이 함께 쓰는 하나입니다. 다른 배럭에 이미 켜 둔 자동 커밋·push도 실행됩니다.",
                                    "지우려면 터미널에서 aib git auto schedule uninstall을 실행하세요."], button: "설치")
        }
    }

    private static func pushLines(_ auto: GitAuto, remote: String?, wholeBranch: Bool) -> [String] {
        // Whole: two that differ only at the end must not look the same.
        func whole(_ text: String?) -> String { ShownLine.of(text ?? "?", limit: .max) }
        let url = auto.repo.remotes.first { $0.name == remote }?.url
        let target = "올릴 곳: \(whole(remote)) / \(whole(auto.repo.branch)) (\(whole(url)))"
        return [target, "세션 기록(sessions/)도 함께 올라갑니다."]
            + (wholeBranch ? ["이 브랜치에 있는 다른 배럭·폴더의 커밋도 올라갑니다."] : [])
            + (auto.schedule.active ? [] : ["지금은 예약이 켜져 있지 않아, 정해도 예약을 설치하기 전에는 실행되지 않습니다."])
    }
}

/// The Git screen's automatic commit and push, kept per barrack: an answer
/// goes to the barrack it was asked for, whichever is on screen by then.
@MainActor
@Observable
final class GitAutoState {
    /// One for the app: a change goes on while the user looks at another screen.
    static let shared = GitAutoState()

    private(set) var question: GitAutoQuestion?
    private var answers: [Barrack.ID: GitAuto] = [:]
    /// Why the last reading brought nothing.
    private var unread: [Barrack.ID: GitAutoClient.Failure] = [:]
    /// Why the last change was refused; stays until the next one or a refresh.
    private var refusals: [Barrack.ID: String] = [:]
    private var working: Set<Barrack.ID> = []
    private var pickedRemotes: [Barrack.ID: String] = [:]

    /// Numbers of the last question to aib and of the answer kept.
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var landed: [Barrack.ID: Int] = [:]
    @ObservationIgnored private let runner: AibSetup.Runner

    /// `runner`: a self-test answers for aib.
    init(runner: @escaping AibSetup.Runner = AibSetup.liveRunner) { self.runner = runner }

    func answer(in barrackID: Barrack.ID) -> GitAuto? { answers[barrackID] }
    func failure(in barrackID: Barrack.ID) -> GitAutoClient.Failure? { unread[barrackID] }
    func refusal(in barrackID: Barrack.ID) -> String? { refusals[barrackID] ?? answers[barrackID]?.error.map(GitAutoText.code) }
    func isWorking(in barrackID: Barrack.ID) -> Bool { working.contains(barrackID) }
    func question(in barrackID: Barrack.ID) -> GitAutoQuestion? { question?.barrackID == barrackID ? question : nil }
    func dismissQuestion() { question = nil }
    func remote(in barrackID: Barrack.ID) -> GitAuto.Remote? { answers[barrackID]?.remote(picked: pickedRemotes[barrackID]) }

    func load(_ barrack: Barrack) async {
        // A change under way answers with the state after it.
        guard !isWorking(in: barrack.id) else { return }
        let number = next()
        let result = await GitAutoClient.status(of: barrack.path, runner: runner)
        guard !Task.isCancelled else { return }
        keep(result, number, in: barrack.id)
    }

    func refresh(_ barrack: Barrack) async {
        refusals[barrack.id] = nil
        await load(barrack)
    }

    /// Asks first when it must; else tells aib.
    func choose(_ action: GitAutoAction, in barrack: Barrack) async {
        guard let auto = answers[barrack.id], !isWorking(in: barrack.id) else { return }
        question = GitAutoQuestion.about(action, in: barrack.id, auto)
        if question == nil { await perform(action, in: barrack, path: auto.path ?? barrack.path) }
    }

    /// An interval for push, to the remote picked, with the whole branch
    /// only where it carries more than this barrack.
    func choosePush(every: String?, in barrack: Barrack) async {
        guard let auto = answers[barrack.id] else { return }
        guard let every else { return await choose(.push(every: nil, remote: nil, wholeBranch: false), in: barrack) }
        await choosePush(every, to: remote(in: barrack.id), auto, in: barrack)
    }

    /// Off: only remembered. On: push would go elsewhere, so it is asked.
    func pickRemote(_ name: String, in barrack: Barrack) async {
        guard let auto = answers[barrack.id] else { return }
        guard auto.push.isOn, let every = auto.push.every else { return pickedRemotes[barrack.id] = name }
        await choosePush(every, to: auto.usableRemotes.first { $0.name == name }, auto, in: barrack)
    }

    /// Only for a remote, address and branch that can all be shown.
    private func choosePush(_ every: String, to remote: GitAuto.Remote?, _ auto: GitAuto, in barrack: Barrack) async {
        guard let remote, let url = remote.url, let branch = auto.repo.branch else {
            await load(barrack)
            refusals[barrack.id] = "올릴 곳을 확인하지 못했습니다. 다시 골라 주세요"
            return
        }
        await choose(.push(every: every, remote: remote.name, wholeBranch: auto.needsWholeBranch, shown: .init(url: url, branch: branch)), in: barrack)
    }

    /// The user agreed to what this question said.
    func confirm(_ agreed: GitAutoQuestion, in barrack: Barrack) async {
        question = nil
        guard agreed.barrackID == barrack.id else { return }
        await perform(agreed.action, in: barrack, path: agreed.path)
    }

    private func perform(_ action: GitAutoAction, in barrack: Barrack, path: String) async {
        guard !isWorking(in: barrack.id) else { return }
        working.insert(barrack.id)
        refusals[barrack.id] = nil
        let known = await tell(action, barrack, path: path)
        working.remove(barrack.id)
        if !known { await load(barrack) }
    }

    /// false: aib did not say what the settings are now.
    private func tell(_ action: GitAutoAction, _ barrack: Barrack, path: String) async -> Bool {
        if action == .installSchedule {
            refusals[barrack.id] = await GitAutoClient.installSchedule(path: path, runner: runner)?.message
            return false
        }
        switch await GitAutoClient.change(action, path: path, runner: runner) {
        case let .success(auto):
            // Numbered now: a reading begun before the change is older.
            keep(.success(auto), next(), in: barrack.id)
            refusals[barrack.id] = auto.error.map(GitAutoText.code)
            if auto.error == nil, case .push = action { pickedRemotes[barrack.id] = nil }
            return true
        case let .failure(failure):
            refusals[barrack.id] = failure.message
            return false
        }
    }

    private func next() -> Int {
        asked += 1
        return asked
    }

    private func keep(_ result: Result<GitAuto, GitAutoClient.Failure>, _ number: Int, in barrackID: Barrack.ID) {
        guard number > landed[barrackID] ?? 0 else { return }
        landed[barrackID] = number
        switch result {
        case let .success(auto):
            (answers[barrackID], unread[barrackID]) = (auto, nil)
            // What is on is what the picker shows.
            if auto.push.isOn { pickedRemotes[barrackID] = nil }
            // There is one schedule: the newest answer about it holds for all.
            if number >= landed.values.max() ?? 0 { answers = answers.mapValues { $0.with(auto.schedule) } }
        // Not the old answer: it may no longer be so.
        case let .failure(failure): (answers[barrackID], unread[barrackID]) = (nil, failure)
        }
    }
}
