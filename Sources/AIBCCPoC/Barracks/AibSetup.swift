import Foundation

/// aib 1.9.0's setup commands from the app: personal defaults, `doctor
/// --json`, `init`/`sync` previews (`--dry-run --json`), `barracks add`.
/// The app never assembles these files itself: aib runs the real steps
/// (a preview runs them on a scratch copy), so a barrack made here and one
/// made with the CLI are the same (RFC v1.9 §8.2).
///
/// Output is read from a login shell with stderr merged in, so the JSON is
/// the last `{"schema":1…` line (as `aib handoff`).
enum AibJSON {
    static let schema = 1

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

    /// The last non-empty line without color codes: what to show on failure.
    static func lastLine(_ output: String) -> String {
        let lines = output.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
            .components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return String((lines.last ?? "").prefix(240))
    }

    private struct SchemaProbe: Decodable { let schema: Int }
}

/// agent.yaml `approval` (aib 1.9.0): how much the agent confirms before it
/// executes. `all` starts Claude in plan mode (`aib start` adds
/// `--permission-mode plan`); Codex has no documented switch for that, so
/// there it is guidance only (RFC v1.9 §6).
enum Approval: String, CaseIterable, Identifiable, Sendable, Codable {
    case risky, all

    var id: String { rawValue }
    var label: String { self == .risky ? "위험한 작업만" : "모든 실행 요청" }
    var detail: String {
        self == .risky ? "조회·질답은 바로, 파괴적 변경·외부 전송·범위 확대는 먼저 확인"
            : "새 실행 요청마다 계획과 확인 방법을 보이고 승인 후 실행 (Claude는 plan mode)"
    }

    /// Same reading as aib's `_aib_approval_policy`: the first `approval:`
    /// line, an optional quote, the letters after it; anything but `all`
    /// (no key, a typo) is `risky`.
    static func parse(yaml: String) -> Approval {
        for line in yaml.components(separatedBy: .newlines) where line.hasPrefix("approval:") {
            var rest = Substring(line.dropFirst("approval:".count)).drop { $0 == " " || $0 == "\t" }
            if rest.first == "\"" || rest.first == "'" { rest = rest.dropFirst() }
            return rest.prefix { $0.isASCII && $0.isLetter } == "all" ? .all : .risky
        }
        return .risky
    }

    static func of(barrackPath: String) -> Approval {
        parse(yaml: (try? String(contentsOfFile: barrackPath + "/agent.yaml", encoding: .utf8)) ?? "")
    }
}

/// `aib defaults get --json`: the first values of a barrack made on this
/// Mac (~/.aib/defaults.json, shared with the CLI's first `aib init`).
struct AibDefaults: Decodable, Equatable, Sendable {
    var approval: Approval
    var recall: String
    var claudeMemory: String
    var file: String
    var saved: Bool
    enum CodingKeys: String, CodingKey { case approval, recall, file, saved, claudeMemory = "claude_memory" }
}

/// `aib doctor --json`: what the first-run sheet shows as status lines.
struct AibDoctor: Decodable, Equatable, Sendable {
    struct Version: Decodable, Equatable, Sendable { let version: String; let path: String }
    struct Client: Decodable, Equatable, Sendable { let path: String; let version: String }
    struct Clients: Decodable, Equatable, Sendable { let claude: Client?; let codex: Client? }
    struct Hooks: Decodable, Equatable, Sendable {
        let claude: Bool
        let codex: Bool
        let codexTrust: String
        enum CodingKeys: String, CodingKey { case claude, codex, codexTrust = "codex_trust" }
    }
    struct ClaudeMemory: Decodable, Equatable, Sendable {
        let enabled: Bool
        let source: String
        let memoryMD: String
        let loadedBytes: Int
        enum CodingKeys: String, CodingKey { case enabled, source, memoryMD = "memory_md", loadedBytes = "loaded_bytes" }
    }
    struct CodexMemories: Decodable, Equatable, Sendable { let enabled: Bool; let source: String }
    /// aib 1.10 (experiment): records that overlap a new request, for every
    /// barrack on this Mac. Absent before 1.10 — the sheet then hides the switch.
    struct Recall: Decodable, Equatable, Sendable { let enabled: Bool; let source: String }
    /// aib 1.12: the model Codex is set to, checked against the account's
    /// list (`known` nil: not checked). Absent before 1.12.
    struct CodexModel: Decodable, Equatable, Sendable { let configured: String?; let known: Bool?; let source: String? }
    struct Models: Decodable, Equatable, Sendable { let codex: CodexModel? }

    let aib: Version
    let clients: Clients
    let hooks: Hooks
    let claudeAutoMemory: ClaudeMemory
    let codexMemories: CodexMemories
    let recall: Recall?
    let models: Models?
    enum CodingKeys: String, CodingKey {
        case aib, clients, hooks, recall, models, claudeAutoMemory = "claude_auto_memory", codexMemories = "codex_memories"
    }
}

