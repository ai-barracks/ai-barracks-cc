import Darwin
import Foundation

/// The start of a file from a folder nobody has vouched for: never more than
/// `limit` bytes, and never waiting on a pipe or a device. Links are followed,
/// as the agent would follow them.
enum BoundedFile {
    enum Failure: Error, Equatable { case missing, tooLarge, unreadable }

    /// The whole file, if it fits.
    static func read(_ path: String, limit: Int) -> Result<Data, Failure> {
        head(path, limit: limit + 1).flatMap { $0.count > limit ? .failure(.tooLarge) : .success($0) }
    }

    /// Its first `limit` bytes.
    static func head(_ path: String, limit: Int) -> Result<Data, Failure> {
        let file = open(path, O_RDONLY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC)
        guard file >= 0 else { return .failure([ENOENT, ENOTDIR].contains(errno) ? .missing : .unreadable) }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return .failure(.unreadable) }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: false)
        guard let data = try? handle.read(upToCount: limit) else { return info.st_size == 0 ? .success(Data()) : .failure(.unreadable) }
        return .success(data)
    }
}
