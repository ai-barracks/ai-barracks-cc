import Darwin
import Foundation

/// Experiment E1 (docs/EXPERIMENTS.md): which way each Continue sheet went, as
/// one JSON line in the barrack's `sessions/.handoff/log.jsonl`, next to the
/// lines aib writes when it writes a handoff file. No paths, prompts or query.
/// aib owns that folder: the app never creates it and never writes through a
/// symlink (the same rule as `aib handoff`).
enum HandoffLog {
    enum Choice: String, Sendable { case handoff, legacy, cancel }

    typealias Writer = (Int32, UnsafeRawPointer, Int) -> Int

    /// Self-test seams: points between the lock steps (to play aib reclaiming the
    /// lock) and the write used for the log line (to inject short writes).
    struct Hooks {
        var afterMkdir: (() -> Void)?
        var afterOpenLock: (() -> Void)?
        var beforeUnlock: (() -> Void)?
        var write: Writer
        static var standard: Hooks { Hooks(afterMkdir: nil, afterOpenLock: nil, beforeUnlock: nil, write: { Darwin.write($0, $1, $2) }) }
    }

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
    static func append(_ line: String, barrack: String, hooks: Hooks = .standard) -> Bool {
        guard !line.isEmpty else { return false }
        let root = open(barrack, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard root >= 0 else { return false }
        defer { close(root) }
        guard let sessions = openDirectory(AppConstants.Handoff.sessionsFolder, in: root) else { return false }
        defer { close(sessions) }
        guard let folder = openDirectory(AppConstants.Handoff.logFolder, in: sessions) else { return false }
        defer { close(folder) }
        guard let held = lock(in: folder, hooks: hooks) else { return false }
        defer { hooks.beforeUnlock?(); unlock(held, in: folder) }
        return appendLog(line + "\n", in: folder, write: hooks.write)
    }

    private static func openDirectory(_ name: String, in parent: Int32) -> Int32? {
        let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        return fd >= 0 ? fd : nil
    }

    /// The whole text to a regular log file (created if missing). A short or failed
    /// write is cut back to the old size, so aib's next line never lands on half of ours.
    private static func appendLog(_ text: String, in folder: Int32, write: Writer) -> Bool {
        let fd = openat(folder, AppConstants.Handoff.logFile, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC,
                        AppConstants.Handoff.logMode)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return false }
        if writeAll(fd, Array(text.utf8), write: write) { return true }
        _ = ftruncate(fd, info.st_size)
        return false
    }

    /// Writes every byte, retrying EINTR and continuing after a short write.
    private static func writeAll(_ fd: Int32, _ bytes: [UInt8], write: Writer) -> Bool {
        var offset = 0
        while offset < bytes.count {
            let count = bytes.withUnsafeBytes { write(fd, $0.baseAddress! + offset, $0.count - offset) }
            if count > 0 { offset += count; continue }
            if count < 0 && errno == EINTR { continue }
            return false
        }
        return true
    }

    /// The lock folder we made, held open from taking it until giving it back.
    private struct Held { let fd: Int32; let device: dev_t; let inode: ino_t }

    /// aib's lock (`scripts/handoff.sh`): `mkdir .lock`, then our pid in it, so aib
    /// can reclaim it if the app dies. A lock held by someone else is waited on
    /// briefly, then the line is dropped (never taken over from here).
    private static func lock(in folder: Int32, hooks: Hooks) -> Held? {
        for _ in 0..<AppConstants.Handoff.lockAttempts {
            if mkdirat(folder, AppConstants.Handoff.lockFolder, AppConstants.Handoff.lockMode) == 0 {
                hooks.afterMkdir?()
                return claim(in: folder, hooks: hooks)
            }
            guard errno == EEXIST else { return nil }
            usleep(AppConstants.Handoff.lockWaitMicroseconds)
        }
        return nil
    }

    /// The folder we made is ours once our pid is in it (created with O_EXCL, so an
    /// aib pid already there is never appended to) and `.lock` still names that same
    /// folder. If aib reclaimed it in between, its lock is left exactly as it is.
    private static func claim(in folder: Int32, hooks: Hooks) -> Held? {
        guard let fd = openDirectory(AppConstants.Handoff.lockFolder, in: folder) else { return nil }
        var info = stat()
        guard fstat(fd, &info) == 0 else { close(fd); return nil }
        let held = Held(fd: fd, device: info.st_dev, inode: info.st_ino)
        hooks.afterOpenLock?()
        let pid = openat(fd, AppConstants.Handoff.lockPidFile, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, AppConstants.Handoff.logMode)
        guard pid >= 0 else {
            if errno != EEXIST, isCurrent(held, in: folder) { unlinkat(folder, AppConstants.Handoff.lockFolder, AT_REMOVEDIR) }
            close(fd)
            return nil
        }
        let wrote = writeAll(pid, Array("\(getpid())\n".utf8), write: { Darwin.write($0, $1, $2) })
        close(pid)
        if wrote && isCurrent(held, in: folder) { return held }
        unlinkat(fd, AppConstants.Handoff.lockPidFile, 0)
        if isCurrent(held, in: folder) { unlinkat(folder, AppConstants.Handoff.lockFolder, AT_REMOVEDIR) }
        close(fd)
        return nil
    }

    /// Whether `.lock` still names the folder we hold (an open folder's inode is
    /// never reused, so a reclaimed and remade lock never matches).
    private static func isCurrent(_ held: Held, in folder: Int32) -> Bool {
        var info = stat()
        return fstatat(folder, AppConstants.Handoff.lockFolder, &info, AT_SYMLINK_NOFOLLOW) == 0
            && info.st_dev == held.device && info.st_ino == held.inode
    }

    /// Gives back only the folder we hold, without opening or reading anything again
    /// (so running out of descriptors or an unreadable pid cannot leave it behind).
    private static func unlock(_ held: Held, in folder: Int32) {
        defer { close(held.fd) }
        guard isCurrent(held, in: folder) else { return }
        unlinkat(held.fd, AppConstants.Handoff.lockPidFile, 0)
        unlinkat(folder, AppConstants.Handoff.lockFolder, AT_REMOVEDIR)
    }
}
