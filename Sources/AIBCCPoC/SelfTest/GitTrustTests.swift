import Foundation

/// GT-04: opening the Git screen on a folder must not run what that
/// repository's settings name (fsmonitor, gpg, hooks, submodule filters, the
/// other side of a partial clone). Its own filters cannot be turned off
/// without a wrong status, so the screen asks first.
@MainActor
struct GitTrustTests {
    nonisolated private static let environment = [
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@example.com",
        "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@example.com",
        "GIT_CONFIG_GLOBAL": "/dev/null",
    ]

    static func run() async -> [TestResult] {
        [await test("GT-04a", "Git 화면을 여는 것만으로 저장소 설정의 명령이 실행되지 않음(fsmonitor·gpg·hook·submodule·부분 복제)", repositoryCommands),
         await test("GT-04b", "저장소의 필터: 이름만 찾고 전역 설정은 뺌, 설정이 바뀌면 지문이 달라짐, 값은 어디에도 없음", filters),
         await test("GT-04c", "필터가 있으면 묻기 전에 실행하지 않음, 허용한 설정 그대로일 때만 읽음", consent)]
    }

    private static func test(_ id: String, _ title: String, _ body: (Fixture) async -> [String]) async -> TestResult {
        let start = ContinuousClock.now
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-trust-\(UUID().uuidString)").resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: root) }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let failures = await body(Fixture(root: root))
        return .make(id, title, status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// Throwaway repositories, and scripts that leave a mark when they run.
    struct Fixture {
        let root: URL

        func git(_ name: String, _ global: String = "/dev/null") -> GitRepository {
            GitRepository(directory: root.appendingPathComponent(name).path,
                          environment: GitTrustTests.environment.merging(["GIT_CONFIG_GLOBAL": global]) { $1 })
        }

        func write(_ path: String, _ text: String) {
            let file = root.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: file)
        }

        func script(_ name: String, _ body: String) -> String {
            write("\(name).sh", "#!/bin/sh\necho ran >> '\(mark(name).path)'\n\(body)\n")
            let path = root.appendingPathComponent("\(name).sh").path
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            return path
        }

        func repository(_ name: String) async -> GitRepository {
            write("\(name)/a.txt", "aaaa\n")
            let repo = git(name)
            for arguments in [["init", "-q", "-b", "main"], ["add", "-A"], ["commit", "-q", "-m", "one"]] { _ = await repo.run(arguments) }
            return repo
        }

        /// Only the time changes: with another size git does not read the
        /// file, no filter runs, and the test would pass for nothing.
        func touch(_ path: String, _ day: Int) {
            let date = Date(timeIntervalSince1970: 1_600_000_000 + Double(day) * 86_400)
            try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: root.appendingPathComponent(path).path)
        }

        /// Whether the script ran since the last question.
        func ran(_ name: String) -> Bool {
            defer { try? FileManager.default.removeItem(at: mark(name)) }
            return FileManager.default.fileExists(atPath: mark(name).path)
        }

        private func mark(_ name: String) -> URL { root.appendingPathComponent("\(name).ran") }
    }

    /// `plain`: the same reading without the app's options must run the
    /// script, or the fixture proves nothing.
    private static func check(_ name: String, _ fixture: Fixture, _ repo: GitRepository, file: String, plain: [String]) async -> [String] {
        fixture.touch(file, 1)
        _ = await repo.run(plain)
        guard fixture.ran(name) else { return ["\(name): plain git did not run it"] }
        fixture.touch(file, 2)
        let info = await repo.info()
        return (fixture.ran(name) ? ["\(name) ran"] : []) + (info.isRepo ? [] : ["\(name): not read"])
    }

    private static let status = ["status", "--porcelain=v2", "--branch", "-z", "--", "."]

    private static func repositoryCommands(_ fixture: Fixture) async -> [String] {
        let monitored = await fixture.repository("monitored")
        _ = await monitored.run(["config", "core.fsmonitor", fixture.script("fsmonitor", "printf '/\\0'")])
        let hooked = await fixture.repository("hooked")
        let hook = fixture.script("hook", "exit 0")
        try? FileManager.default.createDirectory(at: fixture.root.appendingPathComponent("hooked/.git/hooks"), withIntermediateDirectories: true)
        try? FileManager.default.copyItem(atPath: hook, toPath: fixture.root.appendingPathComponent("hooked/.git/hooks/post-index-change").path)
        let configured = await check("fsmonitor", fixture, monitored, file: "monitored/a.txt", plain: status)
            + (await check("hook", fixture, hooked, file: "hooked/a.txt", plain: status))
        let signed = await signedCommit(fixture)
        let gpg = await check("gpg", fixture, signed, file: "signed/a.txt", plain: ["log", "-1"])
        let partial = await partialClone(fixture)
        return configured + gpg + (await submodule(fixture)) + partial
    }

