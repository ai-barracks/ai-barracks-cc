import Foundation

/// aib 1.9.0's setup commands from the app: personal defaults, `doctor
/// --json`, `init`/`sync` previews (`--dry-run --json`), `barracks add`.
/// The app never assembles these files itself: aib runs the real steps
/// (a preview runs them on a scratch copy), so a barrack made here and one
/// made with the CLI are the same (RFC v1.9 §8.2).
///
/// Output is read from a login shell with stderr merged in, so the JSON is
/// the last `{"schema":1…` line (as `aib handoff`).
public enum AibJSON {
    public static let schema = 1

    public static func parse<T: Decodable>(_ output: String, as type: T.Type) -> T? {
        for line in output.components(separatedBy: .newlines).reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
                  let probe = try? JSONDecoder().decode(SchemaProbe.self, from: data), probe.schema == schema,
                  let value = try? JSONDecoder().decode(T.self, from: data)
            else { continue }
            return value
        }
        return nil
    }

    /// The last non-empty line without color codes: what to show on failure.
    public static func lastLine(_ output: String) -> String {
        let lines = output.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
            .components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return String((lines.last ?? "").prefix(240))
    }

    private struct SchemaProbe: Decodable { let schema: Int }
}

/// One word for a shell command line.
public enum ShellQuote {
    public static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
