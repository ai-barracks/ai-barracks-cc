import CryptoKit
import Foundation

/// The commands a repository's own settings run whenever its status is read:
/// `filter.<name>.clean` / `.process`, and `lfs.extension.<name>.clean`, which
/// the user's own Git LFS filter runs. The other commands a status or log
/// can run are turned off (`GitRepository.readOptions`). These are not: with
/// them off, unchanged files read as modified. So the Git screen asks.
enum CommandFilters: Equatable, Sendable {
    case none
    /// names: the settings to show. fingerprint: whether to ask again.
    case found(names: [String], fingerprint: String)
    /// The settings could not be read (damaged file…): nothing is read by
    /// itself, and the screen shows what git said.
    case unreadable(String)

    /// `git config --null --show-scope --get-regexp`: scope NUL name LF value
    /// NUL. Only the repository's own settings count (its includes read as
    /// `local` too); the user's global ones are the user's choice. The values
    /// may hold secrets: they go into the fingerprint and nowhere else. Their
    /// order counts, since the last value of a name is the one git runs.
    static func parse(_ output: Data) -> CommandFilters {
        let fields = output.split(separator: 0, omittingEmptySubsequences: false).dropLast().map { Data($0) }
        guard fields.count.isMultiple(of: 2), output.last == 0 || output.isEmpty else { return .unreadable("git 설정을 해석하지 못했습니다") }
        let own = stride(from: 0, to: fields.count, by: 2).map { (scope: fields[$0], setting: fields[$0 + 1]) }
            .filter { ["local", "worktree"].contains(String(decoding: $0.scope, as: UTF8.self)) }
        guard !own.isEmpty else { return .none }
        let names = own.map { String(decoding: $0.setting.prefix { $0 != UInt8(ascii: "\n") }, as: UTF8.self) }
        var seen = Set<String>()
        let settings = own.reduce(into: Data()) { all, one in
            for part in [one.scope, Data([0]), one.setting, Data([0])] { all.append(part) }
        }
        return .found(names: names.filter { seen.insert($0).inserted }, fingerprint: SHA256Hex.of(settings))
    }
}

extension GitRepository {
    /// What the Git screen asks before it reads the repository.
    struct Question: Equatable {
        let names: [String]
        let fingerprint: String
    }

    enum Reading: Equatable {
        case info(Info)
        case ask(Question)
    }

    private static let filterSettings = #"^(filter|lfs\.extension)\..*\.(clean|process)$"#

    /// Reads the settings only: this command runs nothing.
    func commandFilters() async -> CommandFilters {
        let arguments = ["-C", directory, "config", "--null", "--show-scope", "--get-regexp", Self.filterSettings]
        let environment = Self.environment(extra: environment), directory = directory
        // stderr apart: a warning mixed into the answer would hide a setting.
        let options = BoundedProcess.Options(timeout: AppConstants.ChildProcess.timeout, outputLimit: AppConstants.ChildProcess.outputLimit)
        let result = await Task.detached {
            BoundedProcess.run(Self.executable, arguments, cwd: URL(fileURLWithPath: directory), environment: environment, options: options)
        }.value
        guard case let .success(output) = result else { return .unreadable("git을 실행하지 못했습니다") }
        switch output.status {
        case 0 where output.stdout.count < options.outputLimit: return CommandFilters.parse(output.stdout)
        case 0: return .unreadable("git 설정이 너무 큽니다")
        case 1: return .none
        default:
            let message = String(decoding: output.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return .unreadable(message.isEmpty ? "git 설정을 읽지 못했습니다(종료 코드 \(output.status))" : message)
        }
    }

    /// The repository for the Git screen, or the question to answer first.
    /// The settings are checked at every refresh, right before the reading.
    /// `allowed`: the fingerprint the user agreed to.
    func reading(allowed: String?) async -> Reading {
        switch await commandFilters() {
        case .none: return .info(await info())
        case let .unreadable(message): return .info(Info(problem: message))
        case let .found(names, fingerprint):
            guard fingerprint == allowed else { return .ask(Question(names: names, fingerprint: fingerprint)) }
            return .info(await info())
        }
    }
}

/// The settings the user agreed to run: barrack folder → fingerprint.
enum GitFilterConsent {
    static let key = "gitCommandFiltersAllowed"

    static func fingerprint(for path: String, defaults: UserDefaults = .standard) -> String? {
        (defaults.dictionary(forKey: key) as? [String: String])?[path]
    }

    static func allow(_ fingerprint: String, for path: String, defaults: UserDefaults = .standard) {
        let current = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        defaults.set(current.merging([path: fingerprint]) { $1 }, forKey: key)
    }
}
