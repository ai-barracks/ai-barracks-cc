import SwiftUI

/// "기록" destination (v1 Sessions tab parity): every session record of
/// the barrack, filters, a structured detail with the seal check, and
/// Continue / Monitor running in terminal panes.
struct SessionHistoryView: View {
    let workspace: WorkspaceModel
    let barrack: Barrack
    var changes = 0
    @State private var records: [SessionRecord] = []
    /// aib 1.12 cross-check answers, by session ID (read with the records).
    @State private var crossChecks: [String: CrossCheck] = [:]
    /// aib 1.14 `aib check run` records, by session.
    @State private var checkRuns: [String: CheckRun] = [:]
    @State private var status = StatusFilter.all
    @State private var client = "all"
    @State private var query = ""
    /// v1 hid empty sessions by default (Codex parity audit P09).
    @AppStorage(AppConstants.History.hideEmptyKey) private var hideEmpty = true
    @State private var selection: SessionRecord.ID?
    @State private var detail: SessionDetail?
    /// Shown because nothing was picked (newest first); not "opened".
    @State private var autoSelected: SessionRecord.ID?

    enum StatusFilter: String, CaseIterable, Identifiable {
        case all, active, completed, interrupted
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: "전체"
            case .active: "진행 중"
            case .completed: "완료"
            case .interrupted: "중단"
            }
        }
    }

    var body: some View {
        ListDetailSplit(widthKey: AppConstants.Documents.historyListKey, defaultWidth: AppConstants.Documents.historyListWidth) {
            VStack(spacing: 0) {
                filters
                List(filtered, selection: $selection) { record in
                    SessionRow(record: record, live: live(for: record), snippet: Self.snippet(record, query: query),
                               terms: TextSearch.words(query), cross: crossChecks[record.id], run: checkRuns[record.id]).tag(record.id)
                }
                Text("\(filtered.count) / \(records.count)").font(Tokens.Font.meta)
                    .foregroundStyle(Tokens.textTertiary).padding(6)
            }
        } detail: {
            if let detail {
                SessionDetailView(detail: detail, workspace: workspace, barrack: barrack.path, live: live(for: detail.record),
                                  terms: TextSearch.words(query), cross: crossChecks[detail.record.id], run: checkRuns[detail.record.id],
                                  onCrossCheck: { reload() })
                    .id(detail.record.id)
            } else {
                ContentUnavailableView(filtered.isEmpty ? "표시할 세션이 없습니다" : "세션을 선택하세요", systemImage: "clock.arrow.circlepath")
            }
        }
        .background(Tokens.work)
        .task(id: barrack.id) {
            reload()
            takePending()
            selectNewestIfNone()
            // The same id may be selected in both barracks: no change to see.
            readDetail()
            noteViewed()
        }
        .onChange(of: filtered.map(\.id)) { selectNewestIfNone() }
        .onChange(of: workspace.pendingSessionID) { takePending() }
        .onChange(of: workspace.liveness.sessions) { reload() }
        .onChange(of: changes) {
            reload()
            readDetail()
        }
        .onChange(of: selection) {
            readDetail()
            // Once left, the row shown by itself is one like the others.
            let isPicked = selection != autoSelected
            if isPicked { autoSelected = nil }
            noteViewed()
            // Only a session the user opened counts as seen.
            if isPicked { acknowledgeIfDone() }
        }
    }

    /// The segmented bar when the list is wide enough for it; menus when
    /// the list is at its narrowest (a minimum window with Outputs open:
    /// the bar ran over the detail, 2026-11-12 walk-through).
    private var filters: some View {
        VStack(spacing: Tokens.Spacing.s) {
            TextField("세션 검색 (작업·ID·기록 내용)", text: $query)
                .textFieldStyle(.roundedBorder)
                .help("공백으로 나눈 단어가 모두 들어 있는 세션만 보여 줍니다(대소문자 무시)")
            pickers
        }
        .padding(Tokens.Spacing.s)
    }

    private var pickers: some View {
        ViewThatFits(in: .horizontal) {
            VStack(spacing: Tokens.Spacing.s) {
                Picker("", selection: $status) { ForEach(StatusFilter.allCases) { Text($0.label).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                HStack {
                    clientPicker
                    hideEmptyToggle("빈 세션 숨기기").fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
                Picker("상태", selection: $status) { ForEach(StatusFilter.allCases) { Text($0.label).tag($0) } }
                    .labelsHidden()
                clientPicker
                hideEmptyToggle("빈 세션 숨김")
            }
        }
    }

    private var clientPicker: some View {
        Picker("클라이언트", selection: $client) {
            Text("모든 클라이언트").tag("all")
            ForEach(Array(Set(records.map(\.client))).sorted(), id: \.self) { Text($0).tag($0) }
        }
        .labelsHidden()
    }

    private func hideEmptyToggle(_ label: String) -> some View {
        Toggle(label, isOn: $hideEmpty)
            .toggleStyle(.checkbox)
            .font(Tokens.Font.meta)
            .lineLimit(1)
            .help("진행 중이 아니고 작업 내용이 없거나 (pending)인 세션을 숨깁니다")
    }

    private var filtered: [SessionRecord] {
        Self.filter(records, status: status, client: client, hideEmpty: hideEmpty, query: query)
    }

    static func filter(_ records: [SessionRecord], status: StatusFilter, client: String, hideEmpty: Bool,
                       query: String = "") -> [SessionRecord] {
        let terms = words(query)
        return records.filter {
            (status == .all || $0.state == status.rawValue) && (client == "all" || $0.client == client)
                && !(hideEmpty && $0.isEmpty) && matches($0, terms)
        }
    }

    static func words(_ query: String) -> [String] { TextSearch.words(query) }

    /// Every word somewhere in the task, id, client or record body.
    static func matches(_ record: SessionRecord, _ terms: [String]) -> Bool {
        TextSearch.matchesAll(terms, in: [record.task, record.id, record.client, record.text])
    }

    /// The record line a search word was found on when the task does not
    /// show it (header fields and comments skipped), cut to start near it.
    static func snippet(_ record: SessionRecord, query: String) -> String? {
        TextSearch.snippet(in: record.text, terms: TextSearch.hidden(words(query), visible: [record.task]),
                           lead: AppConstants.History.snippetLead,
                           skip: { $0.hasPrefix("<!--") || $0.hasPrefix("- **") || $0.hasPrefix("#") },
                           strip: { $0.hasPrefix("- ") ? String($0.dropFirst(2)) : $0 })
    }

    /// Running here: aib's live record for it is from a process that lives.
    static func running(_ record: SessionRecord, live: LiveSession?) -> Bool {
        record.state == "active" && live.map { $0.pidState != .dead } == true
    }

    /// Finished, or `active` with no process here (a restart or a crash
    /// ended it before SessionEnd could write the end, 2026-12-02).
    static func continuable(_ record: SessionRecord, live: LiveSession?) -> Bool {
        record.canContinue || (record.state == "active" && !running(record, live: live))
    }

    private func live(for record: SessionRecord) -> LiveSession? {
        workspace.liveness.sessions(of: barrack.id).first { $0.id == record.id }
    }

    /// With nothing picked (or the pick filtered out), the newest session
    /// fills the detail instead of an empty, narrow screen (2026-11-09
    /// feedback); it is not acknowledged as seen.
    private func selectNewestIfNone() {
        guard selection == nil || !filtered.contains(where: { $0.id == selection }) else { return }
        autoSelected = filtered.first?.id
        selection = autoSelected
    }

    private func takePending() {
        guard let wanted = workspace.pendingSessionID, records.contains(where: { $0.id == wanted }) else { return }
        workspace.pendingSessionID = nil
        status = .all
        client = "all"
        query = ""
        // A session asked for by name is shown even if it is empty.
        if records.first(where: { $0.id == wanted })?.isEmpty == true { hideEmpty = false }
        if autoSelected == wanted { autoSelected = nil }
        selection = wanted
        noteViewed()
    }

    private func readDetail() {
        detail = selection.flatMap { SessionRecords.detail(barrackPath: barrack.path, id: $0) }
    }

    /// Tells the model which record the user looks at: one that was picked,
    /// not the newest one shown for want of a pick. One asked for that has no
    /// record in the list stays as the model has it.
    private func noteViewed() {
        if let picked = selection, picked != autoSelected {
            workspace.viewedRecord = SessionKey(barrackID: barrack.id, sessionID: picked)
        } else if workspace.pendingSessionID == nil {
            workspace.viewedRecord = nil
        }
    }

    private func reload() {
        records = SessionRecords.list(barrackPath: barrack.path)
        crossChecks = CrossCheck.readAll(barrackPath: barrack.path)
        checkRuns = CheckRun.readAll(barrackPath: barrack.path)
    }

    /// v1: opening a `done` card acknowledges its run (never a blocked one).
    private func acknowledgeIfDone() {
        guard let id = selection, let session = workspace.liveness.sessions(of: barrack.id).first(where: { $0.id == id }),
              session.state == .done
        else { return }
        LivenessAck.write(barrackPath: barrack.path, sessionID: session.id, runID: session.runID)
        workspace.liveness.refresh()
    }
}

private struct SessionRow: View {
    let record: SessionRecord
    let live: LiveSession?
    let snippet: String?
    let terms: [String]
    var cross: CrossCheck? = nil
    var run: CheckRun? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.s) {
            LivenessBeacon(state: live?.state ?? (record.state == "active" ? .working : .idle))
            VStack(alignment: .leading, spacing: 2) {
                Text(record.task.isEmpty || record.task == "(pending)" ? record.id : record.task)
                    .font(Tokens.Font.body).lineLimit(2)
                Text("\(record.client) · \(record.started) · \(record.status)")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary).lineLimit(1)
                DoneCheckChips(check: DoneCheck.read(record.text), ended: record.state != "active", cross: cross,
                               crossStale: cross?.isStale(recordText: record.text, run: run) ?? false, run: run)
                if let snippet {
                    Text(Highlight.attributed(snippet, terms: terms, find: "", current: nil))
                        .font(Tokens.Font.meta).foregroundStyle(Tokens.teal).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct SessionDetailView: View {
    let detail: SessionDetail
    let workspace: WorkspaceModel
    let barrack: String
    let live: LiveSession?
    /// The list-search words, painted in the record (FD-01).
    let terms: [String]
    /// History's cross-check answer for this session: one source, so an
    /// `aib verify` run from a terminal shows here as it does in the list.
    var cross: CrossCheck? = nil
    /// aib 1.14: the check command aib ran for this session.
    var run: CheckRun? = nil
    /// A cross-check or a check run finished (History re-reads the records).
    var onCrossCheck: () -> Void = {}
    @State private var showRaw = false
    @State private var handoff: HandoffTarget?
    @State private var find = FindState()
    /// Word places the rendered record shows ("원문"); nil until it reported.
    @State private var rawTermCount: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(Tokens.Spacing.l)
            if detail.seal == .modified || detail.seal == .invalid { sealBanner }
            Divider()
            FindStrip(state: $find, terms: terms, termCount: showRaw ? rawTermCount : wordPlaces,
                      elsewhere: showRaw ? "작업·ID·클라이언트" : "작업·ID·Retries 등 이 보기에 없는 칸('원문'에서 확인)")
                .padding(.top, find.isPresented || !terms.isEmpty ? Tokens.Spacing.s : 0)
            if showRaw {
                MarkdownWebView(source: detail.raw, documentURL: URL(string: "aib-session:\(detail.record.id)"),
                                revision: detail.raw.hashValue, onRendererFailure: { _ in },
                                marks: find.marks(terms: terms), onMarks: { find.update(count: $0.count); rawTermCount = $0.terms })
            } else {
                sections
            }
        }
        .onChange(of: showRaw) {
            // The other view opens at its top too (no scroll until Return or ⌘G).
            find.restart(reveal: false)
            rawTermCount = nil
        }
        .sheet(item: $handoff) { target in HandoffSheet(workspace: workspace, target: target, barrack: barrack) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            // One line each (full text on hover): text that wrapped as the
            // pane narrowed raised the window's minimum height in a loop
            // until AppKit aborted (UX-02).
            let title = detail.record.task.isEmpty ? detail.record.id : detail.record.task
            Text(Highlight.attributed(title, terms: terms, find: "", current: nil)).font(Tokens.Font.title).lineLimit(1).truncationMode(.tail).help(title)
            Text("\(detail.record.client) · \(detail.record.started) → \(detail.record.ended) · \(detail.record.status)")
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary).lineLimit(1)
            let check = DoneCheck.read(detail.raw)
            if !check.isEmpty {
                HStack(spacing: Tokens.Spacing.s) {
                    DoneCheckChips(check: check, ended: detail.record.state != "active", run: run)
                    let summary = [check.done.map { "완료 기준: \($0)" }, check.method.map { "확인: \($0)" }]
                        .compactMap { $0 }.joined(separator: " · ")
                    Text(summary).font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
                        .lineLimit(1).truncationMode(.tail).help(summary)
                }
                CrossCheckControl(barrack: barrack, sessionID: detail.record.id, check: check,
                                  ended: detail.record.state != "active", answer: cross,
                                  stale: cross?.isStale(recordText: detail.raw, run: run) ?? false, onChange: onCrossCheck)
            }
            CheckRunControl(barrack: barrack, sessionID: detail.record.id, check: check,
                            ended: detail.record.state != "active", run: run, onChange: onCrossCheck)
            if !detail.record.continues.isEmpty && detail.record.continues != "(없음)" {
                Label("이어받음: \(detail.record.continues)", systemImage: "arrow.turn.down.right")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.teal).lineLimit(1)
            }
            if let live, live.pidState != .dead, let owner = workspace.barracks.first(where: { $0.path == barrack }) {
                SessionPlaceRow(workspace: workspace, live: live, barrack: owner)
            }
            if let next = workspace.barracks.first(where: { $0.path == barrack }).flatMap({ workspace.liveness.moved[$0.id]?[detail.record.id] }) {
                HStack(spacing: Tokens.Spacing.s) {
                    Label("이 세션을 하던 Claude 창은 지금 다른 세션을 하고 있습니다", systemImage: "arrow.turn.up.right")
                        .foregroundStyle(Tokens.teal).help("\(next)\n대화가 압축되거나 새로 시작되면 같은 창에서 새 세션 ID가 생깁니다")
                    Button("그 세션 보기") { workspace.openSessionRecord(next) }.controlSize(.small)
                }
                .font(Tokens.Font.meta).lineLimit(1)
            } else if detail.record.state == "active" && !SessionHistoryView.running(detail.record, live: live) {
                Label("진행 중 기록이지만 이 맥에서 실행 중이 아님(재시작 등) — 이어서 할 수 있습니다",
                      systemImage: "exclamationmark.circle")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.orange).lineLimit(1)
                    .help("다른 맥에서 실행 중인 세션이면 그쪽에서 이어 가세요. 기록을 interrupted로 바꾸려면 배럭에서 aib sessions gc")
            }
            HStack {
                Menu("Continue") {
                    ForEach(SessionRecords.continueClients, id: \.self) { client in
                        Button(client == detail.record.clientKey ? "\(client) (같은 클라이언트)" : client) {
                            // aib 1.7.0+: through the handoff sheet; it falls back to the old command itself.
                            handoff = HandoffTarget(sessionID: detail.record.id, client: client)
                        }
                    }
                }
                .disabled(!SessionHistoryView.continuable(detail.record, live: live))
                .fixedSize()
                Button("Monitor") {
                    workspace.runInPane(title: "monitor", command: SessionRecords.monitorCommand(sessionID: detail.record.id))
                }
                Toggle("원문", isOn: $showRaw).toggleStyle(.button)
                FindButton(state: $find)
            }
            .controlSize(.small)
        }
    }

    private var sealBanner: some View {
        HStack(spacing: Tokens.Spacing.s) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tokens.orange)
            Text(detail.seal == .modified ? "종료 후 봉인된 기록이 바뀌었습니다." : "봉인을 검증할 수 없습니다.").lineLimit(1)
            Text("승인: 터미널에서 aib sessions seal \(detail.record.id)").foregroundStyle(Tokens.textSecondary).lineLimit(1)
        }
        .font(Tokens.Font.meta)
        .padding(Tokens.Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.orange.opacity(0.12))
    }

    /// The record's rows in the order the sections show them.
    private var rows: [SectionRow] {
        SectionRow.rows("Log", detail.log) + SectionRow.rows("Decisions", detail.decisions)
            + SectionRow.rows("Corrections", detail.corrections)
            + SectionRow.rows("Blockers", detail.blockers) + SectionRow.rows("Wiki Extractions", detail.wikiExtractions)
            + SectionRow.rows("Identity Suggestions", detail.identitySuggestions)
            + (detail.violations.map { [SectionRow(id: "Violations#0", text: $0)] } ?? [])
    }

    private var wordPlaces: Int {
        Highlight.places(in: rows.map { ($0.id, $0.text) }, terms: terms, find: "").count
    }

    /// The sections with the words and the find text painted; ⌘G (or the
    /// words' ↑↓) scrolls to the row of the current place.
    private var sections: some View {
        let places = Highlight.places(in: rows.map { ($0.id, $0.text) }, terms: terms, find: find.activeFind)
        let current = find.place(in: places)
        let paint = { (row: SectionRow) in
            Highlight.attributed(row.text, terms: terms, find: find.activeFind, current: current?.row == row.id ? current?.index : nil)
        }
        return ScrollViewReader { proxy in
            List {
                group("Log", detail.log, paint)
                group("Decisions", detail.decisions, paint)
                group("Corrections", detail.corrections, paint)
                group("Blockers", detail.blockers, paint)
                group("Wiki Extractions", detail.wikiExtractions, paint)
                group("Identity Suggestions", detail.identitySuggestions, paint)
                if let violations = detail.violations {
                    Section("Violations") {
                        Text(paint(SectionRow(id: "Violations#0", text: violations))).font(.system(size: 11).monospaced())
                            .id("Violations#0")
                    }
                }
            }
            // Every change of what is painted, even to the same number (FindState.counting).
            .onChange(of: [String(places.count), find.activeFind] + terms, initial: true) { find.update(count: places.count) }
            .onChange(of: find.reveal) { if let current { proxy.scrollTo(current.row, anchor: .center) } }
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ items: [String], _ paint: @escaping (SectionRow) -> AttributedString) -> some View {
        if !items.isEmpty {
            Section("\(title) (\(items.count))") {
                ForEach(SectionRow.rows(title, items)) { row in
                    Text(paint(row)).font(Tokens.Font.body).textSelection(.enabled)
                }
            }
        }
    }
}

/// A row of one section of a List. Ids must be unique across the whole List:
/// with per-section offsets (0, 1, 2 in every section) SwiftUI reused the
/// first section's rows, and Decisions / Wiki Extractions showed Log lines
/// (found in the README screenshots, 2026-11-04).
struct SectionRow: Identifiable, Equatable {
    let id: String
    let text: String

    static func rows(_ section: String, _ items: [String]) -> [SectionRow] {
        items.enumerated().map { SectionRow(id: "\(section)#\($0.offset)", text: $0.element) }
    }
}
