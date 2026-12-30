import Foundation

/// Registering and unregistering barracks through aib (v1 create_barrack,
/// remove_barrack, refresh_barracks). The registry file changes and the
/// workspace's registry watcher picks the new list up.
enum BarrackAdmin {
    struct Outcome: Equatable {
        let ok: Bool
        let output: String
    }

    /// A JSON command that did not give its JSON: an older aib, or an error.
    struct Failure: Error, Equatable {
        let output: String
        let status: Int32
        /// The installed aib lacks the command or option (older than 1.9.0).
        var isOldAib: Bool {
            ["Unknown option", "Unknown flag", "Unknown command", "Usage: aib barracks"].contains { output.contains($0) }
        }
        var message: String {
            if status == AppConstants.ChildProcess.unknownStatus { return "시간 초과" }
            if isOldAib { return "설치된 aib가 이 기능을 모릅니다 — aib \(AibSetup.minimumAib) 이상으로 업데이트하세요" }
            let last = AibJSON.lastLine(output)
            return last.isEmpty ? "종료 코드 \(status)" : last
        }
    }

    /// A new barrack with the sheet's choices: `aib init <path> --purpose …
    /// --done … --approval … --claude-memory …`. Since aib 1.8.1 init does
    /// sync's part too (GROWTH.md, docs/, the default skills, the version),
    /// so the result is the same as the CLI's (RFC v1.9 §8.2).
    /// `aib`: the absolute path `initAib()` verified, so init runs the very
    /// aib whose version was read; nil = whatever `aib` the shell finds.
    static func create(at path: String, options: InitOptions, aib: String? = nil, environment: [String: String] = [:]) async -> Outcome {
        let command = aib.map { initCommand(path: path, options: options, aib: $0) }
            ?? AibSetup.initCommand(path: path, options: options, dryRun: false)
        return await aibCommand(command, environment: environment)
    }

    /// AibSetup's init command with `aib` replaced by an absolute path.
    static func initCommand(path: String, options: InitOptions, aib: String) -> String {
        let named = AibSetup.initCommand(path: path, options: options, dryRun: false)
        return aibEnvironment + AgentLauncher.shellQuote(aib) + String(named.dropFirst(AibSetup.prefix.count))
    }

    /// The aib `aib init` will run: its absolute path and version, read in
    /// one login shell. Only for the init consent: a wrong guess there
    /// skips the person's go-ahead, so anything unsure is nil (= ask).
    struct InitAib: Equatable, Sendable {
        let path: String
        let version: ReleaseVersion
    }

    static let initBegin = "__AIB_INIT_BEGIN__"
    static let initEnd = "__AIB_INIT_END__"
    /// The markers keep the profile files' output (e.g. "Python 3.12.0") out;
    /// the empty line before the end marker keeps it on a line of its own.
    /// `whence -w` first: `whence -p` skips a function or alias named `aib`,
    /// which the shell (preview, the older-aib init) would run instead, so
    /// anything but a plain file command is "not read" (= ask).
    static let initAibProbe = "[[ $(whence -w aib) == 'aib: command' ]] || exit 1; "
        + "aib_path=$(whence -p aib) || exit 1; print -r -- \(initBegin); print -r -- \"$aib_path\"; "
        + aibEnvironment + "\"$aib_path\" version || exit 1; print -rl -- '' \(initEnd)"

    static func initAib(environment: [String: String] = [:]) async -> InitAib? {
        let result = await ProcessOutput.runWithStatus(URL(fileURLWithPath: "/bin/zsh"), UserShell.loginArguments(initAibProbe),
                                                       in: NSHomeDirectory(), environment: environment)
        guard let found = parseInitAib(result.output, status: result.status),
              FileManager.default.isExecutableFile(atPath: found.path) else { return nil }
        return found
    }

