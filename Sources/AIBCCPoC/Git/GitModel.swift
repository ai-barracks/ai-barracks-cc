import Foundation

/// One changed path under the barrack (`git status` porcelain v2).
struct GitChange: Equatable, Identifiable {
    enum Kind: Equatable { case tracked, renamed, unmerged, untracked }

    let kind: Kind
    /// Index / worktree status letters ("." = unchanged).
    let index: Character
    let worktree: Character
    /// Path relative to the repository root.
    let path: String
    let originalPath: String?

    var id: String { path }
    var isStaged: Bool { kind != .untracked && index != "." }
    var isModified: Bool { kind != .untracked && worktree != "." }
}

/// v1 `get_git_status`, repo- and monorepo-aware: counts and changes are
/// limited to the barrack directory (`-- .` from inside it), branch and
/// ahead/behind are the repository's.
struct GitState: Equatable {
    var branch = ""
    var upstream: String?
    var ahead = 0
    var behind = 0
    var changes: [GitChange] = []

    var staged: Int { changes.filter(\.isStaged).count }
    var modified: Int { changes.filter(\.isModified).count }
    var untracked: Int { changes.filter { $0.kind == .untracked }.count }

    /// Parses `git status --porcelain=v2 --branch -z` output.
    static func parse(_ output: String) -> GitState {
        var state = GitState()
        var records = output.split(separator: "\0", omittingEmptySubsequences: true).map(String.init)[...]
        while let record = records.popFirst() {
            let fields = record.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            switch fields.first {
            case "#":
                header(fields, into: &state)
            case "1" where fields.count >= 9:
                state.changes.append(change(.tracked, fields[1], fields[8...].joined(separator: " "), nil))
            case "2" where fields.count >= 10:
                // In -z output a rename's original path is the next record.
                state.changes.append(change(.renamed, fields[1], fields[9...].joined(separator: " "), records.popFirst()))
            case "u" where fields.count >= 11:
                state.changes.append(change(.unmerged, fields[1], fields[10...].joined(separator: " "), nil))
            case "?":
                state.changes.append(GitChange(kind: .untracked, index: "?", worktree: "?", path: String(record.dropFirst(2)), originalPath: nil))
            default:
                break
            }
        }
        return state
    }

    private static func header(_ fields: [String], into state: inout GitState) {
        guard fields.count >= 3 else { return }
        let value = fields[2...].joined(separator: " ")
        switch fields[1] {
        case "branch.head": state.branch = value
        case "branch.upstream": state.upstream = value
        case "branch.ab":
            let numbers = fields[2...].compactMap { Int($0.dropFirst()) }
            if numbers.count == 2 { (state.ahead, state.behind) = (numbers[0], numbers[1]) }
        default: break
        }
    }

    private static func change(_ kind: GitChange.Kind, _ xy: String, _ path: String, _ original: String?) -> GitChange {
        let letters = Array(xy)
        return GitChange(kind: kind, index: letters.first ?? ".", worktree: letters.count > 1 ? letters[1] : ".", path: path, originalPath: original)
    }
}

/// Git for one barrack (v1 git.rs). Every command runs from the barrack
/// directory with `-- .` where a path applies, so a barrack inside a
/// larger repository only ever stages, commits and lists its own files.
struct GitRepository {
    let directory: String
    /// Extra environment (self-tests isolate the user's git config).
    var environment: [String: String] = [:]

    struct Outcome: Equatable {
        let ok: Bool
        let output: String
    }

    struct Info: Equatable {
        var isRepo = false
        /// Barrack path inside the repository ("" at the root).
        var prefix = ""
        var root = ""
        var remote = ""
        var state = GitState()
        var log: [LogEntry] = []
        /// What git said when the barrack is not in a repository (asked in
        /// English), or when its status could not be read.
        var problem = ""

        var isSubPath: Bool { !prefix.isEmpty }
        /// Issue #1: git says the folder is in no repository, so the Git screen
        /// offers to make it one. Not for a refusal such as "dubious ownership".
        var canInitialize: Bool { !isRepo && GitRepository.notARepository(problem) }
    }

    struct LogEntry: Equatable, Identifiable {
        let hash: String
        let subject: String
        let author: String
        let when: String

        var id: String { hash }
    }

    /// The environment git runs with: inherited variables that would point
    /// git at another repository, index or config are dropped (r5: an
    /// inherited GIT_DIR beat `-C` and could aim a commit at a real repo);
    /// the caller's own `extra` variables win; prompts are off.
    static func environment(inherited: [String: String] = ProcessInfo.processInfo.environment,
                            extra: [String: String]) -> [String: String] {
        let redirecting: Set = ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES",
                                "GIT_COMMON_DIR", "GIT_NAMESPACE", "GIT_PREFIX", "GIT_CONFIG", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT"]
        let kept = inherited.filter { key, _ in
            !redirecting.contains(key) && !key.hasPrefix("GIT_CONFIG_KEY_") && !key.hasPrefix("GIT_CONFIG_VALUE_")
        }
        return kept.merging(["GIT_TERMINAL_PROMPT": "0"]) { $1 }.merging(extra) { $1 }
    }

    static let executable = URL(fileURLWithPath: "/usr/bin/git")

