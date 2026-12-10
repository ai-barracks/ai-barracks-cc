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
    /// the preview), under aib's lock. Blocking file work: call it off the main
    /// actor. Returns whether the line was written.
    ///
    /// Every step goes through a file descriptor (`openat` with `O_NOFOLLOW`), so
    /// a folder swapped for a symlink after a check cannot redirect the write;
    /// `O_NONBLOCK` + `fstat` refuse a FIFO or device in place of the log.
    @discardableResult
    static func append(_ line: String, barrack: String) -> Bool {
        guard !line.isEmpty else { return false }
        let root = open(barrack, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard root >= 0 else { return false }
        defer { close(root) }
        guard let sessions = openDirectory(AppConstants.Handoff.sessionsFolder, in: root) else { return false }
        defer { close(sessions) }
        guard let folder = openDirectory(AppConstants.Handoff.logFolder, in: sessions) else { return false }
        defer { close(folder) }
        guard lock(in: folder) else { return false }
        defer { unlock(in: folder) }
        return appendText(line + "\n", to: AppConstants.Handoff.logFile, in: folder)
    }

    private static func openDirectory(_ name: String, in parent: Int32) -> Int32? {
        let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        return fd >= 0 ? fd : nil
    }

    /// One `write` of the whole text to a regular file (created if missing).
    private static func appendText(_ text: String, to name: String, in folder: Int32) -> Bool {
        let fd = openat(folder, name, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, AppConstants.Handoff.logMode)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return false }
        let bytes = Array(text.utf8)
        return bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) } == bytes.count
    }

    /// aib's lock (`scripts/handoff.sh`): `mkdir .lock`, then our pid in it, so
    /// aib can reclaim it if the app dies. A lock held by someone else is waited
    /// on briefly, then the line is dropped (never taken over from here).
    /// A lock without our pid would look abandoned to aib after a minute (it would
    /// reclaim it and take its own), so a failed pid write gives the lock back.
    private static func lock(in folder: Int32) -> Bool {
        for _ in 0..<AppConstants.Handoff.lockAttempts {
            if mkdirat(folder, AppConstants.Handoff.lockFolder, AppConstants.Handoff.lockMode) == 0 {
                guard let lock = openDirectory(AppConstants.Handoff.lockFolder, in: folder) else {
                    unlinkat(folder, AppConstants.Handoff.lockFolder, AT_REMOVEDIR)
                    return false
                }
                defer { close(lock) }
                if appendText("\(getpid())\n", to: AppConstants.Handoff.lockPidFile, in: lock) { return true }
                unlinkat(lock, AppConstants.Handoff.lockPidFile, 0)
                unlinkat(folder, AppConstants.Handoff.lockFolder, AT_REMOVEDIR)
                return false
            }
            guard errno == EEXIST else { return false }
            usleep(AppConstants.Handoff.lockWaitMicroseconds)
        }
        return false
    }

    /// Only the owner unlocks (as aib does): a lock whose pid is not ours is left.
    private static func unlock(in folder: Int32) {
        guard let lock = openDirectory(AppConstants.Handoff.lockFolder, in: folder) else { return }
        defer { close(lock) }
        guard ownerPid(in: lock) == getpid() else { return }
        unlinkat(lock, AppConstants.Handoff.lockPidFile, 0)
        unlinkat(folder, AppConstants.Handoff.lockFolder, AT_REMOVEDIR)
    }

    private static func ownerPid(in lock: Int32) -> pid_t? {
        let fd = openat(lock, AppConstants.Handoff.lockPidFile, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var buffer = [UInt8](repeating: 0, count: AppConstants.Handoff.lockPidMaxBytes)
        let count = read(fd, &buffer, buffer.count)
        guard count > 0 else { return nil }
        return pid_t(String(decoding: buffer[0..<count], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
