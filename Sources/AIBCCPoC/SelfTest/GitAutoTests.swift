import Foundation

/// GT-06: the Git screen's automatic commit and push (aib 1.20 `aib git
/// auto`). A stand-in answers for aib with the JSON of RFC v1.20 §8: no
/// setting, schedule or repository of the user's is touched.
@MainActor
enum GitAutoTests {
    static func run() async -> [TestResult] {
        [await GitTrustTests.test("GT-06a", "자동 커밋·push JSON 해석: 계약의 예, 거부된 답, 모르는 코드, 빠진 값", decoding),
         await GitTrustTests.test("GT-06b", "aib 명령: 폴더와 remote 이름은 셸 인용, 끌 때는 remote 없이, --whole-branch는 필요할 때만", commands),
         await GitTrustTests.test("GT-06c", "결과·이유 코드를 모두 한국어로, 모르는 코드는 그대로, 예약이 없으면 실행되지 않는다고 함", texts),
         await GitTrustTests.test("GT-06d", "remote가 없으면 push를 켤 수 없고 끌 수는 있음, 여럿이면 고른 곳으로", remotes),
         await GitTrustTests.test("GT-06e", "aib 1.20보다 낮으면 실패가 아니라 필요한 버전을 안내", oldAib),
         await GitTrustTests.test("GT-06f", "확인하기 전에는 명령이 나가지 않음, 답은 물어본 배럭에만 붙고 늦은 조회가 덮지 않음", asking)]
    }

    // MARK: A stand-in for aib

    private static let remotesJSON = #"[{"name":"origin","url":"git@example.com:a/b.git","ok":true}]"#

    private static func job(_ every: String?, state: String? = nil, more: String = #""result":null,"reason":null,"files":[],"at":null,"since":null"#) -> String {
        #"{"every":\#(every.map { "\"\($0)\"" } ?? "null"),"state":"\#(state ?? (every == nil ? "off" : "on"))",\#(more)}"#
    }

    private static func json(error: String? = nil, ok: Bool = true, problem: String? = nil, prefix: String = "", shared: String = "[]",
                             remotes: String = remotesJSON, commit: String = job(nil), push: String = job(nil), active: Bool = false) -> String {
        func text(_ value: String?) -> String { value.map { "\"\($0)\"" } ?? "null" }
        return #"{"schema":1,"path":"/a","error":\#(text(error)),"repo":{"ok":\#(ok),"problem":\#(text(problem)),"top":"/a","prefix":"\#(prefix)","#
            + #""branch":"main","shared_with":\#(shared),"remotes":\#(remotes)},"commit":\#(commit),"push":\#(push),"#
            + #""schedule":{"installed":\#(active),"active":\#(active),"last_tick":null}}"#
    }

    private static func parsed(_ json: String) -> GitAuto? { AibJSON.parse(json, as: GitAuto.self) }

    /// Remembers what it was told, and says what it was given to say.
    @MainActor private final class Aib {
        private(set) var commands: [String] = []
        private var answers: [(part: String, output: String, status: Int32)]
        private var held: [CheckedContinuation<Void, Never>] = []
        private var holding = false
        init(_ answers: [(String, String, Int32)]) { self.answers = answers.map { (part: $0.0, output: $0.1, status: $0.2) } }

        func say(_ part: String, _ output: String, _ status: Int32 = 0) { answers.insert((part, output, status), at: 0) }
        func hold() { holding = true }
        func release() { holding = false; held.forEach { $0.resume() }; held = [] }
        func forget() { commands = [] }

        /// Answers with what was so when it was asked, as a slow reading would.
        func run(_ command: String) async -> (output: String, status: Int32) {
            commands.append(command)
            let answer = answers.first { command.contains($0.part) }
            if holding { await withCheckedContinuation { held.append($0) } }
            return (answer?.output ?? "", answer?.status ?? 1)
        }

        var runner: AibSetup.Runner { { command, _, _ in await self.run(command) } }
    }

    // MARK: Checks

