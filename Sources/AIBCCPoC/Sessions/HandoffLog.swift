import Darwin
import Foundation

/// Experiment E1 (docs/EXPERIMENTS.md): which way each Continue sheet went, as
/// one JSON line in the barrack's `sessions/.handoff/log.jsonl`, next to the
/// lines aib writes when it writes a handoff file. No paths, prompts or query.
/// aib owns that folder: the app never creates it and never writes through a
/// symlink (the same rule as `aib handoff`).
enum HandoffLog {
    enum Choice: String, Sendable { case handoff, legacy, cancel }

    private struct Entry: Encodable {
        let ts: String
        let event = "continue"
        let choice: String
        let phase: String
        let src: String
        let client: String
        let app: String
        let aib: String?
    }

    static func line(_ choice: Choice, phase: String, sessionID: String, client: String, app: String, aib: String?,
                     now: Date = Date()) -> String {
        let entry = Entry(ts: ISO8601DateFormatter().string(from: now), choice: choice.rawValue, phase: phase,
                          src: sessionID, client: client, app: app, aib: aib)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(entry)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// "2.5.2", or "dev" for a development build.
    static var appVersion: String {
        let label = AppVersion.label
        return label.hasPrefix("v") ? String(label.dropFirst()) : label
    }

    /// Appends `line` when `sessions/.handoff` is a real folder (aib made it on
    /// the preview). Returns whether the line was written.
    @discardableResult
    static func append(_ line: String, barrack: String) -> Bool {
        guard !line.isEmpty else { return false }
        let sessions = (barrack as NSString).appendingPathComponent(AppConstants.Handoff.sessionsFolder)
        let folder = (sessions as NSString).appendingPathComponent(AppConstants.Handoff.logFolder)
        guard isRealDirectory(sessions), isRealDirectory(folder) else { return false }
        let file = (folder as NSString).appendingPathComponent(AppConstants.Handoff.logFile)
        // O_NOFOLLOW: a symlinked log file fails here instead of being followed.
        let fd = open(file, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, AppConstants.Handoff.logMode)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        let bytes = Array((line + "\n").utf8)
        return bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) } == bytes.count
    }

    /// lstat: a directory itself, not a symlink to one.
    private static func isRealDirectory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }
}
