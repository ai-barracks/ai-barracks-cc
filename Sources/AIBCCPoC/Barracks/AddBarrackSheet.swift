import AppKit
import SwiftUI

/// "배럭 추가" (v1 System → create barrack; RFC v1.9 §8.2–8.4).
/// - A new folder: what the barrack is for, its done criteria, how much the
///   agent confirms before executing and Claude's auto memory, then
///   `aib init` with those choices. The preview is aib's own
///   (`aib init --dry-run --json`), so the app and the CLI make the same files.
/// - A folder that is already a barrack: registered only (`aib barracks
///   add`, no project file changes), with its purpose and approval and where
///   each comes from; syncing it is a separate, previewed step.
/// - aib older than 1.9.0: the 2.5 sheet (folder only, init + sync).
/// - Whatever runs `aib init`: init sets Claude Code's and Codex CLI's session
///   hooks (Codex's can be opted out of). With an aib up to 1.21.0, one
///   whose version was not read, or the older-aib init + sync (always), the
///   person first agrees that init may also change the global hooks of CLIs
///   other than those two.
struct AddBarrackSheet: View {
    let workspace: WorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State private var path = ""
    @State private var options = InitOptions()
    @State private var doneText = ""
    /// nil until read; `.some(nil)` = this aib has no `defaults` (older).
    @State private var defaults: AibDefaults??
    @State private var preview: AibPreview?
    @State private var previewing = false
    @State private var running = false
    @State private var error: String?
    @State private var result: BarrackAdmin.Outcome?
    @State private var added: BarrackAddResult?
    @State private var addFailure: BarrackAdmin.Failure?
    @State private var syncPreview: AibPreview?
    @State private var syncGrowth = false
    @State private var synced: BarrackAdmin.Outcome?
    /// aib's preview has `git` (1.13+): it takes `--no-git`.
    @State private var aibHasGit = false
    /// aib 1.13: check command candidates found in the folder (nil: this aib
    /// does not look, or no preview yet). Kept while options change.
    @State private var candidates: [BarrackAudit.Candidate]?
    /// aib 1.13: after making it, start Claude with the audit's request
    /// (the agent proposes Purpose, Done Criteria, check…; the person adopts).
    @State private var setupWithAgent = false
    /// What the folder can run, looked up before it can be added.
    @State private var check = FolderCheck()
    /// The aib the login shell runs (its absolute path, which init then
    /// runs, and its version), read when the sheet opens; nil until then or
    /// when it cannot be read for sure.
    @State private var initAib: BarrackAdmin.InitAib?
    /// The person agreed an older aib's init may change other CLIs' hooks.
    @State private var hookConsent = false

    /// `path`: already filled in (the screen gallery).
    init(workspace: WorkspaceModel, path: String = "") {
        self.workspace = workspace
        _path = State(initialValue: path)
    }