/// `aib init|sync … --dry-run --json`: the real steps run on a scratch copy
/// and compared with the barrack as it is (nothing is written).
struct AibPreview: Decodable, Equatable, Sendable {
    struct File: Decodable, Equatable, Sendable, Identifiable {
        enum Action: String, Decodable, Sendable { case create, update, keep }
        let path: String
        let action: Action
        var id: String { path }
    }
    struct Summary: Decodable, Equatable, Sendable { let create, update, keep: Int }
    struct Soul: Decodable, Equatable, Sendable {
        let purpose: String?
        let doneCriteria: [String]
        enum CodingKeys: String, CodingKey { case purpose, doneCriteria = "done_criteria" }
    }
    struct Agent: Decodable, Equatable, Sendable {
        let description: String
        let approval: Approval
        /// aib 1.13: agent.yaml `check` after the step (nil from older aib).
        var check: String?
    }
    /// aib 1.13: what the folder already has — check command candidates found
    /// from its files alone (nothing is run).
    struct Detected: Decodable, Equatable, Sendable {
        let checkCandidates: [BarrackAudit.Candidate]
        enum CodingKeys: String, CodingKey { case checkCandidates = "check_candidates" }
    }
    struct Growth: Decodable, Equatable, Sendable {
        /// corrections (1.9.0 rows) · legacy (the old rows, kept until the user switches) · custom
        let current: String
        let after: String
        let updateAvailable: Bool
        enum CodingKeys: String, CodingKey { case current, after, updateAvailable = "update_available" }
    }
    /// aib 1.11: a default skill's copy in the barrack — missing, current,
    /// outdated (aib will update it) or modified (aib leaves it alone).
    struct ManagedSkill: Decodable, Equatable, Sendable {
        let path: String
        let status: String
        var isModified: Bool { status == "modified" }
    }
    struct Prompt: Decodable, Equatable, Sendable {
        let policyLine: String
        let `protocol`: String
        enum CodingKeys: String, CodingKey { case policyLine = "policy_line", `protocol` }
    }

    /// aib 1.13+, init only: what init does about git (nil for sync and from older aib).
    struct Git: Decodable, Equatable, Sendable {
        /// init · existing · off · no_git · unknown
        let state: String
        let toplevel: String?
        let message: String?

        /// The preview line, and whether it needs the person's attention.
        var summary: (text: String, warning: Bool) {
            switch state {
            case "init": return ("Git: 새 저장소를 만듭니다(git init, 커밋 없음)", false)
            case "existing": return ("Git: 저장소 \(toplevel ?? "?") 안 — 새로 만들지 않고 그대로 씁니다", false)
            case "off": return ("Git: 저장소를 만들지 않습니다", false)
            case "no_git": return ("Git이 설치되어 있지 않아 저장소를 만들지 않습니다", true)
            default: return ("Git: 저장소인지 알 수 없어 그대로 둡니다 — \(message ?? state)", true)
            }
        }
    }

    let kind: String
    let target: String
    let barrackExists: Bool
    let files: [File]
    let summary: Summary
    let soul: Soul
    let agent: Agent
    let claudeSettingsChanged: Bool
    let growthPolicy: Growth
    let promptPreview: Prompt
    /// nil before aib 1.11.
    let managedSkills: [ManagedSkill]?
    let git: Git?
    /// nil before aib 1.13.
    let detected: Detected?
    enum CodingKeys: String, CodingKey {
        case kind, target, files, summary, soul, agent, git, detected, managedSkills = "managed_skills"
        case barrackExists = "barrack_exists", claudeSettingsChanged = "claude_settings_changed"
        case growthPolicy = "growth_policy", promptPreview = "prompt_preview"
    }

    /// Created or changed files, in aib's order (keep is the rest).
    var changes: [File] { files.filter { $0.action != .keep } }
}

/// `aib barracks add <path> --json`: registered, no project file changed.
struct BarrackAddResult: Decodable, Equatable, Sendable {
    struct Sourced: Decodable, Equatable, Sendable { let value: String?; let source: String? }
    struct ApprovalSource: Decodable, Equatable, Sendable { let value: Approval; let source: String }
    let path: String
    let name: String
    let registered: Bool
    let filesChanged: Int
    let purpose: Sourced
    let doneCriteria: [String]
    let approval: ApprovalSource
    let description: String
    let aibVersion: String
    let growthPolicy: String
    enum CodingKeys: String, CodingKey {
        case path, name, registered, purpose, approval, description
        case filesChanged = "files_changed", doneCriteria = "done_criteria", aibVersion = "aib_version", growthPolicy = "growth_policy"
    }
}

