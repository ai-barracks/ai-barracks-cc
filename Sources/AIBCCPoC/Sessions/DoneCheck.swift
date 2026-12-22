import Foundation

/// aib 1.8.0 Done·Check in a session file's header: what finishes the task
/// (`- **Done**:`) and how it was verified (`- **Check**: <방법> → 통과|실패|
/// 생략: 사유|미실시 (<증거>)`). Read as aib's `_aib_check_missing` reads it
/// — header lines only (before the first `## `, outside fenced code and
/// comments), the field written exactly once, the result after the last "→"
/// — so a chip does not show a result where aib's end check warns. The result
/// is the agent's own report (RFC v1.9 §8.7: the screen shows it instead of a
/// Stop-hook reminder to the model).
struct DoneCheck: Equatable, Sendable {
    enum Result: Equatable, Sendable {
        case passed, failed, skipped, notRun
        /// A result aib accepts but that is none of the four words.
        case other(String)

        var word: String {
            switch self {
            case .passed: "통과"
            case .failed: "실패"
            case .skipped: "생략"
            case .notRun: "미실시"
            case .other(let text): String(text.prefix(12))
            }
        }

        static func parse(_ text: String) -> Result {
            for (word, result) in [("통과", Result.passed), ("실패", .failed), ("생략", .skipped), ("미실시", .notRun)]
            where text.hasPrefix(word) { return result }
            return .other(text)
        }
    }

    /// The Done criterion; nil while it is the template's "(pending)".
    let done: String?
    /// The Check method, before the last "→".
    let method: String?
    let result: Result?
    /// What follows the result word: the reason or the evidence.
    let evidence: String?
    /// The whole Check value, as aib reads it (aib 1.14 compares it with the
    /// line `aib check run` wrote).
    var raw: String? = nil

    /// Nothing written yet (a new session, or one from before aib 1.8.0).
    var isEmpty: Bool { done == nil && method == nil && result == nil }

    static func read(_ text: String) -> DoneCheck {
        let header = headerLines(text)
        let done = field("Done", in: header).flatMap(shown)
        guard let check = field("Check", in: header).flatMap(shown) else {
            return DoneCheck(done: done, method: nil, result: nil, evidence: nil)
        }
        guard let arrow = check.range(of: "→", options: .backwards) else {
            return DoneCheck(done: done, method: check, result: nil, evidence: nil, raw: check)
        }
        let method = shown(String(check[..<arrow.lowerBound]))
        guard let after = shown(String(check[arrow.upperBound...])) else {
            return DoneCheck(done: done, method: method, result: nil, evidence: nil, raw: check)
        }
        let result = Result.parse(after)
        var evidence: String?
        if case .other = result {} else {
            let rest = after.dropFirst(result.word.count).trimmingCharacters(in: CharacterSet(charactersIn: " \t:：-—"))
            evidence = rest.isEmpty ? nil : rest
        }
        return DoneCheck(done: done, method: method, result: result, evidence: evidence, raw: check)
    }

    /// What the chips say. `ended`: the session is over, so a missing
    /// result is what aib's end check warns about (CHECK_MISSING); while it
    /// runs a result comes at the end of the task, not every turn, so it is
    /// only "Check 전".
    enum Tone: Equatable, Sendable { case passed, failed, attention, neutral, pending }

    /// `run`: aib 1.14's record for this session; when the Check line is the
    /// one aib wrote, the chip says aib judged it.
    func label(ended: Bool, run: CheckRun? = nil) -> String {
        if let result { return "Check \(result.word)" + (run?.wrote(self) == true ? " · aib" : hidesFailure(run) ? " · aib 실행 실패" : "") }
        return ended ? "Check 없음" : "Check 전"
    }

    /// The record says 통과, but the newest run aib made of the check command
    /// did not pass (an ended session's file stays as it was sealed).
    private func hidesFailure(_ run: CheckRun?) -> Bool {
        guard result == .passed, let run, !run.wrote(self) else { return false }
        return run.result != .pass
    }

    func tone(ended: Bool, run: CheckRun? = nil) -> Tone {
        if hidesFailure(run) { return .attention }
        return switch result {
        case .passed?: .passed
        case .failed?: .failed
        case .notRun?: .attention
        case .skipped?, .other?: .neutral
        case nil: ended ? .attention : .pending
        }
    }

    func help(ended: Bool, run: CheckRun? = nil) -> String {
        if result != nil, let run, run.wrote(self) { return run.help }
        var lines: [String] = []
        if let method { lines.append("확인 방법: \(method)") }
        if let evidence { lines.append("근거: \(evidence)") }
        if result == nil {
            lines.append(ended ? "끝난 세션인데 Check 결과가 없습니다(aib 종료 검사 경고)."
                               : "끝낼 때 '→ 통과|실패|생략: 사유|미실시'로 결과를 적습니다.")
        } else {
            lines.append("에이전트가 적은 결과입니다(자기 신고).")
        }
        if let run, !run.wrote(self) {
            lines.append("aib 실행 기록은 따로 있습니다: `\(run.command)` \(run.result.rawValue) · \(run.summary).")
        }
        return lines.joined(separator: "\n")
    }

    /// The header: lines before the first `## `, without fenced code and
    /// `<!-- -->` comments (aib's `_AIB_MD_AWK` skip).
    static func headerLines(_ text: String) -> [String] {
        // History reads this for every row: stop at the first section
        // instead of splitting the whole record.
        var lines: [String] = []
        var fence = false, comment = false
        text.enumerateLines { line, stop in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if fence {
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fence = false }
                return
            }
            if comment {
                if trimmed.contains("-->") { comment = false }
                return
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fence = true; return }
            if trimmed.hasPrefix("<!--") {
                if !trimmed.contains("-->") { comment = true }
                return
            }
            if line.hasPrefix("## ") { stop = true; return }
            lines.append(line)
        }
        return lines
    }

    /// `- **Name**:` or `- **Name:**`, exactly once (twice is ambiguous, as in aib).
    static func field(_ name: String, in header: [String]) -> String? {
        let prefixes = ["- **\(name)**:", "- **\(name):**"]
        let values = header.compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let prefix = prefixes.first(where: { trimmed.hasPrefix($0) }) else { return nil }
            return String(trimmed.dropFirst(prefix.count))
        }
        return values.count == 1 ? values[0] : nil
    }

    private static func shown(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || trimmed.hasPrefix("(pending)") ? nil : trimmed
    }
}