    /// A commit with a signature, and a repository that shows signatures.
    private static func signedCommit(_ fixture: Fixture) async -> GitRepository {
        let repo = await fixture.repository("signed")
        let tree = await repo.run(["rev-parse", "HEAD^{tree}"]).output
        fixture.write("commit", "tree \(tree)\nauthor t <t@example.com> 1700000000 +0000\ncommitter t <t@example.com> 1700000000 +0000\n"
            + "gpgsig -----BEGIN PGP SIGNATURE-----\n \n aaaa\n -----END PGP SIGNATURE-----\n\nsigned\n")
        let commit = await repo.run(["hash-object", "-t", "commit", "-w", fixture.root.appendingPathComponent("commit").path]).output
        _ = await repo.run(["update-ref", "refs/heads/main", commit])
        _ = await repo.run(["config", "gpg.program", fixture.script("gpg", "exit 1")])
        _ = await repo.run(["config", "log.showSignature", "true"])
        return repo
    }

    /// The outer repository's settings do not name what a submodule runs. A
    /// submodule on another commit still shows as changed.
    private static func submodule(_ fixture: Fixture) async -> [String] {
        _ = await fixture.repository("library")
        let outer = await fixture.repository("outer")
        let source = fixture.root.appendingPathComponent("library").path
        _ = await outer.run(["-c", "protocol.file.allow=always", "submodule", "--quiet", "add", source, "sub"])
        _ = await outer.run(["commit", "-q", "-m", "submodule"])
        let inner = fixture.git("outer/sub")
        fixture.write("outer/.git/modules/sub/info/attributes", "* filter=x\n")
        _ = await inner.run(["config", "filter.x.clean", fixture.script("submodule", "cat")])
        let found = await outer.commandFilters() == .none ? [] : ["submodule: the outer repository named it"]
        let failures = await check("submodule", fixture, outer, file: "outer/sub/a.txt", plain: status)
        _ = await inner.run(["commit", "-q", "--allow-empty", "-m", "two"])
        let changes = await outer.info().state.changes.map(\.path)
        return found + failures + (changes == ["sub"] ? [] : ["submodule on another commit shows as \(changes)"])
    }

    /// A partial clone fetches what it lacks through the command its remote names.
    private static func partialClone(_ fixture: Fixture) async -> [String] {
        let origin = await fixture.repository("origin")
        _ = await origin.run(["config", "uploadpack.allowFilter", "true"])
        let command = fixture.script("fetch", "exec /usr/bin/git upload-pack \"$@\"")
        for name in ["partial", "partial2"] {
            _ = await origin.run(["clone", "-q", "--filter=tree:0", "--no-checkout", "file://\(origin.directory)", fixture.root.appendingPathComponent(name).path])
            _ = await fixture.git(name).run(["config", "remote.origin.uploadpack", command])
        }
        _ = fixture.ran("fetch")
        _ = await fixture.git("partial").run(["log", "-1", "--format=%h", "--", "."])
        guard fixture.ran("fetch") else { return ["fetch: plain git did not run it"] }
        _ = await fixture.git("partial2").info()
        return fixture.ran("fetch") ? ["fetch ran"] : []
    }

    // MARK: - The repository's own filters

    private static let secret = "tok-5f2c"