    /// Showing a repository must not run what its settings name: the
    /// fsmonitor program, the signature checker, hooks (`status` runs
    /// post-index-change when it writes the index).
    static let readOptions = ["-c", "core.fsmonitor=false", "-c", "log.showSignature=false", "-c", "core.hooksPath=/dev/null"]
    /// Nor fetch what a partial clone lacks, by a command its remote names.
    /// No optional locks: `status` does not write the index, so a hook given
    /// in the settings (git 2.54 on; hooksPath says nothing of those) has no
    /// reason to run, and an agent's own git never finds the index locked.
    static let readEnvironment = ["GIT_NO_LAZY_FETCH": "1", "GIT_OPTIONAL_LOCKS": "0"]

    /// `english`: git's messages untranslated (LC_ALL=C), for the answers
    /// the app reads rather than shows. What the user asked for runs as is.
    func run(_ arguments: [String], english: Bool = false) async -> Outcome {
        await run(arguments, adding: english ? ["LC_ALL": "C"] : [:])
    }

    private func run(_ arguments: [String], adding more: [String: String]) async -> Outcome {
        let result = await raw(arguments, adding: more)
        return Outcome(ok: result.status == 0, output: result.output.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// What `info` reads on its own, without the user asking for it.
    private func read(_ arguments: [String], english: Bool = false) async -> Outcome {
        await run(Self.readOptions + arguments, adding: Self.readEnvironment.merging(english ? ["LC_ALL": "C"] : [:]) { $1 })
    }

    /// git's answer, read in English, for a folder that is in no repository.
    static func notARepository(_ message: String) -> Bool { message.contains("not a git repository") }

    func info(logCount: Int = 30) async -> Info {
        let prefix = await read(["rev-parse", "--show-prefix"])
        guard prefix.ok else { return Info(problem: await read(["rev-parse", "--show-toplevel"], english: true).output) }
        var info = Info(isRepo: true, prefix: prefix.output)
        // First: the one command that runs the filters `reading` just checked.
        // Not into submodules: their settings name commands of their own.
        let status = await raw(Self.readOptions + ["status", "--porcelain=v2", "--branch", "-z", "--ignore-submodules=dirty", "--", "."],
                               adding: Self.readEnvironment)
        // Not an empty list of changes: that would read as "nothing to commit".
        guard status.status == 0 else {
            info.problem = Self.statusProblem(status.output, status.status)
            return info
        }
        info.state = GitState.parse(status.output)
        info.root = await read(["rev-parse", "--show-toplevel"]).output
        let remote = await read(["remote", "get-url", "origin"])
        info.remote = remote.ok ? remote.output : ""
        let separator = "\u{1F}"
        let log = await read(["log", "-\(logCount)", "--format=%h\(separator)%s\(separator)%an\(separator)%ar", "--", "."])
        info.log = log.ok ? log.output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: Character(separator), omittingEmptySubsequences: false).map(String.init)
            return parts.count == 4 ? LogEntry(hash: parts[0], subject: parts[1], author: parts[2], when: parts[3]) : nil
        } : []
        return info
    }

    /// Why `git status` gave no answer: the `fatal:` line git ends with, else
    /// how it ended. Never the rest: an `error:` line repeats the filter command
    /// with its arguments, and the filter itself may have said anything.
    static func statusProblem(_ output: String, _ status: Int32) -> String {
        guard status != AppConstants.ChildProcess.unknownStatus else { return "git status가 제때 끝나지 않았습니다" }
        let reason = output.split { $0.isNewline || $0 == "\0" }.last { $0.hasPrefix("fatal: ") }
        guard status == AppConstants.Git.fatalStatus, let reason else { return "git status가 실패했습니다(종료 코드 \(status))" }
        return ShownLine.of(String(reason), limit: AppConstants.Git.problemLength)
    }

    /// Stages and commits only the barrack's own changes (`--only` with a
    /// pathspec): other paths already staged in the repository stay staged
    /// and out of this commit (v1 `git add -- <barrack>; git commit` took
    /// them along).
    func commit(message: String) async -> Outcome {
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return Outcome(ok: false, output: "커밋 메시지가 비었습니다") }
        let add = await run(["add", "-A", "--", "."])
        guard add.ok else { return add }
        return await run(["commit", "-m", message, "--", "."])
    }

    /// Issue #1 "Git 초기화가 안된 Barrack": `git init` in the barrack folder,
    /// no commit — only when git, asked in English, says the folder is in no
    /// repository: never a repository nested in another, never over a refusal
    /// such as "dubious ownership". `aib init` does the same for a new barrack
    /// (aib 1.13); this is for one made before or with `--no-git`.
    func initialize() async -> Outcome {
        let probe = await run(["rev-parse", "--show-toplevel"], english: true)
        if probe.ok { return Outcome(ok: false, output: "이미 저장소 안입니다: \(probe.output)") }
        guard Self.notARepository(probe.output) else { return Outcome(ok: false, output: probe.output) }
        let made = await run(["init", "-q"])
        return made.ok ? Outcome(ok: true, output: "Git 저장소를 만들었습니다 — 아직 커밋은 없습니다") : made
    }

    /// `git push`, setting the upstream when the branch has none.
    func push(_ state: GitState) async -> Outcome {
        guard !state.branch.isEmpty else { return Outcome(ok: false, output: "올릴 브랜치를 확인하지 못했습니다") }
        guard state.upstream == nil else { return await run(["push"]) }
        return await run(["push", "-u", "origin", state.branch])
    }

    /// Porcelain output keeps leading spaces and NULs: no trimming.
    private func raw(_ arguments: [String], adding more: [String: String]) async -> (output: String, status: Int32) {
        await ProcessOutput.runWithStatus(Self.executable, ["-C", directory] + arguments, in: directory,
                                          completeEnvironment: Self.environment(extra: environment).merging(more) { $1 })
    }
}
