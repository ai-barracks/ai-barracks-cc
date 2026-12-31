import Foundation

/// `aib handoff` (aib 1.7.0) from the app: aib picks the evidence, the app
/// only shows it and passes the user's picks back. Output is read from a
/// login shell with stderr merged in, so the JSON is the last `{"schema":1…`
/// line; anything else (update notices, warnings) is ignored.
struct HandoffPreview: Decodable, Equatable, Sendable {
    struct Source: Decodable, Equatable, Sendable { let id, path: String; let bytes: Int }
    struct Summary: Decodable, Equatable, Sendable {
        let task: String
        let log, decisions, blockers, retries: [String]
        /// aib 1.16.1: what the session was held to (empty when it was not written).
        let done, check: String?
        /// aib 1.10.
        let corrections: [String]?
        static let checkTitle = "Check"

        struct Row: Equatable, Identifiable, Sendable {
            let title: String
            let items: [String]
            var id: String { title }
            /// A Check ends with its result, and aib adds there that the code
            /// changed since: never cut.
            var lineLimit: Int? { title == Summary.checkTitle ? nil : AppConstants.Handoff.summaryLines }
        }
        /// What the sheet shows, in order: the limits of the work before what happened.
        var rows: [Row] {
            [("Done", [done ?? ""]), (Self.checkTitle, [check ?? ""]), ("최근 Log", log), ("Decisions", decisions),
             ("Blockers", blockers), ("Retries", retries), ("Corrections", corrections ?? [])]
                .map { Row(title: $0.0, items: $0.1.filter { !$0.isEmpty }) }.filter { !$0.items.isEmpty }
        }
    }
    struct Item: Decodable, Equatable, Sendable, Identifiable {
        let id, path: String
        let line: Int
        let date, kind, text: String
        let score: Double
        let matched: [String]
        let renderBytes: Int
        enum CodingKeys: String, CodingKey { case id, path, line, date, kind, text, score, matched, renderBytes = "render_bytes" }
    }
    struct Group: Decodable, Equatable, Sendable, Identifiable {
        let path, topic: String
        let score: Double
        let items: [Item]
        var id: String { path }
    }
    struct Estimate: Decodable, Equatable, Sendable {
        let currentBytes, handoffBytes: Int
        enum CodingKeys: String, CodingKey { case currentBytes = "current_bytes", handoffBytes = "handoff_bytes" }
    }
    let schema: Int
    let previewID: String
    let source: Source
    let query: String
    let summary: Summary
    let groups: [Group]
    let defaultPicks: [String]
    let summaryBytes: Int
    let estimate: Estimate
    enum CodingKeys: String, CodingKey {
        case schema, source, query, summary, groups, estimate
        case previewID = "preview_id", defaultPicks = "default_picks", summaryBytes = "summary_bytes"
    }
}

extension HandoffPreview {
    /// aib's picks for this preview with what the user changed in the last one:
    /// a search the user did not ask for must not hand over what they dropped.
    /// An item's id is its line, which moves when the file changes: the same
    /// item is the same text in the same file.
    func picks(keeping picked: Set<String>, of last: HandoffPreview) -> Set<String> {
        let changed = last.groups.flatMap(\.items).filter { picked.contains($0.id) != last.defaultPicks.contains($0.id) }
        let choice = Dictionary(changed.map { ([$0.path, $0.text], picked.contains($0.id)) }, uniquingKeysWith: { first, _ in first })
        return Set(groups.flatMap(\.items).filter { choice[[$0.path, $0.text]] ?? defaultPicks.contains($0.id) }.map(\.id))
    }
}

struct HandoffWritten: Decodable, Equatable, Sendable {
    let schema: Int
    let file, prompt: String
    let handoffBytes: Int
    enum CodingKeys: String, CodingKey { case schema, file, prompt, handoffBytes = "handoff_bytes" }
}

enum HandoffError: Error, Equatable, Sendable {
    /// The installed aib has no `handoff` (or a newer schema): use the old Continue.
    case unsupported
    /// The session or a picked item changed since the preview (aib exit 2).
    case stale
    case failed(String)
}

enum HandoffClient {
    typealias Runner = @Sendable (_ command: String, _ directory: String) async -> (output: String, status: Int32)

    static let minimumAib = "1.7.0"
    static let schema = 1

