import AppKit
import SwiftUI

/// GT-05: what the Git screen shows is the last answer for the barrack on
/// screen, and an unread status is not "no changes".
@MainActor
enum GitScreenTests {
    static func run() async -> [TestResult] {
        [await GitTrustTests.test("GT-05a", "Git 화면: 다른 배럭의 조회나 늦게 온 옛 조회가 화면을 덮지 않음", late),
         await GitTrustTests.test("GT-05b", "git status가 실패하면 '변경 없음'이 아니라 읽지 못했다고 함, 그 상태로 push하지 않음", unread),
         await GitTrustTests.test("GT-05c", "필터가 실패해 상태를 못 읽을 때 필터 명령의 인자가 보이지 않음", failingFilter),
         await GitTrustTests.test("GT-05d", "한 배럭에서 커밋하는 동안 다른 배럭의 화면은 새로 고쳐지고, 쓰던 커밋 메시지는 배럭마다 따로", twoBarracks)]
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

    /// The barrack on screen, as the readings under way see it.
    @MainActor private final class Place { var barrack = "" }

    private static func late(_: GitTrustTests.Fixture) async -> [String] {
        var failures: [String] = []
        /// Starts readings in order, ends them in `ending`'s order.
        func shown(_ what: String, _ expected: String, ending: [Int], _ readings: [(barrack: String, onScreen: String)], last: String) async {
            let screen = GitScreenState(), place = Place()
            var tasks: [Task<Void, Never>] = [], started: [Reading] = []
            for (index, one) in readings.enumerated() {
                place.barrack = one.onScreen
                let reading = Reading("\(one.barrack)\(index + 1)")
                started.append(reading)
                tasks.append(Task { await screen.load(one.barrack, onScreen: { place.barrack == one.barrack }) { await reading.answer() } })
                try? await Task.sleep(for: .milliseconds(5))
            }
            place.barrack = last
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

    /// git repeats the command it ran in its error, and the filter may say
    /// anything, git's own words included.
    private static func failingFilter(_ fixture: GitTrustTests.Fixture) async -> [String] {
        let repo = await fixture.repository("filtered")
        fixture.write("filtered/.gitattributes", "*.txt filter=hidden\n")
        let filter = fixture.script("filter", "echo \"fatal: $1\" >&2\nexit 1")
        for (key, value) in [("clean", "'\(filter)' --token=TOPSECRET"), ("required", "true")] { _ = await repo.run(["config", "filter.hidden.\(key)", value]) }
        fixture.touch("filtered/a.txt", 1)
        let info = await repo.info()
        var failures = fixture.ran("filter") ? [] : ["the filter did not run"]
        if info.problem.contains("TOPSECRET") || info.problem.contains(filter) { failures.append("shown: \(info.problem)") }
        if !info.problem.hasPrefix("fatal: ") { failures.append("git's own reason is gone: \(info.problem)") }
        let bare = GitRepository.statusProblem("error: external filter 'x --token=TOPSECRET' failed 1\n", 128)
        if bare.contains("TOPSECRET") || !bare.contains("128") { failures.append("without a reason: \(bare)") }
        return failures
    }

    /// The real screen, in a window nobody sees.
    private static func twoBarracks(_ fixture: GitTrustTests.Fixture) async -> [String] {
        let barracks = ["a", "b"].map { Barrack(name: $0, path: fixture.root.appendingPathComponent($0).path, description: nil) }
        for barrack in barracks { _ = await fixture.repository(barrack.name) }
        let (a, b) = (barracks[0], barracks[1]), model = WorkspaceModel(barracks: barracks, daemon: nil), screen = GitScreenState()
        // Not the user's aib: only commits and messages are looked at here.
        let auto = GitAutoState { _, _, _ in ("[ERR] Unknown command: git", 1) }
        model.selectedBarrackID = a.id
        let host = NSHostingView(rootView: GitView(workspace: model, barrack: a, screen: screen, auto: auto))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        // The one that can be typed in: other text on the screen may be a field too.
        func box(_ view: NSView) -> NSTextField? { (view as? NSTextField).flatMap { $0.isEditable ? $0 : nil } ?? view.subviews.lazy.compactMap { box($0) }.first }
        func wait(_ condition: () -> Bool) async -> Bool {
            for _ in 0 ..< 60 {
                host.layoutSubtreeIfNeeded()
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return false
        }
        guard await wait({ screen.shownFor == a.id && box(host) != nil }) else { return ["a did not show"] }
        // A commit in a that takes its time, with its message still in the box.
        screen.write("a의 변경", in: a.id)
        screen.begin(a.id)
        guard await wait({ box(host)?.stringValue == "a의 변경" }) else { return ["the message is not in the box"] }
        model.selectedBarrackID = b.id
        host.rootView = GitView(workspace: model, barrack: b, screen: screen, auto: auto)
        guard await wait({ screen.shownFor == b.id && box(host) != nil }) else { return ["b did not show"] }
        var failures: [String] = []
        if let text = box(host)?.stringValue, !text.isEmpty { failures.append("b's message box says \(text)") }
        if screen.isWorking(in: b.id) { failures.append("b is held up by a") }
        fixture.write("b/new.txt", "new\n")
        host.rootView = GitView(workspace: model, barrack: b, changes: 1, screen: screen, auto: auto)
        if !(await wait { screen.info.state.changes.count == 1 }) { failures.append("a new file in b is not shown") }
        screen.end(a.id)
        model.selectedBarrackID = a.id
        host.rootView = GitView(workspace: model, barrack: a, changes: 1, screen: screen, auto: auto)
        if !(await wait { screen.shownFor == a.id && box(host)?.stringValue == "a의 변경" }) { failures.append("a's message is gone") }
        screen.write("a의 다음 변경", in: a.id)
        screen.clear(committed: "a의 변경", in: a.id)
        if screen.message(in: a.id) != "a의 다음 변경" { failures.append("the message written during the commit is gone") }
        screen.clear(committed: "a의 다음 변경", in: a.id)
        if !screen.message(in: a.id).isEmpty { failures.append("a committed message stays in the box") }
        return failures
    }
}
