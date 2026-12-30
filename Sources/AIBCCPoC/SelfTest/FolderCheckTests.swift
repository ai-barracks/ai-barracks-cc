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
        // aib up to 1.21.0 may change other CLIs' global hooks on init; an
        // unread version is treated the same (unsure = ask).
        for (installed, asks) in [(nil, true), ("1.0.0", true), ("1.20.3", true), ("1.21.0-beta.1", true), ("1.21.0", true),
                                  ("1.21.1", false), ("1.22.0", false), ("2.0.0", false)] as [(String?, Bool)] {
            let got = AddBarrackRules.initNeedsHookConsent(aib: installed.flatMap(ReleaseVersion.init))
            if got != asks { failures.append("hook consent for aib \(installed ?? "unread"): \(got)") }
        }
        failures += initAib()
        return .make("BA-02c", "배럭 추가: 상대 경로는 홈 기준의 한 폴더, 살펴보거나 등록·생성하는 동안 추가 단추가, 등록·생성하는 동안 경로도 잠김, aib 1.21.0 이하·버전 미확인이면 init 전에 다른 CLI hook 변경 동의, init의 aib는 한 셸에서 읽은 절대 경로·단일 버전만 믿음",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// The aib init runs: only exit 0, an absolute path and exactly one
    /// version count; the login shell's "Python 3.12.0" is not aib's version.
    private static func initAib() -> [String] {
        let begin = BarrackAdmin.initBegin, end = BarrackAdmin.initEnd, aib = "/Users/someone/.local/bin/aib"
        let wrap = { (said: String) in "\(begin)\n\(aib)\n\(said)\n\n\(end)\n" }
        var failures: [String] = []
        let cases: [(what: String, output: String, status: Int32, version: String?)] = [
            ("aib alone", wrap("aib v1.22.0"), 0, "1.22.0"),
            ("profile noise before the markers", "Python 3.12.0\nnvm 0.40.1\n" + wrap("aib v1.22.0"), 0, "1.22.0"),
            ("an old aib", "Python 3.12.0\n" + wrap("aib 1.21.0"), 0, "1.21.0"),
            ("a prerelease", wrap("aib v1.22.0-beta.1"), 0, "1.22.0-beta.1"),
            ("two lines between the markers", wrap("Python 3.12.0\naib v1.21.0"), 0, nil),
            ("two versions on the line", wrap("aib 1.21.0 (1.22.0 available)"), 0, nil),
            ("no version", wrap("aib"), 0, nil),
            ("not a full version", wrap("aib 1.21"), 0, nil),
            ("failed", wrap("aib v1.22.0"), 1, nil),
            ("timed out", wrap("aib v1.22.0"), AppConstants.ChildProcess.unknownStatus, nil),
            ("no markers", "Python 3.12.0\naib v1.21.0\n", 0, nil),
            ("no end marker", "\(begin)\n\(aib)\naib v1.22.0\n", 0, nil),
            ("a relative path", "\(begin)\naib\naib v1.22.0\n\(end)\n", 0, nil),
        ]
        for (what, output, status, version) in cases {
            let got = BarrackAdmin.parseInitAib(output, status: status)
            let expected = version.flatMap(ReleaseVersion.init).map { BarrackAdmin.InitAib(path: aib, version: $0) }
            if got != expected { failures.append("init aib, \(what): \(got.map { "\($0.path) \($0.version)" } ?? "unread")") }
        }
        let read = BarrackAdmin.parseInitAib("Python 3.12.0\n" + wrap("aib v1.22.0"), status: 0)
        if AddBarrackRules.initNeedsHookConsent(aib: read?.version) { failures.append("a verified newer aib still asks") }
        if !AddBarrackRules.initNeedsHookConsent(aib: BarrackAdmin.parseInitAib(wrap("Python 3.12.0\naib v1.21.0"), status: 0)?.version) {
            failures.append("an unsure aib does not ask")
        }
        // The verified path runs init; the rest of the command is the usual one.
        let options = InitOptions(purpose: "운영", done: ["확인"], approval: .all, claudeMemory: "off")
        let usual = AibSetup.initCommand(path: "/tmp/new barrack", options: options, dryRun: false)
        let pinned = BarrackAdmin.initCommand(path: "/tmp/new barrack", options: options, aib: "/opt/o'k aib/aib")
        let tail = String(usual.dropFirst(AibSetup.prefix.count))
        if !usual.hasPrefix(AibSetup.prefix + " 'init' '/tmp/new barrack'") { failures.append("usual init \(usual)") }
        if pinned != "AIB_NO_UPDATE_CHECK=1 AIB_NO_PROMPT=1 '/opt/o'\\''k aib/aib'" + tail { failures.append("pinned init \(pinned)") }
        return failures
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
