import Foundation

/// TU-01: `aib usage --all --json` (aib 1.19.0) as the "토큰 사용량" page
/// shows it. The JSON has the real shape, with made-up names and numbers.
@MainActor
enum UsageReportTests {
    static func run() async -> [TestResult] { [decoding(), answers(), await loading()] }

    nonisolated static func row(_ name: String?, _ client: String, _ who: String, _ n: Int, read: Int) -> String {
        let quoted = name.map { #""\#($0)""# } ?? "null", path = name.map { #""/b/\#($0)""# } ?? "null"
        return #"{"name":\#(quoted),"path":\#(path),"client":"\#(client)","who":"\#(who)","requests":\#(n),"input":10,"write_5m":1,"write_1h":2,"write_unknown":3,"read":\#(read),"output":7,"no_usage":0,"over_200k":0,"start_n":1,"warm_n":2,"new_in_1_20":{"a":[1]}}"#
    }

    nonisolated static let json = #"{"schema":1,"as_of":"2026-12-30T17:08","period":{"days":14,"since":"2026-12-17","until":"2026-12-30","tz":"x"},"barrack":null,"rows":[],"by_day":[],"later":true,"barracks":["#
        + [row(nil, "claude", "main", 5, read: 9_000_000), row("alpha", "claude", "main", 20, read: 1_000), row("alpha", "claude", "sub", 4, read: 500),
           row("alpha", "codex", "main", 6, read: 100), row("beta", "claude", "verify", 1, read: 30), row("beta", "codex", "council", 2, read: 40), row("beta", "codex", "main", 2, read: 5_000)].joined(separator: ",")
        + #"],"cache":[{"client":"claude","model":"claude-opus-5-6","samples":4303,"reread":0.998,"ttl":"1h","state":"ok"},{"client":"codex","model":"gpt-x","samples":3,"reread":null,"ttl":null,"state":"unknown"},{"client":"claude","model":"m","samples":20,"reread":0.02,"ttl":"5m","state":"off","x":1}],"unread":{"claude":0,"codex":2},"undated":0,"#
        + #""notices":[{"id":"cache_off","level":"problem","client":"claude","model":"m","samples":20,"reread":0.02},{"id":"usage_missing","level":"problem","client":"claude","model":"m","requests":40,"no_usage":4},{"id":"unread","level":"info","claude":0,"codex":2},{"id":"from_1_20","level":"info","what":[1]}]}"#

    /// TU-01a: rows by barrack, main and subagents apart, folders outside a
    /// barrack last; fields and notices this app does not know do no harm.
    static func decoding() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        guard let report = AibJSON.parse("대화 기록 542개를 읽는 중입니다.\n" + json + "\n", as: UsageReport.self) else {
            return ContextUsageTests.result("TU-01a", "aib usage JSON 해석", ["decode"], start)
        }
        let groups = report.groups
        if groups.map(\.name) != ["beta", "alpha", UsageReport.outside] { failures.append("order \(groups.map(\.name))") }
        if let alpha = groups.first(where: { $0.name == "alpha" }) {
            if alpha.main != UsageTotals(requests: 26, input: 20, write: 12, read: 1_100, output: 14) { failures.append("main \(alpha.main)") }
            if alpha.sub != UsageTotals(requests: 4, input: 10, write: 6, read: 500, output: 7) { failures.append("sub \(String(describing: alpha.sub))") }
            if alpha.total.requests != 30 || alpha.total.tokens != 1_669 { failures.append("total \(alpha.total)") }
        }
        if groups.first?.main.requests != 2 || groups.first?.calls != UsageTotals(requests: 3, input: 20, write: 12, read: 70, output: 14)
            || groups.first?.total.requests != 5 { failures.append("verify and council: \(String(describing: groups.first))") }
        if groups.first(where: { $0.name == "alpha" })?.calls != nil { failures.append("no verify or council: not absent") }
        if groups.first?.sub != nil { failures.append("no subagents: not absent") }
        if report.period.days != 14 || report.asOf != "2026-12-30T17:08" { failures.append("period") }
        let cache = report.cache.map(\.text)
        if cache != ["정상 · 5분 안에 이어진 요청 4303회에서 앞 대화의 99.8%를 캐시로 읽음 · 캐시 수명 1시간", "판단하기에 기록이 적음",
                     "작동하지 않음 · 5분 안에 이어진 요청 20회에서 앞 대화의 2%를 캐시로 읽음 · 캐시 수명 5분"] { failures.append("cache \(cache)") }
        // Numbers no real aib writes must not end the app.
        let odd = json.replacingOccurrences(of: #""read":5000"#, with: #""read":9000000000000000000"#).replacingOccurrences(of: #""reread":0.02"#, with: #""reread":1e17"#)
        if let report = AibJSON.parse(odd, as: UsageReport.self) {
            _ = (report.groups.map(\.total.tokens), report.cache.map(\.text), report.notices.map(\.text))
        }
        let notices = report.notices.map(\.text)
        if notices.count != 4 || !notices[0].contains("m") || !notices[0].contains("2%") || !notices[1].contains("40회 중 4회") || !notices[2].contains("Codex 2개")
            || !notices[3].contains("from_1_20") { failures.append("notices \(notices)") }
        // Facts only: no money, no advice.
        for text in cache + notices where ["$", "₩", "비용", "하세요", "주의", "새 세션"].contains(where: text.contains) { failures.append("not neutral: \(text)") }
        return ContextUsageTests.result("TU-01a", "aib usage JSON(1.19): 배럭별 본 대화·서브에이전트, 배럭 밖 폴더, 캐시 상태·알림, 모르는 필드는 무시", failures, start)
    }

    /// TU-01b: a report, an older aib, a failure and a timeout told apart.
    static func answers() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        if UsageClient.command(days: 30) != "AIB_NO_UPDATE_CHECK=1 AIB_NO_PROMPT=1 aib 'usage' '--all' '--json' '--days' '30'" { failures.append(UsageClient.command(days: 30)) }
        let cases: [(String, Int32, UsageClient.Failure?)] = [
            (json, 0, nil),
            ("\u{1B}[0;31m[ERR]\u{1B}[0m  Unknown command: usage\nRun 'aib --help' for usage", 1, .unsupported),
            ("", AppConstants.ChildProcess.unknownStatus, .timedOut),
            ("", -1, .failed("aib를 실행하지 못했습니다")),
            ("zsh:1: command not found: aib", 127, .failed("zsh:1: command not found: aib")),
            ("[ERR] jq is required", 1, .failed("[ERR] jq is required")),
            ("", 3, .failed("종료 코드 3")),
            (json.replacingOccurrences(of: #"{"schema":1"#, with: #"{"schema":2"#), 0, .unreadable),
            ("{\"schema\":1,\"half\":", 0, .unreadable),
        ]
        for (output, status, want) in cases {
            let got: UsageClient.Failure? = switch UsageClient.classify(output: output, status: status) {
            case .success: nil
            case let .failure(failure): failure
            }
            if got != want { failures.append("\(status) \(output.prefix(30)): \(String(describing: got))") }
        }
        let old = UsageClient.Failure.unsupported.message(installed: ReleaseVersion("1.18.1"))
        if !old.contains("1.19.0") || !old.contains("1.18.1") { failures.append(old) }
        if !UsageClient.Failure.unsupported.message(installed: nil).contains("1.19.0") { failures.append("unknown version") }
        return ContextUsageTests.result("TU-01b", "aib usage의 답: 옛 aib(1.19.0 필요), 실패, 시간 초과, 읽지 못한 답을 구분", failures, start)
    }

    /// TU-01c: one aib at a time; the period picked last wins; a failure keeps
    /// the numbers of the same period and can be tried again.
    static func loading() async -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let asked = Asked()
        let model = UsageModel { days in
            await asked.enter(days)
            try? await Task.sleep(for: .milliseconds(30))
            await asked.leave()
            if await asked.fails { return .failure(.timedOut) }
            return UsageClient.classify(output: json.replacingOccurrences(of: #""days":14"#, with: #""days":\#(days)"#), status: 0)
        }
        let first = Task { await model.load(days: 14) }
        while await asked.days.isEmpty { await Task.yield() }
        if !model.isLoading || model.report != nil { failures.append("no progress shown") }
        await model.load(days: 7)     // while the first runs
        await model.load(days: 30)
        await first.value
        let days = await asked.days, most = await asked.most
        if days != [14, 30] || most != 1 || model.report?.period.days != 30 || model.days != 30 || model.isLoading { failures.append("asked \(days), at once \(most)") }
        await asked.fail(true)
        await model.reload()
        if model.failure != .timedOut || model.report?.period.days != 30 { failures.append("a failure drops the numbers") }
        await model.load(days: 7)
        if model.failure != .timedOut || model.report != nil { failures.append("another period's numbers stay") }
        await asked.fail(false)
        await model.reload()
        if model.failure != nil || model.report?.period.days != 7 { failures.append("retry") }
        // The real runner's limit ends a child that hangs.
        let hung = await UsageClient.run(days: 7, command: "sleep 30", timeout: 1)
        if hung != .failure(.timedOut) { failures.append("hung child: \(hung)") }
        return ContextUsageTests.result("TU-01c", "토큰 사용량 읽기: 한 번에 하나, 마지막에 고른 기간, 실패·시간 초과 뒤 다시 시도", failures, start)
    }

    private actor Asked {
        var days: [Int] = [], now = 0, most = 0, fails = false
        func enter(_ value: Int) { days.append(value); now += 1; most = max(most, now) }
        func leave() { now -= 1 }
        func fail(_ value: Bool) { fails = value }
    }
}
