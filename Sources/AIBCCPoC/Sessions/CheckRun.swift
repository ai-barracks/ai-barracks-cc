import Foundation

/// aib 1.14 `aib check run`: aib ran the barrack's check command for a
/// session and the exit code judged it. The run is kept in
/// `sessions/.checks/runs/<id>.json`; for an active session aib also wrote
/// the header's Check line, and `checkLine` is that value. When the header's
/// Check still equals it, the Check result is aib's, not the agent's own
/// report (RFC v1.14 in ai-barracks).
struct CheckRun: Decodable, Equatable, Sendable {
    enum Outcome: String, Decodable, Sendable { case pass, fail, timeout }

    let schema: Int
    let sessionID: String
    let command: String
    /// agent.yaml · argument
    let source: String
    let result: Outcome
    /// nil after a timeout.
    let exit: Int?
    let seconds: Double
    let timeout: Int
    let at: String?
    let tail: String
    /// What aib wrote to the session's Check (nil: an ended session, or a
    /// header without one Check line).
    let checkLine: String?

    enum CodingKeys: String, CodingKey {
        case schema, command, source, result, exit, seconds, timeout, at, tail
        case sessionID = "session_id", checkLine = "check_line"
    }

    static let directory = "sessions/.checks/runs"
    static let maxBytes = 64 * 1024
    static let maxFiles = 2000

    /// The session's Check is this run's line, word for word.
    func wrote(_ check: DoneCheck) -> Bool {
        guard let checkLine, let raw = check.raw else { return false }
        return checkLine == raw
    }

    /// "exit 0 · 12.4초 · 2026-12-20T14:31"
    var summary: String {
        let outcome = result == .timeout ? "\(timeout)초 시간 초과" : "exit \(exit.map(String.init) ?? "?")"
        let time = String(format: "%.1f초", seconds)
        return ([outcome, time] + (at.map { [$0] } ?? [])).joined(separator: " · ")
    }

    var word: String {
        switch result {
        case .pass: "통과"
        case .fail: "실패"
        case .timeout: "실패(시간 초과)"
        }
    }

    var help: String {
        var lines = ["aib가 `\(command)`을 돌렸습니다: \(summary)."]
        if !tail.isEmpty {
            let lastLines = tail.split(separator: "\n", omittingEmptySubsequences: false).suffix(5).joined(separator: "\n")
            lines.append("출력 끝:\n\(lastLines)")
        }
        return lines.joined(separator: "\n")
    }

    static func read(barrackPath: String, sessionID: String) -> CheckRun? {
        guard CrossCheck.validID(sessionID) else { return nil }
        let folder = URL(fileURLWithPath: barrackPath).appendingPathComponent(directory)
        guard safeFolder(folder) else { return nil }
        return decode(at: folder.appendingPathComponent(sessionID + ".json"), sessionID: sessionID)
    }

    /// Every run in the barrack, by session ID (History reads them once per load).
    static func readAll(barrackPath: String) -> [String: CheckRun] {
        let folder = URL(fileURLWithPath: barrackPath).appendingPathComponent(directory)
        guard safeFolder(folder), let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [:] }
        var out: [String: CheckRun] = [:]
        for name in names.sorted().prefix(maxFiles) where name.hasSuffix(".json") && !name.hasPrefix(".") {
            let id = String(name.dropLast(5))
            if CrossCheck.validID(id), let run = decode(at: folder.appendingPathComponent(name), sessionID: id) { out[id] = run }
        }
        return out
    }

    /// aib writes no record through a link; the app reads none through one.
    static func safeFolder(_ folder: URL) -> Bool {
        var path = folder
        for _ in 0..<3 {
            if let type = (try? FileManager.default.attributesOfItem(atPath: path.path))?[.type] as? FileAttributeType,
               type == .typeSymbolicLink { return false }
            path.deleteLastPathComponent()
        }
        return true
    }

    static func decode(at url: URL, sessionID: String) -> CheckRun? {
        // attributesOfItem does not follow a final symlink (lstat).
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.size] as? Int ?? .max) <= maxBytes,
              let data = try? Data(contentsOf: url),
              let run = try? JSONDecoder().decode(CheckRun.self, from: data),
              run.schema == 1, run.sessionID == sessionID
        else { return nil }
        return run
    }
}

enum CheckRunClient {
    typealias Runner = HandoffClient.Runner

    static let minimumAib = "1.14.0"

    enum Failure: Error, Equatable, Sendable {
        /// The installed aib has no `check run` (before 1.14.0).
        case unsupported
        case failed(String)

        var message: String {
            switch self {
            case .unsupported: "이 aib에는 확인 명령 실행이 없습니다 — aib \(minimumAib) 이상으로 올리세요(aib update)"
            case let .failed(reason): "확인 명령 실행 실패: \(reason)"
            }
        }
    }

    static let liveRunner: Runner = { command, directory in
        await ProcessOutput.runWithStatus(URL(fileURLWithPath: "/bin/zsh"), UserShell.loginArguments(command), in: directory,
                                          timeout: AppConstants.CheckRun.timeout)
    }

    /// aib's own limit stays under the app's, so aib ends the command (and its
    /// children) and keeps the record before the app gives up on aib.
    static func command(sessionID: String) -> String {
        AibSetup.command(["check", "run", "--session", sessionID, "--timeout", String(AppConstants.CheckRun.aibTimeout), "--json"])
    }

    /// aib answers JSON for a pass (0) and for a fail or timeout (1); 2 is
    /// "could not run" (no command, no session file) with the reason last.
    static func classify(output: String, status: Int32) -> Result<CheckRun, Failure> {
        if status == 0 || status == 1, let value = HandoffClient.parse(output, as: CheckRun.self) { return .success(value) }
        if output.contains("Unknown command: check") { return .failure(.unsupported) }
        if status == AppConstants.ChildProcess.unknownStatus { return .failure(.failed("시간 초과")) }
        let last = output.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty }
        return .failure(.failed(String((last ?? "종료 코드 \(status)").prefix(240))))
    }

    /// agent.yaml `check`, as the form reads it; empty when unset.
    static func configuredCommand(_ barrack: String) -> String {
        guard let yaml = try? String(contentsOfFile: barrack + "/agent.yaml", encoding: .utf8) else { return "" }
        return AgentYamlDocument.parse(yaml).check.trimmingCharacters(in: .whitespaces)
    }

    static func run(sessionID: String, in barrack: String, runner: Runner = liveRunner) async -> Result<CheckRun, Failure> {
        guard CrossCheck.validID(sessionID) else { return .failure(.failed("세션 ID")) }
        let result = await runner(command(sessionID: sessionID), barrack)
        return classify(output: result.output, status: result.status)
    }
}
