import Foundation

/// aib default skills that start a new agent pane with the client's explicit
/// skill call as its first request: learning mode (aib 1.11 `learning-mode`)
/// and deepen (aib 1.15 `deepen`, experiment E5 — RFC v1.15 §2.4).
enum StarterSkill: String, CaseIterable, Identifiable, Sendable {
    case learning = "learning-mode"
    case deepen

    var id: String { rawValue }
    var skillPath: String { "skills/\(rawValue)/SKILL.md" }
    var minimumAib: String { self == .learning ? "1.11" : "1.15" }
    var title: String { self == .learning ? "학습 모드 시작" : "깊게 시작" }
    var symbol: String { self == .learning ? "graduationcap" : "scope" }
    var blurb: String {
        switch self {
        case .learning: "정답 대신 질문으로 스스로 답에 닿게 돕습니다. '그냥 알려줘'라고 하면 바로 답하고, '학습 모드 끝'으로 마칩니다."
        case .deepen: "시작 전에 전문가라면 더 할 일·원자료·도구·바깥 판정을 답하고, 요청을 더 깊은 버전으로 다시 써서 제안합니다. 채택·일부만·원래대로를 고르기 전에는 손대지 않습니다."
        }
    }
    var placeholder: String { self == .learning ? "무엇을 배울까요? (예: Raft 합의)" : "무엇을 깊게 할까요? (예: API 응답 시간 p95 줄이기)" }
    var unavailable: String { "aib \(minimumAib) 이상으로 aib sync 하면 쓸 수 있습니다" }

    /// `/<skill> <text>` (Claude) or `$<skill> <text>` (Codex) — both start the
    /// skill as a first request (RFC v1.11 §6.1). The text is trimmed and its
    /// lines joined with one space.
    func firstRequest(_ text: String, client: AgentClient) -> String {
        let oneLine = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return (client == .codex ? "$" : "/") + rawValue + " " + oneLine
    }

    /// The barrack has the skill (`aib sync` from minimumAib on puts it there).
    func available(barrackPath: String) -> Bool {
        FileManager.default.fileExists(atPath: URL(fileURLWithPath: barrackPath).appendingPathComponent(skillPath).path)
    }

    static func canStart(text: String, barrackSelected: Bool, available: Bool) -> Bool {
        barrackSelected && available && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Learning mode (aib 1.11 default skill `learning-mode`): a new agent pane whose
/// first request is the client's explicit skill call, so it starts as a tutor.
enum LearningMode {
    static let skillPath = StarterSkill.learning.skillPath

    static func firstRequest(topic: String, client: AgentClient) -> String {
        StarterSkill.learning.firstRequest(topic, client: client)
    }

    static func available(barrackPath: String) -> Bool {
        StarterSkill.learning.available(barrackPath: barrackPath)
    }

    static func canStart(topic: String, barrackSelected: Bool, available: Bool) -> Bool {
        StarterSkill.canStart(text: topic, barrackSelected: barrackSelected, available: available)
    }
}
