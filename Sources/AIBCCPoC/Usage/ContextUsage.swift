import Foundation

/// Which client wrote a transcript.
enum ContextClient: Sendable { case claude, codex }

/// How large a conversation was at its last request, and when that was: a
/// long one is sent again with every request, and written to the cache again
/// after a pause longer than the cache lives. Facts for the user; nothing
/// here goes to an agent.
struct ContextUsage: Equatable, Sendable {
    /// Input, cache write and cache read of the main conversation's last request.
    let tokens: Int
    let at: Date?

    struct Look: Sendable {
        /// nil: not known (no request yet, compacted since, or not found near the end).
        let usage: ContextUsage?
        let bytesRead: Int
    }

    static func look(at path: String, client: ContextClient, chunk: Int = AppConstants.Context.chunkBytes,
                     limit: Int = AppConstants.Context.limitBytes) -> Look {
        var newest: ContextEvent.Request?
        var isCompacted = false
        let bytesRead = TranscriptTail.visit(path, chunk: chunk, limit: limit) { line in
            switch ContextEvent.read(line, client: client) {
            case nil: return true
            case .compacted:
                // What is before it is no longer the conversation. But Codex
                // may repeat the last count from before it on a resume.
                isCompacted = true
                return newest?.runningTotal != nil
            case let .request(request):
                guard let found = newest else {
                    newest = request
                    return request.tokens > 0 && request.runningTotal != nil
                }
                // Codex writes the last count again when a conversation is
                // resumed, days later: the first of them is the request.
                guard request.runningTotal == found.runningTotal, request.tokens == found.tokens else { return false }
                newest = isCompacted ? nil : request
                return !isCompacted
            }
        }
        let usage = newest.flatMap { $0.tokens > 0 ? ContextUsage(tokens: $0.tokens, at: $0.at) : nil }
        return Look(usage: usage, bytesRead: bytesRead)
    }

    /// "문맥 182K · 12분 쉼"; while the agent works only the size.
    func text(isWorking: Bool, now: Date = Date()) -> String {
        let rest = isWorking ? nil : at.flatMap { Self.rest(now.timeIntervalSince($0)) }
        return (["문맥 \(TokenCount.short(tokens))"] + [rest].compactMap { $0 }).joined(separator: " · ")
    }

    private static func rest(_ seconds: TimeInterval) -> String? {
        switch Int(seconds) {
        case ..<60: nil
        case ..<3600: "\(Int(seconds) / 60)분 쉼"
        case ..<86_400: "\(Int(seconds) / 3600)시간 쉼"
        default: "\(Int(seconds) / 86_400)일 쉼"
        }
    }

    static let help = "문맥: 이 대화의 마지막 요청에 실린 토큰(새 입력 + 캐시 쓰기 + 캐시 읽기, 서브에이전트 제외) · 쉼: 그 요청 뒤로 지난 시간. 압축한 뒤에는 다음 요청까지 비워 둡니다."
}

/// The lines of a transcript that say something about its size.
enum ContextEvent: Equatable {
    struct Request: Equatable {
        /// 0: the client wrote no usage for it.
        let tokens: Int
        let at: Date?
        /// Codex: all tokens of the session so far. The same number twice is the same request.
        var runningTotal: Int?
    }

    case request(Request)
    case compacted

    static func read(_ line: Data, client: ContextClient) -> ContextEvent? {
        // Most lines are something else, and some are megabytes long.
        let words = client == .claude ? claudeWords : codexWords
        guard words.contains(where: { line.range(of: $0) != nil }),
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        return client == .claude ? claude(object) : codex(object)
    }

    private static let claudeWords = [#""assistant""#, #""compact_boundary""#].map { Data($0.utf8) }
    private static let codexWords = [#""token_count""#, #""compacted""#, #""context_compacted""#].map { Data($0.utf8) }

    private static func claude(_ object: [String: Any]) -> ContextEvent? {
        guard object["isSidechain"] as? Bool != true else { return nil }
        if object["type"] as? String == "system" { return object["subtype"] as? String == "compact_boundary" ? .compacted : nil }
        guard object["type"] as? String == "assistant", let message = object["message"] as? [String: Any],
              message["model"] as? String != "<synthetic>" else { return nil }
        let usage = message["usage"] as? [String: Any] ?? [:]
        let tokens = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"].map { count(usage[$0]) }.reduce(0, +)
        return .request(Request(tokens: tokens, at: time(object)))
    }

    private static func codex(_ object: [String: Any]) -> ContextEvent? {
        if object["type"] as? String == "compacted" { return .compacted }
        guard object["type"] as? String == "event_msg", let payload = object["payload"] as? [String: Any] else { return nil }
        if payload["type"] as? String == "context_compacted" { return .compacted }
        // Without `info` the line only carries the account's limits.
        guard payload["type"] as? String == "token_count", let info = payload["info"] as? [String: Any],
              let last = info["last_token_usage"] as? [String: Any] else { return nil }
        let total = (info["total_token_usage"] as? [String: Any])?["total_tokens"] as? Int
        return .request(Request(tokens: count(last["input_tokens"]), at: time(object), runningTotal: total))
    }

    private static func count(_ value: Any?) -> Int { min(max(value as? Int ?? 0, 0), 1 << 40) }

    private static func time(_ object: [String: Any]) -> Date? {
        guard let text = object["timestamp"] as? String else { return nil }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)) ?? (try? Date.ISO8601FormatStyle().parse(text))
    }
}

/// "182K", "4.5K", "1.3M".
enum TokenCount {
    static func short(_ count: Int) -> String {
        var value = Double(count), unit = ""
        for next in ["K", "M", "B"] where rounded(value) >= 1000 {
            value /= 1000
            unit = next
        }
        let shown = rounded(value)
        return (shown == shown.rounded() ? String(Int(shown)) : String(format: "%.1f", shown)) + unit
    }

    /// One decimal below 100, none above.
    private static func rounded(_ value: Double) -> Double {
        value < 99.95 ? (value * 10).rounded() / 10 : value.rounded()
    }
}