    static let liveRunner: Runner = { command, directory in
        await ProcessOutput.runWithStatus(URL(fileURLWithPath: "/bin/zsh"), UserShell.loginArguments(command), in: directory,
                                          timeout: AppConstants.Handoff.timeout)
    }

    /// The last line that starts with `{` and decodes with `schema == 1`.
    static func parse<T: Decodable>(_ output: String, as type: T.Type) -> T? {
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

    /// A newer schema the app cannot read counts as unsupported (fall back).
    static func hasNewerSchema(_ output: String) -> Bool {
        output.components(separatedBy: .newlines).contains { line in
            guard let data = line.trimmingCharacters(in: .whitespaces).data(using: .utf8),
                  let probe = try? JSONDecoder().decode(SchemaProbe.self, from: data) else { return false }
            return probe.schema > schema
        }
    }

    /// Order matters: a good result first, then "old aib", then failure.
    static func classify<T: Decodable>(output: String, status: Int32, as type: T.Type) -> Result<T, HandoffError> {
        if status == 0, let value = parse(output, as: type) { return .success(value) }
        if output.contains("Unknown command: handoff") || hasNewerSchema(output) { return .failure(.unsupported) }
        if status == 2 { return .failure(.stale) }  // the contract, never a word in a message (a path may contain it)
        let last = output.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty }
        if status == AppConstants.ChildProcess.unknownStatus { return .failure(.failed("시간 초과")) }
        return .failure(.failed(String((last ?? "종료 코드 \(status)").prefix(240))))
    }

    static func previewCommand(sessionID: String, query: String?) -> String {
        var parts = ["AIB_NO_UPDATE_CHECK=1", "aib", "handoff", AgentLauncher.shellQuote(sessionID), "--json"]
        if let query { parts += ["--query", AgentLauncher.shellQuote(query)] }
        return parts.joined(separator: " ")
    }

    /// Empty `picked` means "no evidence" (`--no-pick`), never aib's default.
    static func writeCommand(sessionID: String, previewID: String, picked: [String], added: [String]) -> String {
        var parts = ["AIB_NO_UPDATE_CHECK=1", "aib", "handoff", AgentLauncher.shellQuote(sessionID), "--write", "--json",
                     "--preview", AgentLauncher.shellQuote(previewID)]
        if picked.isEmpty { parts.append("--no-pick") }
        for id in picked { parts += ["--pick", AgentLauncher.shellQuote(id)] }
        for path in added { parts += ["--add", AgentLauncher.shellQuote(path)] }
        return parts.joined(separator: " ")
    }

    static func preview(sessionID: String, query: String?, in barrack: String, runner: Runner = liveRunner) async -> Result<HandoffPreview, HandoffError> {
        let result = await runner(previewCommand(sessionID: sessionID, query: query), barrack)
        return classify(output: result.output, status: result.status, as: HandoffPreview.self)
    }

    static func write(sessionID: String, previewID: String, picked: [String], added: [String], in barrack: String,
                      runner: Runner = liveRunner) async -> Result<HandoffWritten, HandoffError> {
        let result = await runner(writeCommand(sessionID: sessionID, previewID: previewID, picked: picked, added: added), barrack)
        return classify(output: result.output, status: result.status, as: HandoffWritten.self)
    }

    /// A path the user adds: relative, inside the barrack, an existing regular
    /// file (aib checks again). nil when fine, else the reason to show.
    static func addProblem(_ path: String, barrack: String) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return "경로를 입력하세요" }
        if trimmed.hasPrefix("/") || trimmed.split(separator: "/").contains("..") { return "배럭 안의 상대 경로만 넣을 수 있습니다" }
        let url = URL(fileURLWithPath: barrack).appendingPathComponent(trimmed)
        // attributesOfItem does not follow a final symlink (lstat).
        guard let type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType else { return "파일이 없습니다" }
        guard type == .typeRegular else { return "일반 파일만 넣을 수 있습니다(심볼릭 링크·폴더 제외)" }
        // A symlinked folder on the way must not lead outside the barrack.
        let root = URL(fileURLWithPath: barrack).resolvingSymlinksInPath().standardizedFileURL.path
        let real = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        return real == root || real.hasPrefix(root + "/") ? nil : "배럭 밖을 가리키는 경로입니다"
    }

    private struct SchemaProbe: Decodable { let schema: Int }
}
