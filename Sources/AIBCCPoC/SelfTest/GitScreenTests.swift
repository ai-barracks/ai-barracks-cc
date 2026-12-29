import Foundation

/// GT-05: what the Git screen shows is the last answer for the barrack on
/// screen, and an unread status is not "no changes".
@MainActor
enum GitScreenTests {
    static func run() async -> [TestResult] {
        [await GitTrustTests.test("GT-05a", "Git 화면: 다른 배럭의 조회나 늦게 온 옛 조회가 화면을 덮지 않음", late),
         await GitTrustTests.test("GT-05b", "git status가 실패하면 '변경 없음'이 아니라 읽지 못했다고 함, 그 상태로 push하지 않음", unread)]
    }

    /// A reading that ends when told to.
    @MainActor private final class Reading {
        private var ended: CheckedContinuation<Void, Never>?
        private var isEnded = false
        let info: GitRepository.Info
        init(_ name: String) { info = GitRepository.Info(isRepo: true, root: name) }
        func answer() async -> GitRepository.Reading {
            if !isEnded { await withCheckedContinuation { ended = $0 } }
            return .info(info)
        }
        func end() { isEnded = true; ended?.resume(); ended = nil }
    }

    private static func late(_: GitTrustTests.Fixture) async -> [String] {
        var failures: [String] = []
        /// Starts readings in order, ends them in `ending`'s order.
        func shown(_ what: String, _ expected: String, ending: [Int], _ readings: [(barrack: String, onScreen: String)], last: String) async {
            let screen = GitScreenState()
            var onScreen = "", tasks: [Task<Void, Never>] = [], started: [Reading] = []
            for (index, one) in readings.enumerated() {
                onScreen = one.onScreen
                let reading = Reading("\(one.barrack)\(index + 1)")
                started.append(reading)
                tasks.append(Task { await screen.load(one.barrack, onScreen: { onScreen == one.barrack }) { await reading.answer() } })
                try? await Task.sleep(for: .milliseconds(5))
            }
            onScreen = last
            for index in ending { started[index].end(); await tasks[index].value }
            let got = "\(screen.shownFor ?? "") \(screen.info.root)"
            if got != expected { failures.append("\(what): \(got)") }
        }
        await shown("another barrack's reading ends last", "b b2", ending: [1, 0], [("a", "a"), ("b", "b")], last: "b")
        await shown("an older reading ends last", "a a2", ending: [1, 0], [("a", "a"), ("a", "a")], last: "a")
        // A folder that changes all the time still gets shown.
        await shown("only the older one has ended", "a a1", ending: [0], [("a", "a"), ("a", "a")], last: "a")
        // A commit in a ends after the user went to b: a is read again, unseen.
        await shown("a reading begun off screen", "b b1", ending: [1, 0], [("b", "b"), ("a", "b")], last: "b")
        return failures
    }

    private static func unread(_ fixture: GitTrustTests.Fixture) async -> [String] {
        let repo = await fixture.repository("damaged")
        fixture.write("damaged/b.txt", "new\n")
        var failures: [String] = []
        let before = await repo.info()
        if before.state.changes.count != 1 || GitView.phase(shownFor: "/a", barrackID: "/a", info: before) != .repository { failures.append("setup") }
        fixture.write("damaged/.git/index", "not an index")
        let info = await repo.info()
        if GitView.phase(shownFor: "/a", barrackID: "/a", info: info) == .repository { failures.append("shown as a repository with \(info.state.changes.count) changes") }
        if info.problem.isEmpty || info.canInitialize { failures.append("problem '\(info.problem)', init offered: \(info.canInitialize)") }
        for status in [AppConstants.ChildProcess.unknownStatus, -1] where GitRepository.statusProblem("", status).isEmpty { failures.append("nothing said of \(status)") }
        let pushed = await repo.push(info.state)
        if pushed.ok || pushed.output.contains("fatal") { failures.append("pushed an unknown branch: \(pushed.output)") }
        return failures
    }
}
