import SwiftUI

/// Which session to continue with which agent (the History Continue menu, or
/// "이어받아 새로 시작" of a running one).
struct HandoffTarget: Identifiable, Equatable {
    let sessionID: String
    let client: String
    /// Set while its conversation is still open: aib's run of it.
    var runID: String?
    var isRunning: Bool { runID != nil }
    var id: String { sessionID + "|" + client }
    /// nil: a client the app no longer starts (Gemini).
    var agent: AgentClient? { AgentClient(rawValue: client).flatMap { AgentClient.agents.contains($0) ? $0 : nil } }
}

/// History › Continue (aib 1.7.0+): the previous session's summary and the
/// evidence aib picked from this barrack; the user keeps or drops each item,
/// may add a file, and the next agent starts from the written handoff file.
/// An older aib, or any failure, falls back to the old Continue.
struct HandoffSheet: View {
    let workspace: WorkspaceModel
    let target: HandoffTarget
    let barrack: String
    var runner: HandoffClient.Runner = HandoffClient.liveRunner
    @Environment(\.dismiss) private var dismiss

    enum Phase: Equatable {
        case loading, ready(HandoffPreview), unsupported, failed(String)
        /// For the Continue log (no preview content).
        var name: String {
            switch self {
            case .loading: "loading"
            case .ready: "ready"
            case .unsupported: "unsupported"
            case .failed: "failed"
            }
        }
    }
    @State private var phase = Phase.loading
    @State private var query = ""
    @State private var picked: Set<String> = []
    /// What the user turned on or off, by `Item.key`: a search nobody asked for
    /// (the record changed) must not hand over what they dropped.
    @State private var choices: [String: Bool] = [:]
    @State private var added: [String] = []
    @State private var addField = ""
    @State private var note: String?
    /// Why the last "시작" did not start, next to the buttons.
    @State private var problem: String?
    @State private var generation = 0
    @State private var starting = false
    /// Starts from the Agents bar's checkboxes; a change here is for this start only.
    @State private var options = LaunchOptions.saved()
    /// Set when the sheet closes: a write still in flight must not start an agent.
    @State private var closed = false
    /// The choice is logged once per sheet (experiment E1, docs/EXPERIMENTS.md).
    @State private var logged = false

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            Text("이어가기: \(target.client)").font(Tokens.Font.title)
            Text(target.sessionID).font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary).lineLimit(1)
            if target.isRunning {
                Text(HandoffTarget.runningNote).font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
            if let agent = target.agent {
                LaunchOptionsView(client: agent, approval: ApprovalCache.shared.approval(barrackPath: barrack), options: $options)
                    .disabled(starting)
            }
            if let problem {
                Text(problem).font(Tokens.Font.meta).foregroundStyle(Tokens.orange).fixedSize(horizontal: false, vertical: true)
            }
            footer
        }
        .padding(Tokens.Spacing.l)
        .frame(width: AppConstants.Handoff.sheetWidth, height: AppConstants.Handoff.sheetHeight)
        .task { await load(query: nil) }
        .onDisappear { closed = true; record(.cancel) }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            ProgressView("근거를 찾는 중…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .unsupported:
            fallback("이 기능은 aib \(HandoffClient.minimumAib) 이상이 필요합니다.")
        case let .failed(message):
            fallback("근거를 가져오지 못했습니다: \(message)")
        case let .ready(preview):
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
                    HandoffSummaryView(summary: preview.summary)
                    queryRow
                    evidence(preview)
                    addRow
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(starting)  // what is shown is what gets written
        }
    }

    private func fallback(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            Text(message).foregroundStyle(Tokens.textSecondary)
            Text("기존 방식은 이전 세션 파일 전체를 에이전트가 읽게 합니다.").font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
            if let note { Text(note).font(Tokens.Font.meta).foregroundStyle(Tokens.orange) }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var queryRow: some View {
        HStack {
            TextField("무엇을 이어서 하나요? (검색어)", text: $query).onSubmit { Task { await load(query: query) } }
            Button("재검색") { Task { await load(query: query) } }
        }
    }

    @ViewBuilder private func evidence(_ preview: HandoffPreview) -> some View {
        Text("관련 근거").font(Tokens.Font.bodyMedium)
        if preview.groups.isEmpty {
            Text("관련 근거를 찾지 못했습니다. 요약만 넘깁니다.").font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
        }
        ForEach(preview.groups) { group in
            VStack(alignment: .leading, spacing: 2) {
                Text("\(group.topic) — \(group.path)").font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary).lineLimit(1)
                ForEach(group.items) { item in itemRow(item) }
            }
        }
    }

    private func itemRow(_ item: HandoffPreview.Item) -> some View {
        Toggle(isOn: Binding(get: { picked.contains(item.id) },
                             set: { on in
                                 choices[item.key] = on
                                 if on { picked.insert(item.id) } else { picked.remove(item.id) }
                             })) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.dated(item)).font(Tokens.Font.body).lineLimit(3).help(item.text)
                Text("\(item.path):\(item.line)\(item.matched.isEmpty ? "" : " · 겹친 말: " + item.matched.joined(separator: ", "))")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary).lineLimit(1)
            }
        }
        .toggleStyle(.checkbox)
    }

    private var addRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                TextField("근거 직접 추가 (배럭 안 파일 경로)", text: $addField).onSubmit(addPath)
                Button("추가", action: addPath)
            }
            if let addProblem = note { Text(addProblem).font(Tokens.Font.meta).foregroundStyle(Tokens.orange) }
            ForEach(added, id: \.self) { path in
                HStack { Text(path).font(Tokens.Font.meta); Button("빼기") { added.removeAll { $0 == path } }.buttonStyle(.link) }
            }
        }
    }

    private var footer: some View {
        HStack {
            // Two files' sizes: beside a running conversation's size they would read as what is saved.
            if case let .ready(p) = phase, !target.isRunning {
                Text("현재 방식 약 \(kb(p.estimate.currentBytes)) → 인계(기본 선택) 약 \(kb(p.estimate.handoffBytes))")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            }
            Spacer()
            Button("취소") { record(.cancel); closed = true; dismiss() }.keyboardShortcut(.cancelAction)
            switch phase {
            case .ready:
                Button("기존 방식") { startLegacy() }.disabled(starting)
                    .help("근거 없이 이전 세션 파일 전체를 에이전트가 읽게 합니다")
                Button("시작") { Task { await start() } }.keyboardShortcut(.defaultAction).disabled(starting)
            case .unsupported, .failed: Button("기존 방식으로 이어가기") { startLegacy() }.keyboardShortcut(.defaultAction)
            case .loading: Button("시작") {}.disabled(true)
            }
        }
    }

    private func record(_ choice: HandoffLog.Choice) {
        guard !logged else { return }
        logged = true
        let line = HandoffLog.line(choice, phase: phase.name, target: target, app: HandoffLog.appVersion,
                                   aib: AibUpdate.shared.installed?.description)
        let barrack = barrack
        Task.detached(priority: .utility) { HandoffLog.append(line, barrack: barrack) }  // file work off the main actor
    }

    /// "[date] text" unless the text already starts with that date (aib's date_tag).
    static func dated(_ item: HandoffPreview.Item) -> String {
        item.date.isEmpty || item.text.hasPrefix("[" + item.date) ? item.text : "[\(item.date)] \(item.text)"
    }

    private func kb(_ bytes: Int) -> String { bytes < 1024 ? "\(bytes) B" : String(format: "%.1f KB", Double(bytes) / 1024) }

    private func addPath() {
        let path = addField.trimmingCharacters(in: .whitespaces)
        if let problem = HandoffClient.addProblem(path, barrack: barrack) { note = problem; return }
        if !added.contains(path) { added.append(path) }
        addField = ""
        note = nil
    }

    private func load(query: String?, keepsChoices: Bool = false) async {
        if !keepsChoices { choices = [:] }
        problem = nil
        generation += 1
        let mine = generation
        phase = .loading
        let result = await HandoffClient.preview(sessionID: target.sessionID, query: query, in: barrack, runner: runner)
        guard mine == generation else { return }  // a newer search replaced this one
        switch result {
        case let .success(preview):
            phase = .ready(preview)
            picked = preview.picks(choices)
            if query == nil { self.query = preview.query }
        case .failure(.unsupported): phase = .unsupported
        case .failure(.stale): phase = .failed("근거가 바뀌었습니다")
        case let .failure(.failed(message)): phase = .failed(message)
        }
    }

    private func start() async {
        guard case let .ready(preview) = phase, !starting, !closed, canStart() else { return }
        starting = true
        defer { starting = false }
        let mine = generation
        let shown = shownOptions  // as the checkboxes read at the click, not after the write
        let order = preview.groups.flatMap(\.items).map(\.id).filter { picked.contains($0) }
        let result = await HandoffClient.write(sessionID: target.sessionID, previewID: preview.previewID,
                                               picked: order, added: added, in: barrack, runner: runner)
        guard !closed, mine == generation else { return }  // cancelled, or the preview was replaced meanwhile
        switch result {
        case let .success(written):
            launch(.handoff, prompt: written.prompt, options: shown)
        case .failure(.stale):
            await load(query: query, keepsChoices: true)
            if case .ready = phase { problem = "세션 기록이나 근거가 바뀌어 다시 불러왔습니다. 확인하고 다시 시작하세요." }
        case .failure(.unsupported): phase = .unsupported
        case let .failure(.failed(message)): phase = .failed(message)
        }
    }

    private func startLegacy() {
        launch(.legacy, prompt: SessionRecords.continuePrompt(sessionID: target.sessionID), options: shownOptions)
    }

    /// The same start as New Agent: model profile, checkboxes, approval policy.
    /// (Before 2.12 Continue built its own command, without any of them.)
    private func launch(_ choice: HandoffLog.Choice, prompt: String, options: LaunchOptions) {
        guard canStart() else { return }
        record(choice)
        if let start = AgentStart.continuing(target, prompt: prompt, options: options, barrack: barrack) { _ = workspace.launch(start) }
        dismiss()
    }

    /// The agent starts in the selected barrack; the session is this one's.
    /// Asked before the write and again after it.
    private func canStart() -> Bool {
        problem = workspace.continueProblem(target, barrack: barrack)
        return problem == nil
    }

    /// A checkbox that is off because it cannot apply counts as off.
    private var shownOptions: LaunchOptions {
        options.allowed(approval: ApprovalCache.shared.approval(barrackPath: barrack), aib: AibUpdate.shared.installed)
    }
}

/// The previous session in the sheet.
struct HandoffSummaryView: View {
    let summary: HandoffPreview.Summary

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
            Text("이전 세션 요약").font(Tokens.Font.bodyMedium)
            if !summary.task.isEmpty { Text("Task: \(summary.task)").font(Tokens.Font.body).textSelection(.enabled) }
            ForEach(summary.rows) { row in
                Text(row.title).font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
                ForEach(Array(row.items.enumerated()), id: \.offset) { Text("· \($0.element)").font(Tokens.Font.meta).lineLimit(row.lineLimit).help($0.element) }
            }
            Text("이전 세션에서 받은 승인은 이번 세션의 승인이 아닙니다.").font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
        }
    }
}
