import Darwin
import Foundation

/// The lines of a transcript from its end, newest first. A conversation's
/// file grows to hundreds of MB while its last request is in the last few
/// KB: only pieces from the end are read, never more than `limit` bytes.
enum TranscriptTail {
    /// Calls `visit` with each whole line until it answers false. The last
    /// line may be one the client is still writing: `visit` sees it as it is.
    /// Returns how many bytes were read.
    @discardableResult
    static func visit(_ path: String, chunk: Int, limit: Int, _ visit: (Data) -> Bool) -> Int {
        guard chunk > 0, let size = regularFileSize(path), let handle = FileHandle(forReadingAtPath: path) else { return 0 }
        defer { try? handle.close() }
        var end = size, bytesRead = 0
        /// The line whose start is not reached yet, last piece first.
        var pieces: [Data] = []
        while end > 0 {
            let length = min(chunk, end)
            guard bytesRead + length <= limit,
                  (try? handle.seek(toOffset: UInt64(end - length))) != nil,
                  let data = try? handle.read(upToCount: length), data.count == length else { return bytesRead }
            bytesRead += length
            end -= length
            var rest = data[...]
            while let cut = lastLineBreak(rest) {
                let line = joined(rest[(cut + 1)...], pieces)
                pieces = []
                rest = rest[..<cut]
                if !line.isEmpty, !visit(line) { return bytesRead }
            }
            if !rest.isEmpty { pieces.append(rest) }
        }
        let first = joined(Data(), pieces)
        if !first.isEmpty { _ = visit(first) }
        return bytesRead
    }

    private static func joined(_ head: Data, _ pieces: [Data]) -> Data {
        pieces.isEmpty ? head : pieces.reversed().reduce(into: Data(head)) { $0.append($1) }
    }

    private static func lastLineBreak(_ data: Data) -> Data.Index? {
        data.withUnsafeBytes { $0.lastIndex(of: 0x0A) }.map { data.startIndex + $0 }
    }

    /// nil for a folder, a pipe or a missing file: none is waited on.
    private static func regularFileSize(_ path: String) -> Int? {
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return Int(info.st_size)
    }
}
