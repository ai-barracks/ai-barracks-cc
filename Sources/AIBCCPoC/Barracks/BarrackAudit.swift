import Foundation

/// `aib barracks audit --json` (aib 1.13): what the templates offer that
/// this barrack does not use yet. `aib sync` fits a barrack's files to the
/// templates but cannot fill what a person writes (SOUL Purpose, Done
/// Criteria, the check command), switch the user's GROWTH policy or fix old
/// rules, so a barrack made two versions ago ran without half of it and
/// nothing said so. aib reads; the app routes each item to the screen that
/// already fixes it (RFC v1.13 §5 in ai-barracks).
struct BarrackAudit: Decodable, Equatable, Sendable {
    struct Version: Decodable, Equatable, Sendable { let barrack: String?; let current: String }
    struct Summary: Decodable, Equatable, Sendable { let total, ok, todo, info: Int }
    struct Candidate: Decodable, Equatable, Sendable, Identifiable {
        let command: String
        let source: String
        var id: String { command }
    }
    struct Oldest: Decodable, Equatable, Sendable { let line: Int }
    /// Each item fills the part of `detail` it has; the rest is nil.
    struct Detail: Decodable, Equatable, Sendable {
        var files: [AibPreview.File]?
        var candidates: [Candidate]?
        var value: String?
        var count: Int?
        var lines: [Int]?
        var bytes: Int?
        var max: Int?
        var oldest: [Oldest]?
        var topics: Int?
        var sessions: Int?
        var done: Int?
        var check: Int?
        /// aib 1.14: Check lines aib wrote from `aib check run`.
        var ran: Int?
        var modified: [String]?
        var policy: String?
        var state: String?
        var message: String?
        var isDefault: Bool?
        enum CodingKeys: String, CodingKey {
            case files, candidates, value, count, lines, bytes, max, oldest, topics, sessions, done, check, ran, modified, policy, state, message
            case isDefault = "default"
        }
    }
    struct Fix: Decodable, Equatable, Sendable {
        /// sync · input · choice · agent · command · none
        let kind: String
        /// input: soul.purpose · soul.done_criteria · agent.check
        let field: String?
        /// choice / command: what to run (sync: "aib sync")
        let command: String?
        /// An agent can propose this one (in `request`).
        let agent: Bool
    }
    struct Item: Decodable, Equatable, Sendable, Identifiable {
        let id: String
        let title: String
        /// ok · missing · empty · legacy · over · off · info
        let state: String
        let since: String?
        /// The feature came after the barrack's last sync (agent.yaml aib_version).
        let new: Bool
        let why: String
        let detail: Detail
        let fix: Fix

        var isTodo: Bool { state != "ok" && state != "info" }
        var stateLabel: String {
            switch state {
            case "ok": "ok"
            case "missing": "없음"
            case "empty": "비어 있음"
            case "legacy": "옛 방식"
            case "over": "넘침"
            case "off": "꺼짐"
            default: "참고"
            }
        }

        /// One line of evidence after the title (counts, the files sync would change).
        var detailText: String? {
            switch id {
            case "template" where isTodo: (detail.files ?? []).map { "\($0.action.rawValue) \($0.path)" }.joined(separator: ", ")
            case "done_criteria" where detail.isDefault == true: "템플릿 기본 그대로"
            case "check_command" where isTodo && !(detail.candidates ?? []).isEmpty:
                "후보: " + (detail.candidates ?? []).map { "\($0.command) (\($0.source))" }.joined(separator: ", ")
            case "rules_condition" where isTodo: "\(detail.count ?? 0)개 — " + (detail.lines ?? []).map { "RULES.md:\($0)" }.joined(separator: ", ")
            case "rules_size": "\(detail.bytes ?? 0) / \(detail.max ?? 0) bytes"
            case "aliases" where isTodo: "토픽 \(detail.topics ?? 0)개, 묶음 없음"
            case "skills" where state == "info": "고친 스킬: " + (detail.modified ?? []).joined(separator: ", ")
            case "growth_policy" where state == "info": "사용자가 직접 쓴 정책"
            case "git" where state == "info": detail.message ?? detail.state
            case "done_check": "끝난 세션 \(detail.sessions ?? 0)개 중 Done \(detail.done ?? 0) · Check 결과 \(detail.check ?? 0)"
                + (detail.ran.map { " · aib가 돌림 \($0)" } ?? "")
            default: nil
            }
        }

        /// Where the app fixes it.
        var route: BarrackAuditRoute {
            switch fix.kind {
            case "sync": .sync
            case "input": fix.field == "agent.check" ? .agentYaml : .soul
            case "choice": .growthPolicy
            case "agent": .agent
            case "command": .gitInit
            default: .none
            }
        }
    }

