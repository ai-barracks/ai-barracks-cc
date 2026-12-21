import Foundation

/// One item in the 정비 queue (spec §8): something only the user should
/// decide. Reading (scan) and doing (`command`, run in a terminal pane with
/// a dry-run first) stay separate.
struct MaintenanceItem: Identifiable, Sendable, Equatable {
    enum Kind: String, Sendable { case seal, clean, gc, wikiLint, skills, versionDrift, protocolFiles, ruleCandidates, audit }

    let kind: Kind
    let title: String
    let count: Int
    let details: [String]
    let command: String

    var id: String { kind.rawValue }
}

/// One scan of a barrack: the queue items, and (aib 1.13) the template audit
/// the Info column shows (nil: not run).
struct MaintenanceScan: Sendable {
    var items: [MaintenanceItem]
    var audit: Result<BarrackAudit, BarrackAuditClient.Failure>? = nil
}

/// Runs aib's read-only checks for one barrack and turns their output
/// into queue items. Parsing is separate so it can be tested without aib.
enum MaintenanceScanner {
    static func scan(barrack: Barrack) async -> MaintenanceScan {
        let path = barrack.path
        async let verify = run(sealCommand, in: path)
        async let clean = run("aib sessions clean --dry-run", in: path)
        async let gc = run("aib sessions gc --dry-run", in: path)
        async let lint = run("aib wiki lint", in: path)
        async let skills = run("aib skills check .", in: path)
        async let cli = run("aib version", in: path)
        async let candidates = run(RuleCandidatesClient.listCommand, in: path)
        async let audit = BarrackAuditClient.run(in: path)
        let agentVersion = (try? String(contentsOfFile: path + "/agent.yaml", encoding: .utf8))
            .flatMap { yamlValue("aib_version", in: $0) }
        let growthMissing = !FileManager.default.fileExists(atPath: path + "/GROWTH.md")
        let result = await audit
        let items = parse(verify: await verify, clean: await clean, gc: await gc, lint: await lint,
                          skills: await skills, cliVersion: await cli, barrackVersion: agentVersion, path: path,
                          growthMissing: growthMissing, candidates: await candidates, audit: try? result.get())
        return MaintenanceScan(items: items, audit: result)
    }

    /// `growthMissing` and an unsubstituted `aib_version` mean a barrack the
    /// CLI made before aib 1.8.1 (its init left sync's part out); `candidates`
    /// is `aib rules candidates --json` (empty or unparsable: no item);
    /// `audit` is aib 1.13's template audit (open gaps: one item).
    static func parse(verify: String, clean: String, gc: String, lint: String, skills: String,
                      cliVersion: String, barrackVersion: String?, path: String,
                      growthMissing: Bool = false, candidates: String = "", audit: BarrackAudit? = nil) -> [MaintenanceItem] {
        let quoted = AgentLauncher.shellQuote(path)
        var items: [MaintenanceItem] = []
        let changed = sealProblems(verify)
        if !changed.isEmpty {
            items.append(.init(kind: .seal, title: "봉인 후 바뀐 세션 기록", count: changed.count, details: changed,
                               command: "aib sessions verify"))
        }
        let removable = lines(clean).filter { $0.contains("Would delete") }
        if !removable.isEmpty {
            items.append(.init(kind: .clean, title: "빈 세션 파일 정리", count: removable.count, details: removable,
                               command: confirmThenApply("aib sessions clean --dry-run", "aib sessions clean")))
        }
        let reaped = lines(gc).filter { !$0.lowercased().contains("nothing") }
        if !reaped.isEmpty {
            items.append(.init(kind: .gc, title: "죽은 liveness·멈춘 세션 정리", count: reaped.count, details: reaped,
                               command: confirmThenApply("aib sessions gc --dry-run", "aib sessions gc")))
        }
        if let issues = firstNumber(after: "Wiki lint:", in: lint), issues > 0 {
            items.append(.init(kind: .wikiLint, title: "Wiki 점검 경고", count: issues,
                               details: Array(lines(lint).filter { $0.contains("[") }.prefix(20)),
                               command: confirmThenApply("aib wiki lint", "aib wiki lint --fix")))
        }
        let skillProblems = lines(skills).filter { !$0.contains("[OK]") }
        if !skillProblems.isEmpty {
            items.append(.init(kind: .skills, title: "Skills 연결 어긋남", count: skillProblems.count,
                               details: skillProblems, command: "aib skills doctor ."))
        }
        // `aib version` prints "aib v1.6.0": take the dotted version, without the "v".
        let cli = cliVersion.range(of: #"\d+\.\d+(\.\d+)?"#, options: .regularExpression).map { String(cliVersion[$0]) }
        let unsubstituted = barrackVersion?.contains("{{") == true
        if unsubstituted || growthMissing {
            let details = (unsubstituted ? ["agent.yaml aib_version이 치환되지 않았습니다: \(barrackVersion ?? "")"] : [])
                + (growthMissing ? ["GROWTH.md 없음 — 에이전트가 교정·성장 규칙을 읽지 못합니다"] : [])
                + ["aib sync가 빠진 파일을 만들고 버전을 맞춥니다(있는 파일은 그대로)"]
            items.append(.init(kind: .protocolFiles, title: "프로토콜 파일 빠짐", count: details.count - 1, details: details,
                               command: confirmThenApply("aib sync --dry-run \(quoted)", "aib sync \(quoted)")))
        }
        if let found = AibJSON.parse(candidates, as: RuleCandidates.self), !found.candidates.isEmpty {
            items.append(.init(kind: .ruleCandidates, title: "규칙 후보", count: found.candidates.count,
                               details: found.candidates.map { "[\($0.kind.label)] \($0.rule)" }
                                   + ["Rules 화면 위 '규칙 후보'에서 채택·기각합니다"],
                               command: "aib rules candidates"))
        }
        if let gaps = audit?.maintenanceItem { items.append(gaps) }
        if let cli, let barrackVersion, !unsubstituted, cli != barrackVersion {
            items.append(.init(kind: .versionDrift, title: "배럭 프로토콜 \(barrackVersion) → aib \(cli)", count: 1,
                               details: ["aib sync로 템플릿·프로토콜을 맞춥니다"],
                               command: confirmThenApply("aib sync --dry-run \(quoted)", "aib sync \(quoted)")))
        }
        return items
    }

    /// Shows the dry run, waits for Enter, then applies (CC v1.6.1 Sync).
    /// The apply step holds the app's aib write lock (only while it runs,
    /// not while waiting for Enter).
    static func confirmThenApply(_ dryRun: String, _ apply: String) -> String {
        "\(dryRun) && printf '\\n--- Enter를 누르면 적용, Ctrl+C로 취소 ---\\n' && read && \(AibWriteLock.wrap(apply))"
    }

    // MARK: - Helpers

    private static func run(_ command: String, in directory: String) async -> String {
        await AibShell.run(command, in: directory)
    }
}

/// Runs a command in the user's login shell with their terminal PATH (UserShell), in a directory.
enum AibShell {
    static func run(_ command: String, in directory: String) async -> String {
        await ProcessOutput.run(URL(fileURLWithPath: "/bin/zsh"), UserShell.loginArguments(command), in: directory)
    }
}

/// Output of a child process, read while it runs: reading only after exit
/// deadlocks once the output fills the 64 KiB pipe (git status of a big
/// repo, a long lint).
enum ProcessOutput {
    static func run(_ executable: URL, _ arguments: [String], in directory: String) async -> String {
        await runWithStatus(executable, arguments, in: directory).output
    }