    private var trimmed: String { path.trimmingCharacters(in: .whitespaces) }
    private var expanded: String { AddBarrackRules.folder(path) }
    private var rules: AddBarrackRules { .init(running: running, check: check.state(for: expanded), hasDefaults: defaults != nil) }
    private var isExistingBarrack: Bool { !trimmed.isEmpty && FileManager.default.fileExists(atPath: expanded + "/agent.yaml") }
    private var isLegacyAib: Bool { defaults == .some(nil) }
    /// `aib init` runs from here: a new folder, or a barrack only an older
    /// aib can register (init + sync).
    private var runsInit: Bool { !trimmed.isEmpty && (!isExistingBarrack || addFailure?.isOldAib == true) }
    /// createLegacy runs: the shell's own (older) aib, not the verified one,
    /// so its consent never rests on the version read.
    private var runsLegacyInit: Bool {
        !trimmed.isEmpty && (isExistingBarrack ? addFailure?.isOldAib == true : isLegacyAib)
    }
    private var needsHookConsent: Bool {
        runsInit && (runsLegacyInit || AddBarrackRules.initNeedsHookConsent(aib: initAib?.version))
    }
    private var hookConsentMissing: Bool { needsHookConsent && !hookConsent }
    private var initAibLabel: String {
        if runsLegacyInit { return "이전 방식 init + sync" }
        guard let initAib else { return "버전 확인 안 됨" }
        return "v" + initAib.version.description
    }
    private var currentOptions: InitOptions {
        var next = options
        next.done = doneText.components(separatedBy: .newlines)
        return next
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            Text("배럭 추가").font(.headline)
            folderField
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
                    folderCheck
                    if trimmed.isEmpty {
                        Text("새 폴더를 고르면 배럭을 만들고, 이미 배럭인 폴더(agent.yaml 있음)를 고르면 목록에만 등록합니다.")
                            .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
                    } else if isExistingBarrack {
                        existingSection
                    } else if isLegacyAib {
                        legacySection
                    } else {
                        newSection
                    }
                    if needsHookConsent && result?.ok != true { hookConsentToggle }
                    if let error {
                        Text(error).font(Tokens.Font.meta).foregroundStyle(Tokens.red).textSelection(.enabled)
                    }
                    if let result { outputBox(result.output.isEmpty ? (result.ok ? "완료" : "실패") : result.output, ok: result.ok) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 460)
            buttons
        }
        .padding(Tokens.Spacing.l)
        .frame(width: 600)
        .task {
            let read = await AibSetup.defaults()
            defaults = .some(read)
            if let read {
                options.approval = read.approval
                options.claudeMemory = read.claudeMemory
            }
        }
        // Read now, not the app's last check: the aib init will run, its
        // path and version from one shell (not the first version anywhere
        // in the login shell's output).
        .task { initAib = await BarrackAdmin.initAib() }
        .onChange(of: path) { resetResults() }
        // An existing folder typed or chosen: aib's preview once it settles, so
        // the check command candidates and the Git line show without a click
        // (a path still being typed does not flash a preview error).
        .task(id: expanded) {
            var isFolder: ObjCBool = false
            guard !trimmed.isEmpty, !isExistingBarrack, !isLegacyAib, defaults != nil,
                  FileManager.default.fileExists(atPath: expanded, isDirectory: &isFolder), isFolder.boolValue else { return }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, preview == nil, !previewing else { return }
            await loadPreview()
        }
        .task(id: expanded) { await check.run(trimmed.isEmpty ? "" : expanded) }
        .onChange(of: options) { preview = nil }
        .onChange(of: doneText) { preview = nil }
    }

    private var folderField: some View {
        HStack {
            TextField("폴더 경로", text: $path, prompt: Text("~/Develop/my_barrack")).textFieldStyle(.roundedBorder).monospaced()
            Button("폴더 선택…", action: choose)
        }
        .disabled(!rules.canChooseFolder)
    }

    /// It tells; only the look itself holds the adding, never what it finds.
    @ViewBuilder
    private var folderCheck: some View {
        if !trimmed.isEmpty {
            switch check.state(for: expanded) {
            case .looking:
                HStack(spacing: Tokens.Spacing.s) {
                    ProgressView().controlSize(.small)
                    Text("이 폴더에서 실행될 수 있는 것을 확인하는 중…")
                }
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            case let .found(found):
                if !found.isEmpty { BarrackCommandsBox(found: found) }
            case .unread:
                Text("이 폴더에서 실행될 수 있는 것을 확인하지 못했습니다(제때 끝나지 않음). 받아 온 폴더라면 추가하기 전에 파일을 열어 보세요.")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.orange)
            }
        }
    }

    // MARK: - New barrack

    private var newSection: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            field("이 배럭은 무슨 일을 하나요?", hint: "SOUL.md Purpose와 agent.yaml description(배럭 고르기)에 들어갑니다") {
                TextField("", text: $options.purpose, prompt: Text("예: 사내 데이터 파이프라인 운영과 장애 분석")).textFieldStyle(.roundedBorder)
            }
            field("완료 기준", hint: "한 줄에 하나 · SOUL.md Done Criteria(모든 작업의 일반 기준). 비우면 기본 2개 — 실제로 동작하는지 확인, 확인 못 한 부분은 숨기지 않음") {
                TextEditor(text: $doneText).font(Tokens.Font.body).frame(height: 54)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Tokens.line))
            }
            field("실행 전 승인", hint: nil) {
                Picker("", selection: $options.approval) {
                    ForEach(Approval.allCases) { approval in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(approval.label)
                            Text(approval.detail).font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
                        }
                        .tag(approval)
                    }
                }
                .pickerStyle(.radioGroup).labelsHidden()
                if options.approval == .all {
                    Text("Claude: plan mode로 시작합니다(배럭 .claude/settings.json과 aib start). Codex: 안내만 가능 — 기본으로 켜는 공식 설정이 없습니다.")
                        .font(Tokens.Font.meta).foregroundStyle(Tokens.orange)
                }
            }
            field("Claude 자동 메모리", hint: "Claude가 기억을 이 Mac에만 따로 쌓으면 교정이 RULES.md로 가지 않고 Codex는 보지 못합니다") {
                Picker("", selection: $options.claudeMemory) {
                    Text("유지").tag("keep")
                    Text("이 배럭에서 끄기").tag("off")
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 220)
            }
            if let candidates {
                field("확인 명령", hint: "이 배럭의 작업이 맞는지 보는 명령(agent.yaml check). 세션 시작 때 알리고, 에이전트는 끝낼 때 그 결과를 Check에 적습니다. 비워 두면 나중에 agent.yaml에서") {
                    HStack {
                        TextField("", text: $options.check, prompt: Text(candidates.first.map { "예: \($0.command)" } ?? "예: tests/run.sh"))
                            .textFieldStyle(.roundedBorder).monospaced()
                        if !candidates.isEmpty {
                            Menu("폴더에서 찾은 후보") {
                                ForEach(candidates) { candidate in
                                    Button("\(candidate.command)  (\(candidate.source))") { options.check = candidate.command }
                                }
                            }
                            .fixedSize()
                        }
                    }
                }
                Toggle("만든 뒤 Claude와 함께 빈 곳 채우기 — 폴더를 읽고 목적·완료 기준·확인 명령 안을 냅니다(고른 것만 반영)", isOn: $setupWithAgent)
                    .toggleStyle(.checkbox).font(Tokens.Font.meta)
            }
            if aibHasGit {
                field("Git", hint: "어느 저장소에도 속하지 않은 폴더면 git init을 합니다(커밋 없음). 저장소 안의 폴더면 그 저장소를 그대로 씁니다") {
                    Toggle("Git 저장소로 시작", isOn: $options.git).toggleStyle(.checkbox)
                }
            }
            Text("같은 취지의 교정이 두 세션에서 나오면 규칙 후보로 올라옵니다 — Rules 화면에서 채택하거나 기각합니다.")
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
            if let preview {
                GroupBox { AibPreviewView(preview: preview).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
    }

    // MARK: - Existing barrack

    private var existingSection: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            Text("이미 배럭인 폴더입니다(agent.yaml 있음). 목록에만 등록하고 프로젝트 파일은 바꾸지 않습니다.")
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            if let added {
                GroupBox {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(added.registered ? "목록에 등록됨 · 바뀐 프로젝트 파일 \(added.filesChanged)개" : "임시 폴더라 등록하지 않았습니다",
                              systemImage: added.registered ? "checkmark.circle" : "exclamationmark.triangle")
                            .foregroundStyle(added.registered ? Tokens.green : Tokens.orange)
                        sourced("목적", added.purpose.value ?? "(SOUL.md에 없음)", added.purpose.source)
                        sourced("실행 전 승인", added.approval.value.label,
                                added.approval.source == "agent.yaml" ? "agent.yaml" : "기본값 — agent.yaml에 approval 없음")
                        if !added.aibVersion.isEmpty { sourced("aib_version", added.aibVersion, "agent.yaml") }
                        if added.growthPolicy == "legacy" {
                            Text("GROWTH.md 교정 정책이 옛 문구입니다 — 아래 동기화 차이에서 바꿀 수 있습니다(선택).")
                                .foregroundStyle(Tokens.orange)
                        }
                        Text("개인 기본값은 가져오지 않습니다 — 이 배럭의 설정이 그대로 쓰입니다.").foregroundStyle(Tokens.textTertiary)
                    }
                    .font(Tokens.Font.meta).frame(maxWidth: .infinity, alignment: .leading)
                }
                syncSection(barrack: added.path)
            } else if let addFailure {
                Text(addFailure.message).font(Tokens.Font.meta).foregroundStyle(Tokens.red)
                if addFailure.isOldAib {
                    Text("이전 방식(aib init + sync)으로 등록할 수 있습니다 — 없는 파일을 만들고 템플릿을 맞춥니다.")
                        .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
                }
            }
        }
    }

    /// The barrack's sync differences, reviewed before anything changes (§8.4).
    @ViewBuilder
    private func syncSection(barrack: String) -> some View {
        HStack {
            Button(previewing ? "확인 중…" : "동기화 차이 보기") { Task { await loadSyncPreview(barrack) } }
                .disabled(previewing || running)
            Toggle("교정 정책 업데이트(GROWTH.md)", isOn: $syncGrowth)
                .toggleStyle(.checkbox)
                .disabled(syncPreview.map { !$0.growthPolicy.updateAvailable } ?? true)
                .onChange(of: syncGrowth) { Task { await loadSyncPreview(barrack) } }
                .help("GROWTH.md는 사용자 파일이라 sync가 스스로 바꾸지 않습니다. 고르면 교정 두 줄만 1.9.0 문구로 바꿉니다.")
        }
        .controlSize(.small)
        if let syncPreview {
            GroupBox { AibPreviewView(preview: syncPreview, showsAgentView: false).frame(maxWidth: .infinity, alignment: .leading) }
            if !syncPreview.changes.isEmpty && synced == nil {
                Button(running ? "적용 중…" : "이대로 동기화") { Task { await applySync(barrack) } }
                    .controlSize(.small).disabled(running)
            }
        }
        if let synced { outputBox(synced.output.isEmpty ? (synced.ok ? "완료" : "실패") : synced.output, ok: synced.ok) }
    }

    // MARK: - aib older than 1.9.0

    private var legacySection: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            Text("aib init·sync가 이 폴더에 없는 파일을 만듭니다(있는 파일은 건너뜀): \(BarrackAdmin.scaffold)")
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            Text("aib \(AibSetup.minimumAib) 이상이면 목적·완료 기준·실행 전 승인을 정하고 미리 볼 수 있습니다.")
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
        }
    }

    // MARK: - aib up to 1.21.0

    /// Init stays locked until this is checked (unsure of the version = ask).
    private var hookConsentToggle: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle("알고 진행합니다: 구버전 aib(" + initAibLabel + ")의 aib init은 Claude Code·Codex CLI 외에 다른 CLI의 전역 hook 설정도 바꿀 수 있습니다",
                   isOn: $hookConsent)
                .toggleStyle(.checkbox).font(Tokens.Font.meta).foregroundStyle(Tokens.orange)
            Text("aib " + AddBarrackRules.lastInitWithOtherHooks + "보다 새 버전이면 Claude Code·Codex CLI 설정만 바꿉니다(aib update).")
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
        }
    }

    // MARK: - Buttons

    private var buttons: some View {
        HStack {
            Text("aib init은 Claude Code(~/.claude/settings.json)와 Codex CLI(~/.codex/hooks.json, 끌 수 있음)의 세션 hook 설정도 확인해 없으면 추가합니다.")
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary).lineLimit(3)
                .opacity(runsInit ? 1 : 0)
            Spacer()
            let finished = result?.ok == true || added != nil
            Button(finished ? "닫기" : "취소") { dismiss() }.keyboardShortcut(.cancelAction)
            if !finished && !trimmed.isEmpty {
                if isExistingBarrack {
                    if addFailure?.isOldAib == true {
                        Button(running ? "등록 중…" : "aib init + sync 실행", action: createLegacy).disabled(!rules.canRegister || hookConsentMissing)
                    } else {
                        Button(running ? "등록 중…" : "목록에 등록", action: register).disabled(!rules.canRegister).keyboardShortcut(.defaultAction)
                    }
                } else if isLegacyAib {
                    Button(running ? "만드는 중…" : "aib init + sync 실행", action: createLegacy)
                        .disabled(!rules.canRegister || hookConsentMissing).keyboardShortcut(.defaultAction)
                } else {
                    Button(previewing ? "미리보는 중…" : "미리보기") { Task { await loadPreview() } }
                        .disabled(previewing || running || defaults == nil)
                    Button(running ? "만드는 중…" : "배럭 만들기", action: create)
                        .disabled(!rules.canCreate || hookConsentMissing).keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    // MARK: - Actions

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "선택"
        if panel.runModal() == .OK, let url = panel.url { path = url.path }
    }

    private func resetResults() {
        preview = nil
        candidates = nil
        error = nil
        result = nil
        added = nil
        addFailure = nil
        syncPreview = nil
        syncGrowth = false
        synced = nil
        hookConsent = false
    }

    private func loadPreview() async {
        previewing = true
        defer { previewing = false }
        let target = expanded
        let outcome = await AibSetup.preview(path: target, options: currentOptions)
        guard target == expanded else { return }  // the folder changed meanwhile
        switch outcome {
        case let .success(next):
            preview = next; error = nil
            if next.git != nil { aibHasGit = true }
            if let detected = next.detected { candidates = detected.checkCandidates }
        case let .failure(failure): error = "미리보기 실패: \(failure.message)"
        }
    }

    private func create() {
        guard !hookConsentMissing else { return }
        running = true
        let target = expanded
        let chosen = currentOptions
        let withAgent = setupWithAgent && candidates != nil
        let verified = initAib?.path
        Task {
            let outcome = await BarrackAdmin.create(at: target, options: chosen, aib: verified)
            result = outcome
            if outcome.ok { workspace.registryChanged(select: target) }
            if outcome.ok, withAgent { await startSetupAgent(target) }
            running = false
        }
    }

    /// The new barrack's gaps as one request to Claude (the same request the
    /// Barrack screen's 템플릿 점검 gives): it proposes, the person adopts.
    private func startSetupAgent(_ target: String) async {
        guard case let .success(audit) = await BarrackAuditClient.run(in: target), let request = audit.request else { return }
        guard let selected = workspace.selectedBarrack,
              URL(fileURLWithPath: selected.path).standardizedFileURL.path == URL(fileURLWithPath: target).standardizedFileURL.path
        else { return }
        if workspace.launchAgent(.claude, skipPermissions: false, task: request) != nil {
            workspace.destination = .sessions
            dismiss()
        }
    }

    private func createLegacy() {
        guard !hookConsentMissing else { return }
        running = true
        let target = expanded
        Task {
            let outcome = await BarrackAdmin.create(at: target)
            result = outcome
            running = false
            if outcome.ok { workspace.registryChanged(select: target) }
        }
    }

    private func register() {
        running = true
        let target = expanded
        Task {
            switch await BarrackAdmin.register(target) {
            case let .success(done):
                added = done
                if done.registered { workspace.registryChanged(select: done.path) }
            case let .failure(failure):
                addFailure = failure
            }
            running = false
        }
    }

    private func loadSyncPreview(_ barrack: String) async {
        previewing = true
        defer { previewing = false }
        switch await AibSetup.syncPreview(barrack: barrack, growthPolicy: syncGrowth) {
        case let .success(next): syncPreview = next; error = nil
        case let .failure(failure): error = "동기화 미리보기 실패: \(failure.message)"
        }
    }

    private func applySync(_ barrack: String) async {
        running = true
        synced = await BarrackAdmin.sync(barrack, growthPolicy: syncGrowth)
        running = false
        workspace.registryChanged()
    }

    // MARK: - Parts

    private func field<Content: View>(_ title: String, hint: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Tokens.Font.bodyMedium)
            content()
            if let hint { Text(hint).font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary) }
        }
    }

    private func sourced(_ label: String, _ value: String, _ source: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Tokens.textSecondary).frame(width: 84, alignment: .leading)
            Text(value).lineLimit(2)
            if let source { Text("· \(source)").foregroundStyle(Tokens.textTertiary) }
        }
    }

    private func outputBox(_ text: String, ok: Bool) -> some View {
        ScrollView {
            Text(text).font(.system(size: 11).monospaced()).foregroundStyle(ok ? Tokens.textSecondary : Tokens.red)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 140)
    }
}
