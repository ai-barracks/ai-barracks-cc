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
    typealias Truncator = (Int32, off_t) -> Int32

    /// Self-test seams: points between the lock steps (to play aib holding or
    /// reclaiming the lock) and the calls that write and cut back the log line.
    struct Hooks {
        var afterMkdir: (() -> Void)?
        var beforeRename: (() -> Void)?
        var afterRename: (() -> Void)?
        var beforeUnlock: (() -> Void)?
        var write: Writer
        var truncate: Truncator
        static var standard: Hooks {
            Hooks(afterMkdir: nil, beforeRename: nil, afterRename: nil, beforeUnlock: nil,
                  write: { Darwin.write($0, $1, $2) }, truncate: { ftruncate($0, $1) })
        }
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
        /// Left out for History › Continue, which experiment E1 judges.
        let from: String?
    }

    static func line(_ choice: Choice, phase: String, target: HandoffTarget, app: String, aib: String?,
                     now: Date = Date()) -> String {
        let entry = Entry(ts: ISO8601DateFormatter().string(from: now), choice: choice.rawValue, phase: phase,
                          src: target.sessionID, client: target.client, app: app, aib: aib, from: target.isRunning ? "running" : nil)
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
        return appendLog(line + "\n", in: folder, hooks: hooks)
    }

    private static func openDirectory(_ name: String, in parent: Int32) -> Int32? {
        let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        return fd >= 0 ? fd : nil
    }

    /// The whole text to a regular log file (created if missing). A short or failed
    /// write is cut back to the old size, so aib's next line never lands on half of ours.
    private static func appendLog(_ text: String, in folder: Int32, hooks: Hooks) -> Bool {
        let fd = openat(folder, AppConstants.Handoff.logFile, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC,
                        AppConstants.Handoff.logMode)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return false }
        if writeAll(fd, Array(text.utf8), write: hooks.write) { return true }
        while hooks.truncate(fd, info.st_size) != 0 && errno == EINTR {}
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

    /// aib's lock (`scripts/handoff.sh`) is a `.lock` folder holding the owner's
    /// pid; aib reclaims it when that pid is dead, or when it has none and is over
    /// a minute old. Ours is made complete under a name of our own (pid already in
    /// it) and renamed to `.lock` only if none exists, so it never looks abandoned
    /// and aib's own lock — even empty, between its mkdir and pid — is never
    /// touched. A held lock is waited on briefly, then the line is dropped.
    private static func lock(in folder: Int32, hooks: Hooks) -> Held? {
        let staging = AppConstants.Handoff.lockStagingPrefix + "\(getpid()).\(UInt32.random(in: 0...UInt32.max))"
        guard let held = stage(staging, in: folder, hooks: hooks) else { return nil }
        for _ in 0..<AppConstants.Handoff.lockAttempts {
            hooks.beforeRename?()
            if renameatx_np(folder, staging, folder, AppConstants.Handoff.lockFolder, UInt32(RENAME_EXCL)) == 0 {
                hooks.afterRename?()
                if isCurrent(held, in: folder) { return held }
                release(held)
                return nil
            }
            guard errno == EEXIST else { break }
            usleep(AppConstants.Handoff.lockWaitMicroseconds)
        }
        release(held)
        unlinkat(folder, staging, AT_REMOVEDIR)
        return nil
    }

    /// The staging folder with our pid in it, held open; on any failure it is removed
    /// (by its own name, which nobody else uses).
    private static func stage(_ name: String, in folder: Int32, hooks: Hooks) -> Held? {
        guard mkdirat(folder, name, AppConstants.Handoff.lockMode) == 0 else { return nil }
        hooks.afterMkdir?()
        guard let fd = openDirectory(name, in: folder) else {
            unlinkat(folder, name, AT_REMOVEDIR)
            return nil
        }
        let pid = openat(fd, AppConstants.Handoff.lockPidFile, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, AppConstants.Handoff.logMode)
        let wrote = pid >= 0 && writeAll(pid, Array("\(getpid())\n".utf8), write: { Darwin.write($0, $1, $2) })
        if pid >= 0 { close(pid) }
        var info = stat()
        if wrote && fstat(fd, &info) == 0 { return Held(fd: fd, device: info.st_dev, inode: info.st_ino) }
        if pid >= 0 { unlinkat(fd, AppConstants.Handoff.lockPidFile, 0) }
        close(fd)
        unlinkat(folder, name, AT_REMOVEDIR)
        return nil
    }

    /// Whether `.lock` still names the folder we hold (an open folder's inode is
    /// never reused, so a moved or remade lock never matches).
    private static func isCurrent(_ held: Held, in folder: Int32) -> Bool {
        var info = stat()
        return fstatat(folder, AppConstants.Handoff.lockFolder, &info, AT_SYMLINK_NOFOLLOW) == 0
            && info.st_dev == held.device && info.st_ino == held.inode
    }

    /// Our pid out of the folder we hold, wherever it is now (aib's reclaim may have
    /// moved it and may put it back): an empty lock is one aib reclaims.
    private static func release(_ held: Held) {
        unlinkat(held.fd, AppConstants.Handoff.lockPidFile, 0)
        close(held.fd)
    }

    /// Gives back the lock without opening or reading anything (so running out of
    /// descriptors or an unreadable pid cannot leave it behind); the folder is
    /// removed only while `.lock` is still ours.
    private static func unlock(_ held: Held, in folder: Int32) {
        let current = isCurrent(held, in: folder)
        release(held)
        if current { unlinkat(folder, AppConstants.Handoff.lockFolder, AT_REMOVEDIR) }
    }
}