    /// Output (stdout and stderr together) and exit status. The child runs
    /// in its own process group under BoundedProcess: a deadline from the
    /// start, capped output, the group killed on timeout and after the root
    /// exits. Cannot start → -1; timed out → `unknownStatus`. (Foundation's
    /// waitUntilExit once hung a GCD worker forever, 2026-11-02; a
    /// background descendant holding the pipe hung the read, r5.)
    static func runWithStatus(_ executable: URL, _ arguments: [String], in directory: String,
                              environment: [String: String] = [:], completeEnvironment: [String: String]? = nil,
                              timeout: TimeInterval = AppConstants.ChildProcess.timeout) async -> (output: String, status: Int32) {
        let env = completeEnvironment ?? ProcessInfo.processInfo.environment.merging(environment) { $1 }
        let options = BoundedProcess.Options(timeout: timeout, outputLimit: AppConstants.ChildProcess.outputLimit, mergeStderr: true)
        let result = await Task.detached {
            BoundedProcess.run(executable, arguments, cwd: URL(fileURLWithPath: directory), environment: env, options: options)
        }.value
        switch result {
        case let .success(output): return (String(decoding: output.stdout, as: UTF8.self), output.status)
        case .failure(.couldNotStart), .failure(.notStarted): return ("", -1)
        case .failure: return ("", AppConstants.ChildProcess.unknownStatus)
        }
    }
}

extension MaintenanceScanner {
    /// The seal check. Without `--quiet`: aib's `--quiet` prints nothing and
    /// answers by exit code alone, so reading its output found no changed
    /// session even when there was one.
    static let sealCommand = "aib sessions verify"

    /// `aib sessions verify` prints one `<modified|deleted|invalid> <id>` line
    /// per problem. `run` gives stdout and stderr together, so the "[OK] …"
    /// line and the review hints after a problem are there too; only the
    /// problem lines count.
    static func sealProblems(_ output: String) -> [String] {
        lines(output).filter { $0.range(of: #"^(modified|deleted|invalid) [A-Za-z0-9._-]+$"#, options: .regularExpression) != nil }
    }

    static func lines(_ output: String) -> [String] {
        output.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func firstNumber(after marker: String, in output: String) -> Int? {
        guard let line = lines(output).first(where: { $0.contains(marker) }) else { return nil }
        let tail = line.components(separatedBy: marker).last ?? ""
        return tail.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) }
    }

    private static func yamlValue(_ key: String, in text: String) -> String? {
        text.split(separator: "\n").first { $0.hasPrefix(key + ":") }
            .map { $0.dropFirst(key.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
    }
}