    private static func filters(_ fixture: Fixture) async -> [String] {
        fixture.write("global", "[filter \"lfs\"]\n\tclean = git-lfs clean -- %f\n\tprocess = git-lfs filter-process\n")
        _ = await fixture.repository("own")
        let repo = fixture.git("own", fixture.root.appendingPathComponent("global").path)
        var failures: [String] = []
        if await repo.commandFilters() != .none { failures.append("asked about the user's own settings") }
        let script = fixture.script("own", "cat")
        _ = await repo.run(["config", "filter.x.clean", "\(script) \(secret)"])
        guard case let .found(names, first) = await repo.commandFilters() else { return failures + ["not found"] }
        if names != ["filter.x.clean"] { failures.append("names \(names)") }
        if "\(await repo.commandFilters())".contains(secret) { failures.append("the value is in the answer") }
        fixture.write("own.sh", "#!/bin/sh\ncat -u\n")
        if await repo.commandFilters() != .found(names: names, fingerprint: first) { failures.append("the script's text changed the answer") }
        // Each change from here on must be asked about again.
        var seen = [first]
        let changes: [(String, [String])] = [
            ("value", ["config", "filter.x.clean", "\(script) other"]), ("name", ["config", "filter.Y y.process", "p"]),
            ("second value", ["config", "--add", "filter.x.clean", "last"]), ("Git LFS extension", ["config", "lfs.extension.e.clean", "c"]), ("include", ["config", "include.path", "more"]),
        ]
        fixture.write("own/.git/more", "[filter \"z\"]\n\tclean = q\n")
        for (what, arguments) in changes {
            _ = await repo.run(arguments)
            guard case let .found(_, next) = await repo.commandFilters(), !seen.contains(next) else { failures.append("\(what): same fingerprint"); continue }
            seen.append(next)
        }
        fixture.write("own/.git/more", "[filter \"z\"]\n\tclean = r\n")
        if case let .found(names, next) = await repo.commandFilters() {
            if seen.contains(next) { failures.append("included value: same fingerprint") }
            if names != ["filter.x.clean", "filter.Y y.process", "lfs.extension.e.clean", "filter.z.clean"] { failures.append("all names \(names)") }
        }
        let order = { (values: [String]) in CommandFilters.parse(Data(values.map { "local\0filter.x.clean\n\($0)\0" }.joined().utf8)) }
        if order(["a", "b"]) == order(["b", "a"]) { failures.append("another last value: same fingerprint") }
        let many = Data((1 ... 50_000).map { "local\0filter.f\($0).clean\nx\0" }.joined().utf8), before = ContinuousClock.now
        if case let .found(names, _) = CommandFilters.parse(many), names.count == 50_000, ContinuousClock.now - before < .seconds(5) {} else { failures.append("many settings hold the screen") }
        fixture.write("own/.git/config", "[broken\n")
        if case let .unreadable(message) = await repo.commandFilters(), !message.isEmpty {} else { failures.append("a damaged config read as fine") }
        if await fixture.git(".").commandFilters() != .none { failures.append("asked outside a repository") }
        return failures
    }

    private static func consent(_ fixture: Fixture) async -> [String] {
        let suite = "aibcc-trust-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return ["no scratch defaults"] }
        defer { defaults.removePersistentDomain(forName: suite) }
        let repo = await fixture.repository("asks")
        fixture.write("asks/.gitattributes", "a.txt filter=x\n")
        _ = await repo.run(["config", "filter.x.clean", "\(fixture.script("asks", "cat")) \(secret)"])
        fixture.touch("asks/a.txt", 1)
        let read = { await repo.reading(allowed: GitFilterConsent.fingerprint(for: repo.directory, defaults: defaults)) }
        var failures: [String] = []
        guard case let .ask(question) = await read() else { return ["read without asking"] }
        if fixture.ran("asks") { failures.append("ran before the answer") }
        if question.names != ["filter.x.clean"] { failures.append("asked about \(question.names)") }
        GitFilterConsent.allow(question.fingerprint, for: repo.directory, defaults: defaults)
        if "\(defaults.persistentDomain(forName: suite) ?? [:])".contains(secret) { failures.append("the value was saved") }
        guard case let .info(info) = await read(), info.isRepo else { return failures + ["asked again after the answer"] }
        if !fixture.ran("asks") { failures.append("the allowed filter did not run: wrong status") }
        _ = await repo.run(["config", "filter.x.clean", "\(fixture.script("asks", "cat")) changed"])
        fixture.touch("asks/a.txt", 2)
        if case .info = await read() { failures.append("read a changed setting without asking") }
        if fixture.ran("asks") { failures.append("the changed setting ran") }
        if GitFilterConsent.fingerprint(for: "/elsewhere", defaults: defaults) != nil { failures.append("the answer counts for another folder") }
        fixture.write("asks/.git/config", "[broken\n")
        guard case let .info(damaged) = await read() else { return failures + ["asked about a damaged config"] }
        if damaged.isRepo || damaged.problem.isEmpty || damaged.canInitialize { failures.append("a damaged config: \(damaged.problem)") }
        let phases = [GitView.phase(shownFor: "/a", barrackID: "/a", info: .init(), question: question),
                      GitView.phase(shownFor: "/b", barrackID: "/a", info: .init(), question: question)]
        if phases != [.asking, .loading] { failures.append("screen \(phases)") }
        let shown = GitFilterQuestion.shown((1 ... 10).map { "filter.\($0)\u{202E}\n.clean" })
        if shown.count != AppConstants.Git.visibleFilters + 1 || shown.first != "filter.1 .clean" || shown.last != "외 2개" { failures.append("shown \(shown)") }
        return failures
    }
}