/// What the new-barrack sheet passes to `aib init` (RFC v1.9 §8.2).
struct InitOptions: Equatable, Sendable {
    var purpose = ""
    var done: [String] = []
    var approval: Approval = .risky
    /// "off" writes `autoMemoryEnabled: false` to the barrack's
    /// .claude/settings.json; "keep" leaves Claude's default.
    var claudeMemory = "keep"
    /// false passes `--no-git` (aib 1.13+; the sheet offers it only when
    /// aib's preview has `git`). true: init makes a folder that is in no
    /// repository one.
    var git = true
    /// agent.yaml `check` (aib 1.13+; the sheet offers it only when aib's
    /// preview has `detected`). Empty: no `--check`.
    var check = ""

    var arguments: [String] {
        var out: [String] = []
        let purpose = purpose.trimmingCharacters(in: .whitespacesAndNewlines)
        if !purpose.isEmpty { out += ["--purpose", purpose] }
        for item in done.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !item.isEmpty { out += ["--done", item] }
        out += ["--approval", approval.rawValue, "--claude-memory", claudeMemory == "off" ? "off" : "keep"]
        let check = StructuredEditingLine.single(check)
        if !check.isEmpty { out += ["--check", check] }
        if !git { out.append("--no-git") }
        return out
    }
}

/// One line, trimmed: what a single-line field may pass to aib.
enum StructuredEditingLine {
    static func single(_ text: String) -> String {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }
}

enum AibSetup {
    typealias Runner = @Sendable (_ command: String, _ directory: String, _ environment: [String: String]) async -> (output: String, status: Int32)

    static let minimumAib = "1.10.0"  // 1.9.0 was released as part of 1.10.0
    /// No update notice in the JSON's way, never a question on a pipe.
    static let prefix = "AIB_NO_UPDATE_CHECK=1 AIB_NO_PROMPT=1 aib"

    static let liveRunner: Runner = { command, directory, environment in
        await ProcessOutput.runWithStatus(URL(fileURLWithPath: "/bin/zsh"), UserShell.loginArguments(command), in: directory,
                                          environment: environment)
    }

    static func command(_ arguments: [String]) -> String {
        ([prefix] + arguments.map(AgentLauncher.shellQuote)).joined(separator: " ")
    }

    static func initCommand(path: String, options: InitOptions, dryRun: Bool) -> String {
        command(["init", path] + options.arguments + (dryRun ? ["--dry-run", "--json"] : []))
    }

    static func syncCommand(dryRun: Bool, growthPolicy: Bool) -> String {
        command(["sync"] + (dryRun ? ["--dry-run", "--json"] : []) + (growthPolicy ? ["--growth-policy"] : []) + ["."])
    }

    static func addCommand(path: String) -> String { command(["barracks", "add", path, "--json"]) }
    static let defaultsCommand = command(["defaults", "get", "--json"])
    static func setDefaultCommand(_ key: String, _ value: String) -> String { command(["defaults", "set", key, value]) }
    static let doctorCommand = command(["doctor", "--json"])

    /// nil = this aib has no `defaults` (older than 1.9.0): the sheets fall
    /// back to what they did before.
    static func defaults(runner: Runner = liveRunner) async -> AibDefaults? {
        let result = await runner(defaultsCommand, NSHomeDirectory(), [:])
        return result.status == 0 ? AibJSON.parse(result.output, as: AibDefaults.self) : nil
    }

    static func setDefault(_ key: String, _ value: String, runner: Runner = liveRunner) async -> Bool {
        await runner(setDefaultCommand(key, value), NSHomeDirectory(), [:]).status == 0
    }

    static func doctor(in directory: String = NSHomeDirectory(), runner: Runner = liveRunner) async -> AibDoctor? {
        let result = await runner(doctorCommand, directory, [:])
        return AibJSON.parse(result.output, as: AibDoctor.self)
    }

    static func preview(path: String, options: InitOptions, environment: [String: String] = [:],
                        runner: Runner = liveRunner) async -> Result<AibPreview, BarrackAdmin.Failure> {
        let result = await runner(initCommand(path: path, options: options, dryRun: true), NSHomeDirectory(), environment)
        if result.status == 0, let preview = AibJSON.parse(result.output, as: AibPreview.self) { return .success(preview) }
        return .failure(BarrackAdmin.Failure(output: result.output, status: result.status))
    }

    static func syncPreview(barrack: String, growthPolicy: Bool, environment: [String: String] = [:],
                            runner: Runner = liveRunner) async -> Result<AibPreview, BarrackAdmin.Failure> {
        let result = await runner(syncCommand(dryRun: true, growthPolicy: growthPolicy), barrack, environment)
        if result.status == 0, let preview = AibJSON.parse(result.output, as: AibPreview.self) { return .success(preview) }
        return .failure(BarrackAdmin.Failure(output: result.output, status: result.status))
    }
}
