import Foundation

/// `aib git auto status|set|ack --json` (aib 1.20): one barrack's automatic
/// commit and push. aib keeps the settings, the schedule and the records; the
/// app shows them and asks aib to change them. It has no timer and never runs
/// git for this (RFC v1.20 §2, §8 in ai-barracks).
///
/// Codes stay strings: one this app does not know is shown as it is, and
/// does not hide the rest of the answer.
struct GitAuto: Decodable, Equatable, Sendable {
    struct Remote: Decodable, Equatable, Sendable, Identifiable {
        let name: String
        let url: String?
        /// false: aib refuses it (several push URLs, a password in the URL).
        let ok: Bool
        var id: String { name }
    }

    struct Repo: Equatable, Sendable {
        var ok = false
        var problem: String?
        var top: String?
        /// The barrack's path inside the repository ("" at the root).
        var prefix = ""
        var branch: String?
        /// Other barracks in the same repository.
        var sharedWith: [String] = []
        var remotes: [Remote] = []
    }

    struct Job: Equatable, Sendable {
        /// An interval (`GitAutoInterval`); nil: off.
        var every: String?
        /// off · on · reconfirm
        var state = "off"
        var result: String?
        var reason: String?
        /// "name (rule)", never a value.
        var files: [String] = []
        var at: Date?
        var since: Date?
        /// push only: what it was turned on for.
        var remote: String?
        var url: String?

        var isOn: Bool { state != "off" }
        /// aib tries again only after a person sets it again.
        var waitsForPerson: Bool { state == "reconfirm" || (isOn && result == "needs_attention") }
    }

    struct Schedule: Equatable, Sendable {
        var installed = false
        var active = false
        var lastTick: Date?
    }

    let path: String?
    let error: String?
    let repo: Repo
    let commit: Job
    let push: Job
    private(set) var schedule: Schedule

    func with(_ schedule: Schedule) -> GitAuto {
        var copy = self
        copy.schedule = schedule
        return copy
    }

    var isOn: Bool { commit.isOn || push.isOn }
    /// push takes the whole branch: other barracks' and folders' commits too.
    var needsWholeBranch: Bool { !repo.sharedWith.isEmpty || !repo.prefix.isEmpty }
    /// What `aib git auto ack` answers.
    var isUnreviewed: Bool { [commit, push].contains { $0.isOn && $0.reason == "wt_unreviewed" } }

    var usableRemotes: [Remote] { repo.remotes.filter(\.ok) }

    /// Where push would go: the one picked here, else the one it is set to,
    /// else origin.
    func remote(picked: String?) -> Remote? {
        let wanted = [picked, push.remote, "origin"].compactMap { $0 }
        return wanted.lazy.compactMap { name in usableRemotes.first { $0.name == name } }.first ?? usableRemotes.first
    }
}

extension GitAuto {
    private enum CodingKeys: String, CodingKey { case path, error, repo, commit, push, schedule }

    /// `commit` and `push` must be there: without them "off" would be a guess.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        path = try values.decodeIfPresent(String.self, forKey: .path)
        error = try values.decodeIfPresent(String.self, forKey: .error)
        repo = try values.decodeIfPresent(Repo.self, forKey: .repo) ?? Repo()
        commit = try values.decode(Job.self, forKey: .commit)
        push = try values.decode(Job.self, forKey: .push)
        schedule = try values.decodeIfPresent(Schedule.self, forKey: .schedule) ?? Schedule()
    }
}

extension GitAuto.Repo: Decodable {
    private enum CodingKeys: String, CodingKey { case ok, problem, top, prefix, branch, remotes, sharedWith = "shared_with" }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        ok = try values.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        problem = try values.decodeIfPresent(String.self, forKey: .problem)
        top = try values.decodeIfPresent(String.self, forKey: .top)
        prefix = try values.decodeIfPresent(String.self, forKey: .prefix) ?? ""
        branch = try values.decodeIfPresent(String.self, forKey: .branch)
        sharedWith = try values.decodeIfPresent([String].self, forKey: .sharedWith) ?? []
        remotes = try values.decodeIfPresent([GitAuto.Remote].self, forKey: .remotes) ?? []
    }
}

extension GitAuto.Job: Decodable {
    private enum CodingKeys: String, CodingKey { case every, state, result, reason, files, at, since, remote, url }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        every = try values.decodeIfPresent(String.self, forKey: .every)
        state = try values.decode(String.self, forKey: .state)
        result = try values.decodeIfPresent(String.self, forKey: .result)
        reason = try values.decodeIfPresent(String.self, forKey: .reason)
        files = try values.decodeIfPresent([String].self, forKey: .files) ?? []
        at = try values.decodeIfPresent(Double.self, forKey: .at).map(Date.init(timeIntervalSince1970:))
        since = try values.decodeIfPresent(Double.self, forKey: .since).map(Date.init(timeIntervalSince1970:))
        remote = try values.decodeIfPresent(String.self, forKey: .remote)
        url = try values.decodeIfPresent(String.self, forKey: .url)
    }
}

extension GitAuto.Schedule: Decodable {
    private enum CodingKeys: String, CodingKey { case installed, active, lastTick = "last_tick" }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        installed = try values.decodeIfPresent(Bool.self, forKey: .installed) ?? false
        active = try values.decodeIfPresent(Bool.self, forKey: .active) ?? false
        lastTick = try values.decodeIfPresent(Double.self, forKey: .lastTick).map(Date.init(timeIntervalSince1970:))
    }
}

