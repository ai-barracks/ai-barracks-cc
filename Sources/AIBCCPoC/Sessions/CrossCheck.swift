import Foundation

/// aib 1.12 `aib verify <id>`: the other client (Codex for a Claude session,
/// Claude for a Codex one) read the session's record — Task, Done, Check,
/// Log, Decisions, Retries — with no tools and said whether it backs the
/// session's own Done: met · not_met · unclear. aib keeps the answer in
/// `sessions/.checks/<id>.json`; the session file (RECORD) is never touched.
/// It judges the record, not the work: nothing is re-run.
struct CrossCheck: Decodable, Equatable, Sendable {
    enum Verdict: String, Decodable, Sendable { case met, notMet = "not_met", unclear }

    let schema: Int
    let sessionID: String
    let by: String
    let model: String
    let at: String
    let verdict: Verdict
    let summary: String
    let gaps: [String]
    /// What the record said when it was read (aib 1.12 writes all three).
    let done: String?
    let check: String?
    let status: String?
    /// aib 1.16.1: the check run the record included when it was read.
    /// `.some(nil)`: there was none; `nil`: an older aib, which did not say.
    let run: Run??

    struct Run: Decodable, Equatable, Sendable {
        let at: String?
        let command: String
        let result: CheckRun.Outcome
        let exit: Int?
        let seconds: Double
        func isSame(_ other: CheckRun) -> Bool {
            at == other.at && command == other.command && result == other.result && exit == other.exit && seconds == other.seconds
        }
    }

    enum CodingKeys: String, CodingKey { case schema, by, model, at, verdict, summary, gaps, done, check, status, run, sessionID = "session_id" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.decode(Int.self, forKey: .schema)
        sessionID = try c.decode(String.self, forKey: .sessionID)
        by = try c.decode(String.self, forKey: .by)
        model = try c.decode(String.self, forKey: .model)
        at = try c.decode(String.self, forKey: .at)
        verdict = try c.decode(Verdict.self, forKey: .verdict)
        summary = try c.decode(String.self, forKey: .summary)
        gaps = try c.decode([String].self, forKey: .gaps)
        done = try c.decodeIfPresent(String.self, forKey: .done)
        check = try c.decodeIfPresent(String.self, forKey: .check)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        run = c.contains(.run) ? .some(try c.decodeIfPresent(Run.self, forKey: .run)) : nil
    }

    static let directory = "sessions/.checks"
    static let maxBytes = 64 * 1024
    static let maxFiles = 2000

    var label: String {
        switch verdict {
        case .met: "교차 확인 충족"
        case .notMet: "교차 확인 미충족"
        case .unclear: "교차 확인 불분명"
        }
    }

    var help: String {
        let name = by == "claude" ? "Claude" : by == "codex" ? "Codex" : by
        let when = at.replacingOccurrences(of: "T", with: " ")
        return (["\(name) 판정 (\(when)): \(summary)"] + gaps.map { "빈 곳: \($0)" }
                + ["기록만 읽은 판정입니다 — 작업을 다시 실행하지 않았습니다."]).joined(separator: "\n")
    }

    /// The record moved on since it was read: Done or Check rewritten, a
    /// session read while active has ended since, or aib ran the check command
    /// again (`current`: its newest run). The verdict is then old news.
    func isStale(recordText: String, run current: CheckRun? = nil) -> Bool {
        if let current, ranSince(current) { return true }
        let header = DoneCheck.headerLines(recordText)
        func now(_ name: String) -> String {
            (DoneCheck.field(name, in: header) ?? "").trimmingCharacters(in: .whitespaces)
        }
        func moved(_ kept: String?, _ name: String) -> Bool {
            kept.map { $0.trimmingCharacters(in: .whitespaces) != now(name) } ?? false
        }
        let endedSince = status?.trimmingCharacters(in: .whitespaces) == "active" && now("Status") != "active"
        return moved(done, "Done") || moved(check, "Check") || endedSince
    }