    let schema: Int
    let target: String
    let name: String
    let aibVersion: Version
    let summary: Summary
    let items: [Item]
    /// For an agent: propose for each gap it can help with, change nothing
    /// until the person picks (nil: nothing to ask).
    let request: String?
    enum CodingKeys: String, CodingKey { case schema, target, name, summary, items, request, aibVersion = "aib_version" }

    /// What needs a decision, features newer than the barrack's last sync first.
    var todo: [Item] {
        let open = items.filter(\.isTodo)
        return open.filter(\.new) + open.filter { !$0.new }
    }

    var info: [Item] { items.filter { $0.state == "info" } }

    /// "템플릿 활용 6/10"
    var headline: String { "템플릿 활용 \(summary.ok)/\(summary.total)" }

    /// The 정비 queue item: one line per open gap, newest features first.
    var maintenanceItem: MaintenanceItem? {
        guard !todo.isEmpty else { return nil }
        let lines = todo.map { item in
            "\(item.title) — \(item.stateLabel)" + (item.new ? " (aib \(item.since ?? "")에서 생김)" : "")
        }
        return MaintenanceItem(kind: .audit, title: "템플릿 빈 곳", count: todo.count,
                               details: lines + ["Barrack 화면 Info의 '템플릿 점검'에서 항목마다 고칩니다"],
                               command: "aib barracks audit .")
    }
}

/// The screen each audit item goes to.
enum BarrackAuditRoute: Equatable, Sendable {
    /// `aib sync` in a pane, dry run first (as the aib_version button).
    case sync
    /// The SOUL.md form (Purpose, Done Criteria).
    case soul
    /// The agent.yaml form (check).
    case agentYaml
    /// `aib sync --growth-policy` in a pane, dry run first.
    case growthPolicy
    /// A new agent whose first request is the audit's `request`.
    case agent
    /// The Git screen's "Git 저장소 만들기" (issue #1).
    case gitInit
    case none

    var buttonTitle: String? {
        switch self {
        case .sync: "Sync…"
        case .soul: "SOUL 편집"
        case .agentYaml: "agent.yaml 편집"
        case .growthPolicy: "정책 바꾸기…"
        case .agent: "에이전트에게 안 받기"
        case .gitInit: "Git 화면에서 만들기"
        case .none: nil
        }
    }
}

enum BarrackAuditClient {
    typealias Runner = @Sendable (_ command: String, _ directory: String) async -> (output: String, status: Int32)

    static let minimumAib = "1.13.0"
    static let command = AibSetup.command(["barracks", "audit", ".", "--json"])

    static let liveRunner: Runner = { command, directory in
        await ProcessOutput.runWithStatus(URL(fileURLWithPath: "/bin/zsh"), UserShell.loginArguments(command), in: directory)
    }

    static func run(in barrack: String, runner: Runner = liveRunner) async -> Result<BarrackAudit, Failure> {
        let result = await runner(command, barrack)
        return classify(output: result.output, status: result.status)
    }

    enum Failure: Error, Equatable, Sendable {
        /// The installed aib has no `barracks audit` (before 1.13).
        case unsupported
        case failed(String)

        var message: String {
            switch self {
            case .unsupported: "aib \(BarrackAuditClient.minimumAib) 이상에서 볼 수 있습니다 (aib update)"
            case let .failed(reason): "점검 실패: \(reason)"
            }
        }
    }

    /// A good answer first, then "old aib" (1.12 lists the barracks for an
    /// unknown subcommand, or says so), then failure.
    static func classify(output: String, status: Int32) -> Result<BarrackAudit, Failure> {
        if status == 0, let audit = AibJSON.parse(output, as: BarrackAudit.self) { return .success(audit) }
        if status == 0 || output.contains("Unknown") || output.contains("Usage: aib barracks") { return .failure(.unsupported) }
        return .failure(.failed(AibJSON.lastLine(output).isEmpty ? "종료 코드 \(status)" : AibJSON.lastLine(output)))
    }

    /// The `sync` and `growthPolicy` routes as a terminal command: the dry
    /// run, then Enter to apply (MaintenanceScanner's pattern).
    static func paneCommand(_ route: BarrackAuditRoute) -> String? {
        switch route {
        case .sync: MaintenanceScanner.confirmThenApply("aib sync --dry-run .", "aib sync .")
        case .growthPolicy: MaintenanceScanner.confirmThenApply("aib sync --dry-run --growth-policy .", "aib sync --growth-policy .")
        default: nil
        }
    }
}
