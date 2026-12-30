import CryptoKit
import Darwin
import Foundation

/// One agent whose conversation size is wanted.
struct ContextTarget: Equatable, Sendable, Identifiable {
    enum Source: Equatable, Sendable {
        case claude(conversation: String)
        /// `session`: aib's session ID; nil when aib knows none (no Codex hook).
        case codex(session: String?, barrackPath: String)
    }

    let id: String
    let source: Source
    /// The agent's process: its environment says where it keeps transcripts.
    let pid: pid_t
    /// The terminal's process here, if the agent runs in one.
    var paneRoot: pid_t?

    var client: ContextClient { if case .claude = source { .claude } else { .codex } }

    /// nil: an older aib (before 1.17.1) or a client without a transcript we know.
    static func source(of session: LiveSession, barrackPath: String) -> Source? {
        switch session.source {
        case "claude_hook": session.conversation.map { .claude(conversation: $0) }
        case "codex_hook": .codex(session: session.id, barrackPath: barrackPath)
        default: nil
        }
    }
}

/// Which file is a session's transcript. Only a file that surely is: another
/// conversation's size would look just as real.
struct TranscriptFinder: Sendable {
    /// Where the app's own environment has them; an agent's own setting goes first.
    var claudeHome = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    var codexHome = CodexTranscript.home
    var environment: @Sendable (pid_t) -> [String: String] = { ProcessTree.words(of: $0).environment }
    var open: @Sendable (pid_t?) -> [URL] = { CodexTranscript.openTranscripts(under: $0) }

    func path(of target: ContextTarget) -> String? {
        switch target.source {
        case let .claude(conversation):
            return claude(conversation, home: home("CLAUDE_CONFIG_DIR", of: target.pid) ?? claudeHome)
        case let .codex(session, barrackPath):
            guard let hash = session.flatMap({ Self.threadHash(of: $0, barrackPath: barrackPath) }) else { return openInPane(target.paneRoot) }
            return CodexTranscript.recentTranscripts(in: home("CODEX_HOME", of: target.pid) ?? codexHome, window: .infinity)
                .first { Self.thread(of: $0).map(Self.hash) == hash }?.path
        }
    }

    private func home(_ variable: String, of pid: pid_t) -> URL? {
        guard pid > 0, let path = environment(pid)[variable], path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// `projects/<folder>/<conversation>.jsonl`. A conversation that went on
    /// in another folder has a file in each: the one written last.
    private func claude(_ conversation: String, home: URL) -> String? {
        guard conversation.range(of: #"^[A-Za-z0-9-]+$"#, options: .regularExpression) != nil else { return nil }
        let projects = home.appendingPathComponent("projects").path
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: projects)) ?? []
        return folders.map { "\(projects)/\($0)/\(conversation).jsonl" }
            .compactMap { path in FileStamp(path).map { (path, $0) } }
            .max { $0.1.modified < $1.1.modified }?.0
    }

    // MARK: - Codex

    /// aib calls a Codex session `codex-native-<SHA-256 of the thread ID>`; for
    /// one it started itself it notes the hash in `sessions/.live/native`,
    /// the thread that runs now last.
    static func threadHash(of session: String, barrackPath: String) -> String? {
        let own = "codex-native-"
        if session.hasPrefix(own) { return String(session.dropFirst(own.count)) }
        guard session.range(of: #"^[A-Za-z0-9-]+$"#, options: .regularExpression) != nil,
              case let .success(note) = BoundedFile.read("\(barrackPath)/sessions/.live/native/\(session).wrapper", limit: AppConstants.Context.metaBytes)
        else { return nil }
        return String(decoding: note, as: UTF8.self).split(whereSeparator: \.isWhitespace).last { $0.count == 64 }.map(String.init)
    }

    static func hash(_ thread: String) -> String {
        SHA256.hash(data: Data(thread.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// `rollout-<time>-<thread ID>.jsonl`
    private static func thread(of file: URL) -> String? {
        let name = file.deletingPathExtension().lastPathComponent
        return name.count > 36 ? String(name.suffix(36)) : nil
    }

    /// Without aib's hash: what the terminal's own process holds open. Its
    /// subagents' files are open beside it.
    private func openInPane(_ root: pid_t?) -> String? {
        guard let root else { return nil }
        return open(root).filter { !Self.isSubagent($0) }
            .compactMap { file in FileStamp(file.path).map { (file.path, $0) } }
            .max { $0.1.modified < $1.1.modified }?.0
    }

    private static func isSubagent(_ file: URL) -> Bool {
        guard case let .success(head) = BoundedFile.head(file.path, limit: AppConstants.Context.metaBytes) else { return true }
        return [#""thread_source":"subagent""#, #""source":{"subagent""#].contains { head.range(of: Data($0.utf8)) != nil }
    }
}

/// A file's size and time: the same twice means nothing was written.
struct FileStamp: Equatable, Sendable {
    let size: Int64
    let modified: TimeInterval

    init?(_ path: String) {
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        size = info.st_size
        modified = TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1e9
    }
}

/// Reads the sizes off the main thread, each file only when it changed.
actor ContextReader {
    typealias Scan = @Sendable (_ path: String, _ client: ContextClient) -> ContextUsage?

    private struct Seen { let stamp: FileStamp; let usage: ContextUsage? }
    /// A Codex session's file stays the same one; looking for it walks all of them.
    private struct Found { let hash: String; let pid: pid_t; let path: String?; let at: Date }

    private let finder: TranscriptFinder
    private let scan: Scan
    private var seen: [String: Seen] = [:]
    private var found: [String: Found] = [:]

    init(finder: TranscriptFinder = TranscriptFinder(), scan: @escaping Scan = { ContextUsage.look(at: $0, client: $1).usage }) {
        self.finder = finder
        self.scan = scan
    }

    /// By target ID; what is not known is not in it.
    func read(_ targets: [ContextTarget], now: Date = Date()) -> [String: ContextUsage] {
        let files = targets.compactMap { target in path(of: target, now: now).map { (target: target, path: $0) } }
        var next: [String: Seen] = [:], usage: [String: ContextUsage] = [:]
        for (target, path) in files {
            guard let stamp = FileStamp(path) else { continue }
            let known = next[path] ?? seen[path].flatMap { $0.stamp == stamp ? $0 : nil } ?? Seen(stamp: stamp, usage: scan(path, target.client))
            next[path] = known
            usage[target.id] = known.usage
        }
        seen = next
        let ids = Set(targets.map(\.id))
        found = found.filter { ids.contains($0.key) }
        return usage
    }

    private func path(of target: ContextTarget, now: Date) -> String? {
        guard case let .codex(session, barrackPath) = target.source, let session,
              let hash = TranscriptFinder.threadHash(of: session, barrackPath: barrackPath) else { return finder.path(of: target) }
        if let known = found[target.id], known.hash == hash, known.pid == target.pid {
            if let path = known.path, FileStamp(path) != nil { return path }
            if known.path == nil, now.timeIntervalSince(known.at) < AppConstants.Context.retry { return nil }
        }
        let path = finder.path(of: target)
        found[target.id] = Found(hash: hash, pid: target.pid, path: path, at: now)
        return path
    }
}
