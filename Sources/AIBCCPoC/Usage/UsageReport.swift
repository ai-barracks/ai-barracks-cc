import Foundation

/// Tokens of some requests. `write` is every cache write, whatever its lifetime.
struct UsageTotals: Equatable, Sendable {
    var requests = 0, input = 0, write = 0, read = 0, output = 0

    var tokens: Int { input + write + read + output }

    static func + (a: UsageTotals, b: UsageTotals) -> UsageTotals {
        UsageTotals(requests: a.requests + b.requests, input: a.input + b.input, write: a.write + b.write,
                    read: a.read + b.read, output: a.output + b.output)
    }
}

/// `aib usage --all --json` (aib 1.19.0, schema 1). Only what the page shows
/// is decoded; fields a later aib adds are left alone.
struct UsageReport: Decodable, Equatable, Sendable {
    static let outside = "배럭 밖 폴더"
    private static let callKinds: Set<String> = ["verify", "council"]

    struct Period: Decodable, Equatable, Sendable {
        let days: Int
        let since, until: String
    }

    /// One barrack × client × main or subagents.
    struct Row: Decodable, Equatable, Sendable {
        let name, path: String?
        let who: String
        let requests, input, write5m, write1h, writeUnknown, read, output: Int
        enum CodingKeys: String, CodingKey {
            case name, path, who, requests, input, read, output
            case write5m = "write_5m", write1h = "write_1h", writeUnknown = "write_unknown"
        }

        var totals: UsageTotals {
            // Never so large that adding up many overflows.
            let n = { (value: Int) in min(max(value, 0), 1 << 50) }
            return UsageTotals(requests: n(requests), input: n(input), write: n(write5m) + n(write1h) + n(writeUnknown), read: n(read), output: n(output))
        }
    }

    struct Cache: Decodable, Equatable, Sendable {
        let client, model, state: String
        let samples: Int
        let reread: Double?
        let ttl: String?
    }

    struct Notice: Decodable, Equatable, Sendable {
        let id: String
        let model: String?
        let samples, requests, unrecorded, claude, codex: Int?
        let reread: Double?
        enum CodingKeys: String, CodingKey { case id, model, samples, requests, claude, codex, reread, unrecorded = "no_usage" }
    }

    /// One line of the page: a barrack, or everything outside one.
    struct Group: Equatable, Sendable, Identifiable {
        let id: String
        let name: String
        let main: UsageTotals
        /// nil: no subagent ran.
        let sub: UsageTotals?
        /// `aib verify` and `aib council` (aib 1.21), which are no conversation. nil: none ran.
        var calls: UsageTotals?
        var total: UsageTotals { [sub, calls].compactMap { $0 }.reduce(main, +) }
    }

    let asOf: String
    let period: Period
    let barracks: [Row]
    let cache: [Cache]
    let notices: [Notice]
    enum CodingKeys: String, CodingKey { case period, barracks, cache, notices, asOf = "as_of" }

    /// The most tokens first; outside a barrack last, as it is no barrack.
    var groups: [Group] {
        let sum = { (rows: [Row]) in rows.map(\.totals).reduce(UsageTotals(), +) }
        return Dictionary(grouping: barracks) { $0.path ?? "" }.map { path, rows in
            let sub = rows.filter { $0.who == "sub" }, calls = rows.filter { Self.callKinds.contains($0.who) }
            return Group(id: path, name: path.isEmpty ? Self.outside : rows.first?.name ?? (path as NSString).lastPathComponent,
                         main: sum(rows.filter { $0.who != "sub" && !Self.callKinds.contains($0.who) }),
                         sub: sub.isEmpty ? nil : sum(sub), calls: calls.isEmpty ? nil : sum(calls))
        }
        .sorted { a, b in a.id.isEmpty != b.id.isEmpty ? b.id.isEmpty : (b.total.tokens, a.id) < (a.total.tokens, b.id) }
    }
}