/// The intervals aib takes, as it writes them.
enum GitAutoInterval: String, CaseIterable, Sendable {
    case quarter = "15m", half = "30m", hour = "1h", threeHours = "3h", sixHours = "6h", twelveHours = "12h", day = "1d"

    var label: String {
        switch self {
        case .quarter: "15분"
        case .half: "30분"
        case .hour: "1시간"
        case .threeHours: "3시간"
        case .sixHours: "6시간"
        case .twelveHours: "12시간"
        case .day: "하루"
        }
    }

    static func label(_ value: String?) -> String {
        guard let value else { return "끔" }
        return GitAutoInterval(rawValue: value)?.label ?? ShownLine.of(value)
    }

    /// What a picker lists (nil: off). Off is always there; when it cannot be
    /// turned on, only off and what is set now. A value aib took that this
    /// app does not know stays visible.
    static func options(current: String?, canTurnOn: Bool) -> [String?] {
        let known = canTurnOn ? allCases.map(\.rawValue) : []
        return [nil] + known + (current.map { known.contains($0) ? [] : [$0] } ?? [])
    }
}

/// What the user can ask of aib on the Git screen.
enum GitAutoAction: Equatable, Sendable {
    case commit(every: String?)
    /// remote, wholeBranch: only when turning it on (off works with a broken remote).
    /// shown: what the question names; aib refuses when it is no longer so.
    case push(every: String?, remote: String?, wholeBranch: Bool, shown: Shown? = nil)
    /// The user has looked at what WatchTower's task left.
    case acknowledge
    case installSchedule

    struct Shown: Equatable, Sendable {
        let url: String?
        let branch: String?

        var arguments: [String] { (url.map { ["--expect-url", $0] } ?? []) + (branch.map { ["--expect-branch", $0] } ?? []) }
    }

    func command(path: String) -> String {
        AibSetup.command(["git", "auto"] + arguments(path: path))
    }

    private func arguments(path: String) -> [String] {
        switch self {
        case let .commit(every): ["set", path, "--commit", every ?? "off", "--json"]
        case .push(every: nil, _, _, _): ["set", path, "--push", "off", "--json"]
        case let .push(every?, remote, wholeBranch, shown):
            ["set", path, "--push", every] + (remote.map { ["--remote", $0] } ?? []) + (wholeBranch ? ["--whole-branch"] : [])
                + (shown?.arguments ?? []) + ["--json"]
        case .acknowledge: ["ack", path, "--json"]
        case .installSchedule: ["schedule", "install"]
        }
    }
}

enum GitAutoClient {
    static let minimumAib = "1.20.0"

    enum Failure: Error, Equatable, Sendable {
        /// The installed aib has no `git auto` (before 1.20).
        case unsupported
        /// aib gave a code and no settings with it.
        case refused(String)
        case failed(String)

        var message: String {
            switch self {
            case .unsupported: "자동 커밋·push는 aib \(GitAutoClient.minimumAib)부터 쓸 수 있습니다 (aib update)"
            case let .refused(code): GitAutoText.code(code)
            case let .failed(reason): "aib git auto 실패: \(reason)"
            }
        }
    }

    static func statusCommand(path: String) -> String { AibSetup.command(["git", "auto", "status", path, "--json"]) }

    static func status(of path: String, runner: AibSetup.Runner = AibSetup.liveRunner) async -> Result<GitAuto, Failure> {
        let result = await runner(statusCommand(path: path), NSHomeDirectory(), [:])
        return classify(output: result.output, status: result.status)
    }

    /// `set` and `ack`: the answer is the new state, or the old one with `error`.
    static func change(_ action: GitAutoAction, path: String, runner: @escaping AibSetup.Runner = AibSetup.liveRunner) async -> Result<GitAuto, Failure> {
        let result = await send(action, path: path, runner: runner)
        return classify(output: result.output, status: result.status)
    }

    /// Judged by its exit code: what it prints is not part of the contract.
    static func installSchedule(path: String, runner: @escaping AibSetup.Runner = AibSetup.liveRunner) async -> Failure? {
        let result = await send(.installSchedule, path: path, runner: runner)
        return result.status == 0 ? nil : failure(output: result.output, status: result.status)
    }

    private static func send(_ action: GitAutoAction, path: String, runner: @escaping AibSetup.Runner) async -> (output: String, status: Int32) {
        let command = action.command(path: path)
        return await AibWriteQueue.run { await runner(command, NSHomeDirectory(), [:]) }
    }

    /// An answer counts whatever the exit code: a refusal (1) brings the
    /// settings as they still are.
    static func classify(output: String, status: Int32) -> Result<GitAuto, Failure> {
        if let auto = AibJSON.parse(output, as: GitAuto.self), status == 0 || auto.error != nil { return .success(auto) }
        return .failure(failure(output: output, status: status))
    }

    private static func failure(output: String, status: Int32) -> Failure {
        if let refusal = AibJSON.parse(output, as: Refusal.self) { return .refused(refusal.error) }
        if output.contains("Unknown command: git") { return .unsupported }
        let said = AibJSON.lastLine(output)
        return .failed(said.isEmpty || status == 0 ? "답을 읽지 못했습니다(종료 코드 \(status))" : ShownLine.of(said, limit: AppConstants.Git.problemLength))
    }

    private struct Refusal: Decodable { let error: String }
}