    /// Exit 0, an absolute path, and aib's own output with exactly one
    /// version in it; anything else is nil.
    static func parseInitAib(_ output: String, status: Int32) -> InitAib? {
        guard status == 0 else { return nil }
        let lines = output.components(separatedBy: .newlines)
        let trimmed = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        guard let begin = trimmed.firstIndex(of: initBegin),
              let end = trimmed[(begin + 1)...].firstIndex(of: initEnd), end > begin + 1 else { return nil }
        let path = lines[begin + 1]
        let said = trimmed[(begin + 2)..<end].filter { !$0.isEmpty }
        guard path.hasPrefix("/"), said.count == 1 else { return nil }
        let versions = said[said.startIndex].split(whereSeparator: \.isWhitespace)
            .filter { $0.range(of: #"\d\.\d"#, options: .regularExpression) != nil }
        guard versions.count == 1, let version = ReleaseVersion(String(versions[0])) else { return nil }
        return InitAib(path: path, version: version)
    }

    /// AibSetup.prefix without its trailing `aib`.
    private static let aibEnvironment = String(AibSetup.prefix.dropLast("aib".count))

    /// aib older than 1.9.0 (no init options): `aib init <path>` then
    /// `aib sync <path>`, as 2.5 did — init scaffolds the missing core files
    /// (existing ones are skipped), registers the barrack and makes sure the
    /// Claude Code hooks are in its settings (an aib up to 1.21.0 may touch
    /// other CLIs' global hooks too: the sheet asks first); sync adds what
    /// an older init left out (GROWTH.md, docs/, the default skills).
    static func create(at path: String, environment: [String: String] = [:]) async -> Outcome {
        let quoted = AgentLauncher.shellQuote(path)
        let initialized = await aib("init \(quoted)", environment: environment)
        guard initialized.ok else { return initialized }
        let synced = await aib("sync \(quoted)", environment: environment)
        return Outcome(ok: synced.ok, output: initialized.output + "\n" + synced.output)
    }

    /// An existing barrack into the list only: `aib barracks add <path>
    /// --json` changes no project file (RFC v1.9 §8.3) and reports the
    /// purpose and approval it found, with where each came from.
    static func register(_ path: String, environment: [String: String] = [:]) async -> Result<BarrackAddResult, Failure> {
        let result = await AibWriteQueue.run {
            await AibSetup.liveRunner(AibSetup.addCommand(path: path), NSHomeDirectory(), environment)
        }
        if result.status == 0, let added = AibJSON.parse(result.output, as: BarrackAddResult.self) { return .success(added) }
        return .failure(Failure(output: result.output, status: result.status))
    }

    /// `aib sync [--growth-policy] .` in the barrack, after its preview.
    /// `growthPolicy` switches GROWTH.md's two correction rows to the 1.9.0
    /// policy (the user's file: sync never does that by itself).
    static func sync(_ barrack: String, growthPolicy: Bool, environment: [String: String] = [:]) async -> Outcome {
        let command = AibSetup.syncCommand(dryRun: false, growthPolicy: growthPolicy)
        let result = await AibWriteQueue.run { await AibSetup.liveRunner(command, barrack, environment) }
        return Outcome(ok: result.status == 0, output: MaintenanceScanner.lines(result.output).joined(separator: "\n"))
    }

    /// `aib barracks remove <path>`: unregisters only; no file is deleted.
    static func remove(_ path: String, environment: [String: String] = [:]) async -> Outcome {
        await aib("barracks remove \(AgentLauncher.shellQuote(path))", environment: environment)
    }

    /// `aib barracks refresh`: re-reads every barrack's metadata and drops
    /// entries whose directory is gone.
    static func refresh(environment: [String: String] = [:]) async -> Outcome {
        await aib("barracks refresh", environment: environment)
    }

    /// Files `aib init` creates when missing, shown before it runs.
    static let scaffold = "SESSIONS.md, sessions/, wiki/, SOUL.md, RULES.md, GROWTH.md, agent.yaml, CLAUDE.md·AGENTS.md, docs/, skills/council, .gitignore"

    private static func aib(_ arguments: String, environment: [String: String]) async -> Outcome {
        await aibCommand("aib \(arguments)", environment: environment)
    }

    /// A whole command line (already quoted); writes go one at a time.
    private static func aibCommand(_ command: String, environment: [String: String]) async -> Outcome {
        await AibWriteQueue.run { await unqueued(command, environment: environment) }
    }

    private static func unqueued(_ command: String, environment: [String: String]) async -> Outcome {
        let result = await ProcessOutput.runWithStatus(URL(fileURLWithPath: "/bin/zsh"), UserShell.loginArguments(command),
                                                       in: NSHomeDirectory(), environment: environment)
        let output = MaintenanceScanner.lines(result.output).joined(separator: "\n")
        return Outcome(ok: result.status == 0, output: output)
    }
}
