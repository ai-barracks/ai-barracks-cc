import SwiftUI

/// agent.yaml as a form (v1 YamlFormEditor): basic info, models, the
/// approval policy (aib 1.9.0) and the check command (aib 1.13) are editable; aib_version is read-only (aib
/// sync owns it) and the other top-level blocks are listed as preserved,
/// editable only as raw text.
struct AgentYamlEditorView: View {
    let original: String
    let onSave: (@escaping StructuredPatch) -> Void
    let onCancel: () -> Void
    @State private var config: AgentConfig
    @State private var error: String?
    private let blocked: [String]
    private let otherKeys: [String]
    /// No `approval:` key yet (agent.yaml from before aib 1.9.0; sync adds it).
    private let approvalMissing: Bool
    /// No `check:` key yet (before aib 1.13; sync adds an empty one).
    private let checkMissing: Bool

    init(original: String, onSave: @escaping (@escaping StructuredPatch) -> Void, onCancel: @escaping () -> Void) {
        self.original = original
        self.onSave = onSave
        self.onCancel = onCancel
        _config = State(initialValue: AgentYamlDocument.parse(original))
        let failures = AgentYamlDocument.blocked(original)
        let missing = failures.contains { $0.field == .approval && $0.reason == .keyNotFound }
        let noCheck = failures.contains { $0.field == .check && $0.reason == .keyNotFound }
        approvalMissing = missing
        checkMissing = noCheck
        blocked = failures.filter { !(missing && $0.field == .approval) && !(noCheck && $0.field == .check) }.map(\.field.rawValue)
        otherKeys = AgentYamlDocument.otherKeys(original)
    }

    var body: some View {
        StructuredEditorFrame(blocked: blocked, error: error, onCancel: onCancel, onSave: save) {
            Section("기본 정보") {
                TextField("name", text: $config.name)
                TextField("version", text: $config.version).monospaced()
                TextField("description", text: $config.description, axis: .vertical).lineLimit(1...4)
            }
            Section("모델") {
                TextField("primary", text: $config.primaryModel).monospaced()
            }
            if approvalMissing {
                Section("실행 전 승인 (approval)") {
                    Text("이 agent.yaml에는 approval이 없어 '위험한 작업만'으로 동작합니다 — aib sync(aib 1.9.0 이상)가 키를 추가하면 여기서 바꿀 수 있습니다.")
                        .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                }
            } else if !blocked.contains(AgentYamlDocument.Field.approval.rawValue) {
                Section {
                    Picker("실행 전 승인", selection: Binding(get: { Approval.parse(yaml: "approval: \(config.approval)") },
                                                         set: { config.approval = $0.rawValue })) {
                        ForEach(Approval.allCases) { Text($0.label).tag($0) }
                    }
                } header: {
                    Text("실행 전 승인 (approval)")
                } footer: {
                    Text("모든 실행 요청: 앱이 Claude를 plan mode로 띄우고 권한 확인 건너뛰기를 막습니다. Codex는 안내만 가능합니다. Claude를 터미널에서 직접 띄울 때의 기본값은 .claude/settings.json(permissions.defaultMode)에 따로 있습니다.")
                        .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                }
            }
            if checkMissing {
                Section("확인 명령 (check)") {
                    Text("이 agent.yaml에는 check가 없습니다 — aib sync(aib 1.13 이상)가 빈 키를 추가하면 여기서 적을 수 있습니다.")
                        .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                }
            } else if !blocked.contains(AgentYamlDocument.Field.check.rawValue) {
                Section {
                    TextField("예: tests/run.sh, npm test", text: $config.check).monospaced()
                } header: {
                    Text("확인 명령 (check)")
                } footer: {
                    Text("이 배럭의 작업이 맞는지 보는 명령입니다. 세션 시작 때 [AIB CHECK]로 알리고, 에이전트는 끝낼 때 그 결과를 Check에 적습니다. 폴더에서 찾은 후보는 Barrack 화면의 '템플릿 점검'에 나옵니다.")
                        .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                }
            }
            BulletListSection(title: "fallback", placeholder: "모델", items: $config.fallbackModels)
            Section {
                LabeledContent("aib_version", value: config.aibVersion.isEmpty ? "—" : config.aibVersion).monospaced()
                if !otherKeys.isEmpty {
                    LabeledContent("그 밖의 키", value: otherKeys.joined(separator: ", "))
                }
            } header: {
                Text("읽기 전용")
            } footer: {
                Text("aib_version은 aib sync가 관리합니다. 그 밖의 키는 저장해도 그대로 보존되며 원문 편집으로만 바꿀 수 있습니다.")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
            }
        }
    }

    private func save() {
        let line = { (text: String) in StructuredEditing.singleLine(text).trimmingCharacters(in: .whitespaces) }
        var next = config
        next.name = line(config.name)
        next.version = line(config.version)
        next.description = line(config.description)
        next.primaryModel = line(config.primaryModel)
        next.check = line(config.check)
        next.fallbackModels = StructuredEditing.cleaned(config.fallbackModels).map(line)
        let patch = StructuredEditing.patch(original: original, mine: next, parse: AgentYamlDocument.parse, merge: AgentYamlDocument.merge) { raw, data in
            AgentYamlDocument.patch(raw, to: data).mapError { StructuredEditing.ambiguous($0.field.rawValue, $0.reason) }
        }
        submit(patch)
    }

    /// Checks the patch on the text the form was opened on, then hands it
    /// to the document view (which owns the conflict check).
    private func submit(_ patch: @escaping StructuredPatch) {
        if case let .failure(failure) = patch(original) {
            error = failure.message
            return
        }
        error = nil
        onSave(patch)
    }
}
