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
                      evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)]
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