    private static func decoding(_: GitTrustTests.Fixture) -> [String] {
        var failures: [String] = []
        let on = job("1h", more: #""result":"committed","reason":null,"files":[],"at":1767000000,"since":null"#)
        let noisy = "\u{1B}[0;33m[WARN]\u{1B}[0m hello\n" + json(prefix: "sub/", shared: #"["/b"]"#, commit: on) + "\n"
        if case let .success(auto) = GitAutoClient.classify(output: noisy, status: 0) {
            if auto.commit.every != "1h" || !auto.commit.isOn || auto.commit.at != Date(timeIntervalSince1970: 1_767_000_000) || auto.push.isOn { failures.append("jobs \(auto)") }
            if auto.repo.remotes.map(\.name) != ["origin"] || auto.repo.branch != "main" || !auto.needsWholeBranch || auto.schedule.active { failures.append("repo \(auto.repo)") }
        } else { failures.append("the contract's example") }
        // Refused: the settings that still hold come with the code, exit 1.
        if case let .success(auto) = GitAutoClient.classify(output: json(error: "remote_ahead", commit: on), status: 1) {
            if auto.error != "remote_ahead" || auto.commit.every != "1h" { failures.append("refused \(auto)") }
        } else { failures.append("a refusal is not read") }
        if GitAutoClient.classify(output: #"{"schema":1,"error":"settings"}"#, status: 1) != .failure(.refused("settings")) { failures.append("a bare refusal") }
        // A newer aib: words this app does not know hide nothing.
        let newer = json(error: "new_error", commit: job("2h", state: "resting", more: #""result":"new_result","reason":"new_reason","extra":1"#))
        guard let auto = parsed(newer) else { return failures + ["unknown codes"] }
        if auto.commit.every != "2h" || GitAutoInterval.options(current: "2h", canTurnOn: true).last != "2h" { failures.append("an unknown interval is gone") }
        if GitAutoText.line(auto.commit, .commit) != "new_result — new_reason" { failures.append("unknown: \(GitAutoText.line(auto.commit, .commit) ?? "nil")") }
        // Without its jobs an answer must not read as "off".
        if case .success = GitAutoClient.classify(output: #"{"schema":1,"path":"/a","error":null}"#, status: 0) { failures.append("no jobs read as off") }
        return failures
    }

    private static func commands(_: GitTrustTests.Fixture) -> [String] {
        let path = "/t/it's $(touch x); a", quoted = #"'/t/it'\''s $(touch x); a'"#
        let prefix = AibSetup.prefix + " 'git' 'auto' "
        let expected: [(GitAutoAction, String)] = [
            (.commit(every: "1h"), "'set' \(quoted) '--commit' '1h' '--json'"),
            (.commit(every: nil), "'set' \(quoted) '--commit' 'off' '--json'"),
            (.push(every: "1d", remote: "o;rm", wholeBranch: false), "'set' \(quoted) '--push' '1d' '--remote' 'o;rm' '--json'"),
            (.push(every: "15m", remote: "origin", wholeBranch: true), "'set' \(quoted) '--push' '15m' '--remote' 'origin' '--whole-branch' '--json'"),
            (.push(every: "1h", remote: "origin", wholeBranch: false, shown: .init(url: "/x y", branch: "main")),
             "'set' \(quoted) '--push' '1h' '--remote' 'origin' '--expect-url' '/x y' '--expect-branch' 'main' '--json'"),
            (.push(every: nil, remote: "origin", wholeBranch: true), "'set' \(quoted) '--push' 'off' '--json'"),
            (.acknowledge, "'ack' \(quoted) '--json'"),
            (.installSchedule, "'schedule' 'install'"),
        ]
        let wrong = expected.filter { $0.0.command(path: path) != prefix + $0.1 }.map { $0.0.command(path: path) }
        let status = GitAutoClient.statusCommand(path: path)
        return wrong + (status == prefix + "'status' \(quoted) '--json'" ? [] : [status])
    }

    private static func texts(_: GitTrustTests.Fixture) -> [String] {
        var failures: [String] = []
        let reasons = "staged operation conflict index_locked branch_changed repo_changed remote_changed no_commits settling sensitive too_large too_many wt_busy wt_unreviewed wt_unknown hooks signing filter nested_repo index_state partial_clone identity busy remote_branch_missing remote_ahead diverged auth rejected network timeout journal git_failed"
        let errors = "not_repo detached no_remote push_urls url_credentials whole_branch overlap agent settings off busy"
        for code in (reasons + " " + errors).split(separator: " ").map(String.init) where GitAutoText.codes[code] == nil { failures.append("no words for \(code)") }
        for result in "committed pushed no_changes deferred blocked retry needs_attention recovery_required".split(separator: " ").map(String.init)
            where GitAutoText.result(result, .push) == result { failures.append("no words for \(result)") }
        if GitAutoText.code("brand_new") != "brand_new" { failures.append("an unknown code is changed") }
        // Stopped at secrets: names, not too many, and nothing while off.
        let files = (0 ..< 12).map { "f\($0) (.env)" }
        let stopped = GitAuto.Job(every: "1h", state: "on", result: "blocked", reason: "sensitive", files: files)
        let shown = GitAutoText.files(stopped)
        if shown.first != "f0 (.env)" || shown.count != AppConstants.Git.visibleAutoFiles + 1 || shown.last != "그 밖에 더 있음" { failures.append("files \(shown)") }
        if GitAutoText.line(GitAuto.Job(), .commit) != nil { failures.append("a line while off") }
        if GitAutoText.line(GitAuto.Job(every: "1h", state: "reconfirm", reason: "branch_changed"), .push)?.hasPrefix("다시 확인 필요") != true { failures.append("reconfirm") }
        // No promise without a schedule.
        guard let idle = parsed(json(commit: job("1h"))), let running = parsed(json(commit: job("1h"), active: true)), let off = parsed(json()) else { return failures + ["decode"] }
        if GitAutoText.scheduleWarning(idle) != "예약이 설치되지 않아 실행되지 않습니다" || GitAutoText.scheduleLine(idle) != nil { failures.append("no schedule: \(GitAutoText.scheduleWarning(idle) ?? "nil")") }
        if GitAutoText.scheduleWarning(running) != nil || GitAutoText.scheduleWarning(off) != nil { failures.append("a warning without need") }
        let question = GitAutoQuestion.about(.push(every: "1h", remote: "origin", wholeBranch: false), in: "/a", idle)
        if question?.lines.contains(where: { $0.contains("실행되지 않습니다") }) != true { failures.append("the question does not say nothing will run") }
        return failures
    }

    private static func remotes(_: GitTrustTests.Fixture) async -> [String] {
        var failures: [String] = []
        guard let none = parsed(json(remotes: "[]")), let broken = parsed(json(ok: false, problem: "detached", push: job("1h"))),
              let refused = parsed(json(remotes: #"[{"name":"origin","url":null,"ok":false}]"#)) else { return ["decode"] }
        if GitAutoText.pushBlock(none) != "remote를 먼저 연결하세요" || GitAutoText.commitBlock(none) != nil { failures.append("no remote: \(GitAutoText.pushBlock(none) ?? "nil")") }
        if GitAutoText.pushBlock(refused) == nil || refused.remote(picked: "origin") != nil { failures.append("a refused remote is offered") }
        if GitAutoText.commitBlock(broken) != GitAutoText.code("detached") { failures.append("problem") }
        if GitAutoInterval.options(current: "1h", canTurnOn: false) != [nil, "1h"] { failures.append("cannot be turned off") }
        if GitAutoInterval.options(current: nil, canTurnOn: true).map(GitAutoInterval.label) != ["끔", "15분", "30분", "1시간", "3시간", "6시간", "12시간", "하루"] { failures.append("intervals") }

        // Several: the one picked, and picking alone changes nothing at aib.
        let two = #"[{"name":"backup","url":"/b","ok":true},{"name":"origin","url":"/o","ok":true}]"#
        let aib = Aib([("'status'", json(remotes: two), 0)]), state = GitAutoState(runner: aib.runner), barrack = Barrack(name: "a", path: "/a", description: nil)
        await state.load(barrack)
        if state.remote(in: "/a")?.name != "origin" { failures.append("not origin first") }
        aib.forget()
        await state.pickRemote("backup", in: barrack)
        if !aib.commands.isEmpty || state.question != nil || state.remote(in: "/a")?.name != "backup" { failures.append("picking a remote while off") }
        await state.choosePush(every: "1h", in: barrack)
        if state.question?.action != .push(every: "1h", remote: "backup", wholeBranch: false, shown: .init(url: "/b", branch: "main")) || state.question?.lines.first?.contains("backup / main") != true {
            failures.append("asked about \(String(describing: state.question))")
        }
        // Gone meanwhile: nothing is asked with an address nobody saw.
        aib.say("'status'", json(remotes: remotesJSON, push: job("1h")))
        await state.load(barrack)
        if state.remote(in: "/a")?.name != "origin" { failures.append("an old pick hides what is on") }
        state.dismissQuestion()
        aib.forget()
        await state.pickRemote("backup", in: barrack)
        if state.question != nil || state.refusal(in: "/a") == nil || aib.commands.contains(where: { $0.contains("'set'") }) { failures.append("a remote that is gone: \(aib.commands)") }
        return failures
    }

    private static func oldAib(_: GitTrustTests.Fixture) async -> [String] {
        let said = "\u{1B}[0;31m[ERR]\u{1B}[0m Unknown command: git\nRun 'aib --help' for usage\n"
        var failures = GitAutoClient.classify(output: said, status: 1) == .failure(.unsupported) ? [] : ["not told apart"]
        let state = GitAutoState(runner: Aib([("aib", said, 1)]).runner), barrack = Barrack(name: "a", path: "/a", description: nil)
        await state.load(barrack)
        if state.failure(in: "/a")?.message.contains("1.20.0부터") != true || state.answer(in: "/a") != nil { failures.append("screen: \(String(describing: state.failure(in: "/a")))") }
        if GitAutoClient.classify(output: "[ERR] Not a barrack: /x", status: 1) != .failure(.failed("[ERR] Not a barrack: /x")) { failures.append("a failure reads as an old aib") }
        return failures
    }

    private static func asking(_: GitTrustTests.Fixture) async -> [String] {
        var failures: [String] = []
        let a = Barrack(name: "a", path: "/a", description: nil), b = Barrack(name: "b", path: "/b", description: nil)
        let unreviewed = job("1h", more: #""result":"deferred","reason":"wt_unreviewed","files":[]"#)
        let aib = Aib([("'status' '/a'", json(shared: #"["/b"]"#, push: unreviewed), 0), ("'status' '/b'", json(), 0),
                       ("'set' '/a' '--commit'", json(commit: job("1h")), 0), ("'set' '/a' '--push'", json(error: "auth"), 1),
                       ("'ack'", json(push: job("1h")), 0), ("'schedule' 'install'", "", 0)])
        let state = GitAutoState(runner: aib.runner)
        await state.load(a)
        await state.load(b)
        /// Asked, nothing sent; dismissed, still nothing; agreed, sent once.
        func asks(_ what: String, _ part: String, _ choose: () async -> Void) async {
            aib.forget()
            await choose()
            guard let question = state.question(in: "/a"), state.question(in: "/b") == nil else { return failures.append("\(what): not asked") }
            state.dismissQuestion()
            if !aib.commands.isEmpty { failures.append("\(what): sent before the answer") }
            await state.confirm(question, in: b)
            if !aib.commands.isEmpty { failures.append("\(what): sent for another barrack") }
            await state.confirm(question, in: a)
            if aib.commands.filter({ $0.contains(part) }).count != 1 { failures.append("\(what): \(aib.commands)") }
        }
        await asks("push", "'--whole-branch'") { await state.choosePush(every: "3h", in: a) }
        if state.refusal(in: "/a") != GitAutoText.code("auth") || state.refusal(in: "/b") != nil { failures.append("refusal: \(state.refusal(in: "/a") ?? "nil")") }
        await asks("schedule", "'schedule' 'install'") { await state.choose(.installSchedule, in: a) }
        await asks("ack", "'ack' '/a'") { await state.choose(.acknowledge, in: a) }
        // The real folder that was shown, wherever a link leads by the answer; and one schedule for all.
        aib.say("'status' '/b'", json(active: true).replacingOccurrences(of: #""path":"/a""#, with: #""path":"/real/b""#))
        await state.load(b)
        if state.answer(in: "/a")?.schedule.active != true { failures.append("the schedule is not the same for all") }
        aib.forget()
        await state.choose(.commit(every: "1h"), in: b)
        if aib.commands.first?.contains("'set' '/real/b'") != true { failures.append("path: \(aib.commands)") }
        aib.forget()
        await state.choosePush(every: nil, in: a)
        if state.question != nil || aib.commands.first?.contains("'--push' 'off'") != true { failures.append("off: \(aib.commands)") }

        // A reading begun before a change ends after it, and b's does not land on a.
        aib.hold()
        let late = Task { await state.load(a) }
        while !aib.commands.contains(where: { $0.contains("'status' '/a'") }) { await Task.yield() }
        let change = Task { await state.choose(.commit(every: "1h"), in: a) }
        while !aib.commands.contains(where: { $0.contains("'--commit'") }) { await Task.yield() }
        if !state.isWorking(in: "/a") || state.isWorking(in: "/b") { failures.append("working") }
        aib.release()
        await change.value
        await late.value
        if state.answer(in: "/a")?.commit.every != "1h" { failures.append("an older reading covers the change") }
        if state.answer(in: "/b")?.commit.isOn != false { failures.append("a's answer is on b") }
        return failures
    }
}