extension UsageReport.Cache {
    var text: String {
        let states = ["ok": "정상", "partial": "일부만 작동", "off": "작동하지 않음", "unknown": "판단하기에 기록이 적음"]
        let lifetimes = ["1h": "캐시 수명 1시간", "5m": "캐시 수명 5분", "mixed": "캐시 수명 5분과 1시간 섞임"]
        let read = reread.map { "5분 안에 이어진 요청 \(samples)회에서 앞 대화의 \(UsageReport.percent($0))를 캐시로 읽음" }
        return [states[state] ?? state, read, ttl.flatMap { lifetimes[$0] }].compactMap { $0 }.joined(separator: " · ")
    }
}

extension UsageReport.Notice {
    /// What aib found, as a fact. What to do about it is `aib usage`'s to say.
    var text: String {
        let model = model ?? "모델 이름 없음", share = reread.map(UsageReport.percent) ?? "일부"
        switch id {
        case "cache_off": return "\(model): 5분 안에 이어진 요청에서 앞 대화의 \(share)만 캐시로 읽었습니다. 대화 대부분이 요청마다 새로 들어갔습니다."
        case "cache_partial": return "\(model): 5분 안에 이어진 요청에서 앞 대화의 \(share)만 캐시로 읽었습니다."
        case "usage_missing": return "\(model): 요청 \(requests ?? 0)회 중 \(unrecorded ?? 0)회는 사용량이 기록되지 않아 합계에 없습니다."
        case "ttl_unknown": return "\(model): 캐시 수명(5분·1시간)이 기록에 없습니다."
        case "unread": return "읽지 못한 기록: Claude \(claude ?? 0)개, Codex \(codex ?? 0)개. 합계에 없거나 예전 값입니다."
        case "undated": return "요청 \(requests ?? 0)회는 날짜가 없거나 오늘보다 뒤라서 합계에 없습니다."
        default: return "이 앱이 모르는 aib 알림: \(id)"
        }
    }
}

extension UsageReport {
    static func percent(_ share: Double) -> String {
        let value = (min(max(share, 0), 1) * 1000).rounded() / 10
        return (value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)) + "%"
    }
}

enum UsageClient {
    static let minimumAib = "1.19.0"

    enum Failure: Error, Equatable, Sendable {
        /// The installed aib has no `usage` (before 1.19.0).
        case unsupported
        case timedOut
        /// Another schema, or an answer cut short.
        case unreadable
        case failed(String)

        func message(installed: ReleaseVersion?) -> String {
            switch self {
            case .unsupported: "토큰 사용량은 aib \(UsageClient.minimumAib) 이상에서 볼 수 있습니다" + (installed.map { " (지금 \($0))" } ?? "") + ". aib update로 올릴 수 있습니다."
            case .timedOut: "시간 초과: aib가 \(Int(AppConstants.Usage.timeout))초 안에 끝나지 않았습니다. 그때까지 읽은 기록은 남아 있어 다음에는 더 빨리 끝납니다."
            case .unreadable: "aib의 답을 읽지 못했습니다. 이 앱이 모르는 형식일 수 있습니다."
            case let .failed(reason): "토큰 사용량을 읽지 못했습니다: \(reason)"
            }
        }
    }

    static func command(days: Int) -> String {
        AibSetup.command(["usage", "--all", "--json", "--days", String(days)])
    }

    static func run(days: Int, command: String? = nil, timeout: TimeInterval = AppConstants.Usage.timeout) async -> Result<UsageReport, Failure> {
        let result = await ProcessOutput.runWithStatus(URL(fileURLWithPath: "/bin/zsh"), UserShell.loginArguments(command ?? self.command(days: days)),
                                                       in: NSHomeDirectory(), timeout: timeout)
        return classify(output: result.output, status: result.status)
    }

    static func classify(output: String, status: Int32) -> Result<UsageReport, Failure> {
        if status == 0 { return AibJSON.parse(output, as: UsageReport.self).map { .success($0) } ?? .failure(.unreadable) }
        if output.contains("Unknown command: usage") { return .failure(.unsupported) }
        if status == AppConstants.ChildProcess.unknownStatus { return .failure(.timedOut) }
        if status == -1 { return .failure(.failed("aib를 실행하지 못했습니다")) }
        let last = AibJSON.lastLine(output)
        return .failure(.failed(last.isEmpty ? "종료 코드 \(status)" : last))
    }
}
