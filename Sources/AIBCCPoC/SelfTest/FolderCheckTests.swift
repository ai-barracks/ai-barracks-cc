import Foundation

/// BA-02b: a folder cannot be added before it has been looked into, and a look
/// that fails or never ends does not hold it forever.
@MainActor
enum FolderCheckTests {
    static func run() async -> [TestResult] {
        let start = ContinuousClock.now
        let failures = await order() + (await noAnswer())
        return [.make("BA-02b", "배럭 추가: 지금 경로를 다 살펴볼 때까지 추가 단추가 잠김, 이전 경로의 결과는 보이지 않음, 답이 없어도 풀림",
                      status: failures.isEmpty ? .pass : .fail, cause: .app,
                      evidence: ["failures": failures.joined(separator: " | ")], startedAt: start), rules()]
    }

    /// BA-02c: what the sheet's buttons and field ask (AddBarrackRules).
    private static func rules() -> TestResult {
        let start = ContinuousClock.now, home = "/Users/someone"
        var failures: [String] = []
        // aib runs at home, the app may not: one folder for both.
        for (typed, expected) in [("project", "/Users/someone/project"), (" work/project ", "/Users/someone/work/project"), ("/opt/project", "/opt/project"),
                                  ("~/project", NSHomeDirectory() + "/project"), ("", ""), ("  ", "")] {
            let folder = AddBarrackRules.folder(typed, home: home)
            if folder != expected { failures.append("'\(typed)' → \(folder)") }
        }
        let cases: [(what: String, rules: AddBarrackRules, allowed: [Bool])] = [
            ("looking", .init(running: false, check: .looking, hasDefaults: true), [true, false, false]),
            ("looked", .init(running: false, check: .found([]), hasDefaults: true), [true, true, true]),
            ("something found", .init(running: false, check: .found(hook(URL(fileURLWithPath: "/a"))), hasDefaults: true), [true, true, true]),
            ("no answer", .init(running: false, check: .unread, hasDefaults: true), [true, true, true]),
            ("defaults not read", .init(running: false, check: .found([]), hasDefaults: false), [true, true, false]),
            ("aib at work", .init(running: true, check: .found([]), hasDefaults: true), [false, false, false]),
        ]
        for (what, rules, allowed) in cases {
            let got = [rules.canChooseFolder, rules.canRegister, rules.canCreate]
            if got != allowed { failures.append("\(what): folder, register, create \(got)") }
        }
        return .make("BA-02c", "배럭 추가: 상대 경로는 홈 기준의 한 폴더, 살펴보거나 등록·생성하는 동안 추가 단추가, 등록·생성하는 동안 경로도 잠김",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    nonisolated private static func hook(_ folder: URL) -> [BarrackCommands.Found] { [.init(source: folder.path, detail: "hook")] }

    private static func order() async -> [String] {
        let check = FolderCheck()
        var failures: [String] = []
        if check.state(for: "/a") != .looking { failures.append("open before the look") }
        await check.run("/a", delay: .zero, look: hook)
        if check.state(for: "/a") != .found(hook(URL(fileURLWithPath: "/a"))) { failures.append("after the look: \(check.state(for: "/a"))") }
        // The field already says /b; its look has not begun.
        if check.state(for: "/b") != .looking { failures.append("/b shows what /a has") }
        let gate = DispatchSemaphore(value: 0)
        let slow = Task { await check.run("/slow", delay: .zero) { gate.wait(); return hook($0) } }
        try? await Task.sleep(for: .milliseconds(50))
        if check.state(for: "/slow") != .looking { failures.append("open during the look") }
        await check.run("/b", delay: .zero, look: { _ in [] })
        gate.signal()
        await slow.value
        if check.state(for: "/b") != .found([]) { failures.append("a late look at another folder: \(check.state(for: "/b"))") }
        return failures
    }

    private static func noAnswer() async -> [String] {
        let check = FolderCheck(), gate = DispatchSemaphore(value: 0), start = ContinuousClock.now
        // Not forever, in case nothing gives up on it.
        await check.run("/away", delay: .zero, limit: .milliseconds(100)) { _ in _ = gate.wait(timeout: .now() + 2); return [] }
        gate.signal()
        var failures = check.state(for: "/away") == .unread ? [] : ["no answer: \(check.state(for: "/away"))"]
        if ContinuousClock.now - start > .seconds(1) { failures.append("held for \(ContinuousClock.now - start)") }
        await check.run("/no such folder", delay: .zero)
        if check.state(for: "/no such folder") != .found([]) { failures.append("a folder to be made: \(check.state(for: "/no such folder"))") }
        return failures
    }
}
