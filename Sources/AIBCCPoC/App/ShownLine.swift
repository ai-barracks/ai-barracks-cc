import Foundation

/// Text that came from a folder (a setting's name, a session's task), as one
/// line of the app's own: no line breaks or control characters, nothing that
/// turns the reading order around, and cut at `limit` characters.
enum ShownLine {
    static let limit = 60

    static func of(_ text: String, limit: Int = limit) -> String {
        let plain = text.unicodeScalars.reduce(into: String.UnicodeScalarView()) { line, scalar in
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: line.append(" ")
            default: if !isDirectionMark(scalar) { line.append(scalar) }
            }
        }
        let line = String(plain).trimmingCharacters(in: .whitespaces)
        return line.count > limit ? line.prefix(limit).trimmingCharacters(in: .whitespaces) + "…" : line
    }

    private static func isDirectionMark(_ scalar: Unicode.Scalar) -> Bool {
        [0x061C, 0x200E, 0x200F].contains(scalar.value) || (0x202A ... 0x202E).contains(scalar.value) || (0x2066 ... 0x2069).contains(scalar.value)
    }
}
