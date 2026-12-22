import Carbon.HIToolbox
import Foundation

/// CommandCenter 2.7 with aib 1.11 (ai-barracks docs/rfcs/v1.11-default-skills.md):
/// aib's default skills (managed_skills in the sync preview) and starting learning mode.
/// The 1.11 JSON below is real `aib sync --dry-run --json` output, shortened.
@MainActor
enum LearningModeTests {
    static func run() -> [TestResult] { [managedSkills(), firstRequest(), codexGuidanceKeepsTask(), startRules()] }

    static let sync111 = #"{"schema":1,"kind":"sync","target":"/t/b1","barrack_exists":true,"files":[{"action":"keep","path":"skills/council/SKILL.md"},{"action":"keep","path":"skills/learning-mode/SKILL.md"}],"summary":{"create":0,"update":0,"keep":2},"managed_skills":[{"path":"skills/council/SKILL.md","status":"modified"},{"path":"skills/learning-mode/SKILL.md","status":"current"}],"soul":{"done_criteria":[],"purpose":null},"agent":{"description":"","approval":"risky"},"claude_settings":null,"claude_settings_changed":false,"growth_policy":{"current":"corrections","after":"corrections","update_available":false},"prompt_preview":{"policy_line":"[AIB POLICY] 실행 전 승인: 위험한 작업만","protocol":""}}"#

    /// SK-03a: 1.11 managed_skills decode (and 1.10 JSON without them still does);
    /// the Skills line says whether aib still updates a default skill.
    static func managedSkills() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        if let p = AibJSON.parse(sync111, as: AibPreview.self) {
            let council = p.managedSkills?.first { $0.path == "skills/council/SKILL.md" }
            let learning = p.managedSkills?.first { $0.path == "skills/learning-mode/SKILL.md" }
            if council?.isModified != true || learning?.isModified != false || learning?.status != "current" {
                failures.append("1.11 values \(String(describing: p.managedSkills))")
            }
        } else { failures.append("1.11 decode") }
        if let old = AibJSON.parse(WorkingStyleTests.syncPreview, as: AibPreview.self) {
            if old.managedSkills != nil { failures.append("1.10 JSON has managedSkills") }
        } else { failures.append("1.10 decode") }
        if SkillNote.text(seeded: true, modified: false) != "aib 기본 skill — aib sync가 새 판으로 갱신합니다. 편집하면 그 뒤로는 갱신하지 않습니다" {
            failures.append("seeded text")
        }
        if SkillNote.text(seeded: true, modified: true) != "고친 사본 · aib가 갱신하지 않음 — aib 판으로 되돌리려면 파일을 지우고 aib sync" {
            failures.append("modified text")
        }
        if SkillNote.text(seeded: false, modified: false) != nil { failures.append("user skill has a note") }
        return .make("SK-03a", "aib 1.11 기본 스킬 상태(managed_skills) 해석 · 1.10 JSON 호환 · Skills 안내 문구",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// LM-01a: the first request is the client's explicit skill call (RFC v1.11 §6.1 #4)
    /// and reaches the agent byte for byte through `aib start <client> '<request>'`.
    static func firstRequest() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let topic = "  Raft 'leader'\n선출  "
        if LearningMode.firstRequest(topic: topic, client: .claude) != "/learning-mode Raft 'leader' 선출" { failures.append("claude request") }
        if LearningMode.firstRequest(topic: topic, client: .codex) != "$learning-mode Raft 'leader' 선출" { failures.append("codex request") }
        let task = "/learning-mode a'b $x `y`"
        let line = AgentLauncher.start(.claude, skipPermissions: false, task: task) ?? ""
        if line != "aib start claude '/learning-mode a'\\''b $x `y`'" { failures.append("start line: \(line)") }
        if AgentLauncher.start(.codex, skipPermissions: false) != "aib start codex" { failures.append("no task changed the line") }
        if AgentLauncher.command(for: .claude, skipPermissions: true, task: nil) != AgentLauncher.command(for: .claude, skipPermissions: true) {
            failures.append("nil task changed the command")
        }
        for value in ["a'b", "$HOME", "`id`", "학습 모드", "line1\nline2", "$learning-mode 'q' \"x\" \\"] {
            let once = shellOutput("printf '%s' " + AgentLauncher.shellQuote(value))
            let twice = shellOutput("/bin/zsh -fc " + AgentLauncher.shellQuote("printf '%s' " + AgentLauncher.shellQuote(value)))
            if once != value || twice != value { failures.append("round trip \(value.debugDescription): \(once.debugDescription) / \(twice.debugDescription)") }
        }
        return .make("LM-01a", "학습 모드 첫 요청 = 클라이언트 명시 호출(/learning-mode·$learning-mode) · aib start 인자로 글자 그대로(따옴표·$·백틱·한글·줄바꿈)",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// LM-01c: in an `approval: all` barrack Codex waits for the guidance prompt;
    /// the request survives it.
    static func codexGuidanceKeepsTask() -> TestResult {
        let start = ContinuousClock.now
        let request = CodexGuidance(barrackPath: "/t/b", barrackName: "b", start: AgentStart(client: .codex, task: "$learning-mode Raft"))
        let plain = CodexGuidance(barrackPath: "/t/b", barrackName: "b")
        let ok = request.start.task == "$learning-mode Raft" && plain.start.task == nil && request != plain
        return .make("LM-01c", "Codex 실행 전 승인 안내 뒤에도 학습 모드 첫 요청 유지",
                     status: ok ? .pass : .fail, cause: .app,
                     evidence: ["task": request.start.task ?? "nil"], startedAt: start)
    }

    /// LM-01b: start only in a barrack that has the skill (aib 1.11+) and with a topic;
    /// ⌘⇧L opens the sheet (ShortcutTests.rules checks it against every other key).
    static func startRules() -> TestResult {
        let start = ContinuousClock.now
        var failures: [String] = []
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-lm-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let skill = root.appendingPathComponent(LearningMode.skillPath)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if LearningMode.available(barrackPath: root.path) { failures.append("available without the skill") }
        try? FileManager.default.createDirectory(at: skill.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("---\nname: learning-mode\n---\n".utf8).write(to: skill)
        if !LearningMode.available(barrackPath: root.path) { failures.append("not available with the skill") }
        if LearningMode.canStart(topic: " \n ", barrackSelected: true, available: true) { failures.append("blank topic") }
        if LearningMode.canStart(topic: "Raft", barrackSelected: false, available: true) { failures.append("no barrack") }
        if LearningMode.canStart(topic: "Raft", barrackSelected: true, available: false) { failures.append("no skill") }
        if !LearningMode.canStart(topic: "Raft", barrackSelected: true, available: true) { failures.append("all set") }
        if ShortcutAction.learning.defaultChord != KeyChord(kVK_ANSI_L, [.command, .shift])
            || ShortcutAction.learning.title != "학습 모드 시작…" || ShortcutAction.learning.group != .agents {
            failures.append("shortcut")
        }
        return .make("LM-01b", "학습 모드 시작 조건(배럭·learning-mode 스킬·주제) · ⌘⇧L \"학습 모드 시작…\"",
                     status: failures.isEmpty ? .pass : .fail, cause: .app,
                     evidence: ["failures": failures.joined(separator: " | ")], startedAt: start)
    }

    /// stdout of `/bin/zsh -fc <script>` (no rc files).
    private static func shellOutput(_ script: String) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-fc", script]
        let pipe = Pipe()
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return "<run failed>" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