    private func ranSince(_ current: CheckRun) -> Bool {
        switch run {
        case .some(.some(let read)): !read.isSame(current)
        case .some(.none): true
        // aib 1.12–1.16.0: both times are "yyyy-MM-ddTHH:mm" in local time.
        // In the same minute the order is unknown: ask again.
        case .none: (current.at ?? "") >= at
        }
    }

    /// The same session-ID shape aib accepts (no path parts).
    static func validID(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil
    }

    /// One answer, or nil: no file, a link, too big, another schema, or
    /// written for another session.
    static func read(barrackPath: String, sessionID: String) -> CrossCheck? {
        guard validID(sessionID) else { return nil }
        return decode(at: URL(fileURLWithPath: barrackPath).appendingPathComponent(directory)
            .appendingPathComponent(sessionID + ".json"), sessionID: sessionID)
    }

    /// Every answer in the barrack, by session ID (History reads them once per load).
    static func readAll(barrackPath: String) -> [String: CrossCheck] {
        let folder = URL(fileURLWithPath: barrackPath).appendingPathComponent(directory)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [:] }
        var out: [String: CrossCheck] = [:]
        for name in names.sorted().prefix(maxFiles) where name.hasSuffix(".json") && !name.hasPrefix(".") {
            let id = String(name.dropLast(5))
            if validID(id), let check = decode(at: folder.appendingPathComponent(name), sessionID: id) { out[id] = check }
        }
        return out
    }

    static func decode(at url: URL, sessionID: String) -> CrossCheck? {
        // attributesOfItem does not follow a final symlink (lstat).
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.size] as? Int ?? .max) <= maxBytes,
              let data = try? Data(contentsOf: url),
              let check = try? JSONDecoder().decode(CrossCheck.self, from: data),
              check.schema == 1, check.sessionID == sessionID
        else { return nil }
        return check
    }
}

enum CrossCheckClient {
    typealias Runner = HandoffClient.Runner

    static let minimumAib = "1.12.0"

    enum Failure: Error, Equatable, Sendable {
        /// The installed aib has no `verify` (before 1.12.0).
        case unsupported
        case failed(String)

        var message: String {
            switch self {
            case .unsupported: "이 aib에는 교차 확인이 없습니다 — aib \(minimumAib) 이상으로 올리세요(aib update)"
            case let .failed(reason): "교차 확인 실패: \(reason)"
            }
        }
    }

    static let liveRunner: Runner = { command, directory in
        await ProcessOutput.runWithStatus(URL(fileURLWithPath: "/bin/zsh"), UserShell.loginArguments(command), in: directory,
                                          timeout: AppConstants.CrossCheck.timeout)
    }

    static func command(sessionID: String) -> String { AibSetup.command(["verify", sessionID, "--json"]) }

    /// A good answer first, then "old aib", then failure (HandoffClient's order).
    static func classify(output: String, status: Int32) -> Result<CrossCheck, Failure> {
        if status == 0, let value = HandoffClient.parse(output, as: CrossCheck.self) { return .success(value) }
        if output.contains("Unknown command: verify") { return .failure(.unsupported) }
        if status == AppConstants.ChildProcess.unknownStatus { return .failure(.failed("시간 초과")) }
        let last = output.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty }
        return .failure(.failed(String((last ?? "종료 코드 \(status)").prefix(240))))
    }

    static func run(sessionID: String, in barrack: String, runner: Runner = liveRunner) async -> Result<CrossCheck, Failure> {
        guard CrossCheck.validID(sessionID) else { return .failure(.failed("세션 ID")) }
        let result = await runner(command(sessionID: sessionID), barrack)
        return classify(output: result.output, status: result.status)
    }

    /// Offered once a session wrote its Done; pressed for when the session
    /// ended with Check failed, not run, or missing.
    static func available(_ check: DoneCheck) -> Bool { check.done != nil }

    static func suggested(_ check: DoneCheck, ended: Bool) -> Bool {
        guard ended, check.done != nil else { return false }
        switch check.result {
        case .failed?, .notRun?, nil: return true
        default: return false
        }
    }
}
