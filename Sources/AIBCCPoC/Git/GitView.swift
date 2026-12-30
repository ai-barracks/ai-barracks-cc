import SwiftUI

/// Git destination (v1 GitTab): branch, ahead/behind, the barrack's
/// changes, commit with a message, push with confirmation, recent log.
/// In a monorepo everything except push is limited to the barrack path.
struct GitView: View {
    let workspace: WorkspaceModel
    let barrack: Barrack
    /// Bumped on any file event in the barrack.
    var changes = 0
    @State private var screen: GitScreenState
    @State private var result: GitRepository.Outcome?
    @State private var auto: GitAutoState
    @State private var confirmPush = false
    @State private var confirmInit = false

    /// `screen`, `auto`: a self-test brings its own, to read them.
    init(workspace: WorkspaceModel, barrack: Barrack, changes: Int = 0, screen: GitScreenState = GitScreenState(),
         auto: GitAutoState = .shared) {
        (self.workspace, self.barrack, self.changes) = (workspace, barrack, changes)
        _screen = State(initialValue: screen)
        _auto = State(initialValue: auto)
    }

    private var info: GitRepository.Info { screen.info }
    private var busy: Bool { screen.isWorking(in: barrack.id) }
    private var message: Binding<String> {
        Binding(get: { screen.message(in: barrack.id) }, set: { screen.write($0, in: barrack.id) })
    }
    private var repository: GitRepository { GitRepository(directory: barrack.path) }

    enum Phase: Equatable { case loading, asking, repository, notRepository }

    /// GT-02a: the empty Info a load starts from is "loading", not "not a
    /// repository", until info for this barrack has arrived.
    static func phase(shownFor: String?, barrackID: String, info: GitRepository.Info, question: GitRepository.Question? = nil) -> Phase {
        guard shownFor == barrackID else { return .loading }
        guard question == nil else { return .asking }
        return info.isRepo && info.problem.isEmpty ? .repository : .notRepository
    }

    var body: some View {
        Group {
            switch Self.phase(shownFor: screen.shownFor, barrackID: barrack.id, info: info, question: screen.question) {
            case .loading:
                ProgressView("불러오는 중…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .asking:
                if let question = screen.question { GitFilterQuestion(question: question) { allow(question) } }
            case .repository:
                content
            case .notRepository:
                VStack(spacing: 0) {
                    GitAutoSection(state: auto, barrack: barrack, revision: revision, onlyWhenOn: true)
                    notRepository
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Tokens.work)
        .task(id: barrack.id) {
            (result, confirmPush, confirmInit) = (nil, false, false)
            await reload()
        }
        .onChange(of: changes) { if !busy { Task { await reload() } } }
        .confirmationDialog(pushTitle, isPresented: $confirmPush) {
            Button("Push") { perform { await repository.push(info.state) } }
        } message: {
            Text(info.isSubPath ? "push는 저장소 전체 브랜치를 올립니다(이 배럭 밖의 커밋 포함)." : "현재 브랜치를 원격에 올립니다.")
        }
    }

    /// Issue #1: a barrack outside any repository can be made one here
    /// (`git init`, no commit). A folder git refuses to read shows why.
    private var notRepository: some View {
        ContentUnavailableView {
            Label(info.canInitialize ? "Git 저장소가 아닙니다" : "Git 정보를 읽지 못했습니다", systemImage: "arrow.triangle.branch")
        } description: {
            if info.canInitialize {
                Text("이 배럭은 git으로 관리되지 않습니다. 저장소로 만들면 변경·커밋·push를 여기서 합니다.")
            } else {
                Text("git이 이 폴더를 읽지 못했습니다: \(info.problem.isEmpty ? "git을 실행하지 못했습니다" : info.problem)")
            }
        } actions: {
            if info.canInitialize {
                Button(busy ? "만드는 중…" : "Git 저장소 만들기") { confirmInit = true }.disabled(busy)
            } else {
                Button("다시 읽기") { Task { await reload() } }
            }
            if let result, !result.ok {
                Text(result.output).font(Tokens.Font.meta).foregroundStyle(Tokens.red).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .confirmationDialog("이 배럭을 Git 저장소로 만들까요?", isPresented: $confirmInit) {
            Button("git init") { perform { await repository.initialize() } }
        } message: {
            Text("\(barrack.path)에서 git init을 실행합니다. 커밋은 만들지 않습니다 — 첫 커밋은 이 화면에서 합니다.")
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.l) {
                summary
                GitAutoSection(state: auto, barrack: barrack, revision: revision)
                changeList
                commitBox
                if let result { outcome(result) }
                logList
            }
            .padding(Tokens.Spacing.l)
        }
    }

    /// What an automatic commit or push would have moved.
    private var revision: String {
        [info.log.first?.hash ?? "", info.state.branch, "\(info.state.ahead)", info.state.upstream ?? "", info.remote].joined(separator: "\n")
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
            HStack(spacing: Tokens.Spacing.s) {
                Label(info.state.branch.isEmpty ? "(분리된 HEAD)" : info.state.branch, systemImage: "arrow.triangle.branch")
                    .font(Tokens.Font.body.weight(.semibold))
                Text(info.state.upstream.map { "↑\(info.state.ahead) ↓\(info.state.behind) · \($0)" } ?? "upstream 없음")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
                Spacer()
                Button("변경 보기") { workspace.runInPane(title: "git diff", command: "git diff --stat -- . && git diff -- .") }
                Button("Push…") { confirmPush = true }.disabled(busy || info.state.branch.isEmpty)
                Button { Task { await reload() } } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless)
            }
            .controlSize(.small)
            if !info.remote.isEmpty { Text(info.remote).font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary).textSelection(.enabled) }
            if info.isSubPath {
                Text("모노레포: 저장소 \((info.root as NSString).lastPathComponent)의 \(info.prefix) — 변경·커밋·로그는 이 배럭만 다룹니다.")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            }
        }
    }

    private var changeList: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
            Text("변경 \(info.state.changes.count) · staged \(info.state.staged) · 수정 \(info.state.modified) · 새 파일 \(info.state.untracked)")
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
            if info.state.changes.isEmpty {
                Text("변경 없음").font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            }
            ForEach(info.state.changes.prefix(AppConstants.Git.visibleChanges)) { change in
                HStack(spacing: Tokens.Spacing.s) {
                    Text(verbatim: change.kind == .untracked ? "??" : String([change.index, change.worktree]))
                        .font(.system(size: 11).monospaced()).foregroundStyle(change.isStaged ? Tokens.teal : Tokens.orange)
                        .frame(width: 22, alignment: .leading)
                    Text(relative(change.path)).font(.system(size: 12).monospaced()).lineLimit(1).truncationMode(.middle)
                    if let original = change.originalPath {
                        Text("← \(relative(original))").font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary).lineLimit(1)
                    }
                }
            }
        }
    }

    private var commitBox: some View {
        HStack(alignment: .top, spacing: Tokens.Spacing.s) {
            TextField("커밋 메시지", text: message, prompt: Text("type: 무엇을 왜"), axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
                .id(barrack.id)
            Button(busy ? "작업 중…" : "커밋 (\(info.state.changes.count))") {
                let text = message.wrappedValue
                perform({ await repository.commit(message: text) }, then: { if $0.ok { screen.clear(committed: text, in: barrack.id) } })
            }
            .disabled(busy || info.state.changes.isEmpty || message.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func outcome(_ result: GitRepository.Outcome) -> some View {
        Text(result.output.isEmpty ? (result.ok ? "완료" : "실패") : result.output)
            .font(.system(size: 11).monospaced())
            .foregroundStyle(result.ok ? Tokens.textSecondary : Tokens.red)
            .textSelection(.enabled)
            .lineLimit(12)
            .padding(Tokens.Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((result.ok ? Tokens.teal : Tokens.red).opacity(0.08), in: RoundedRectangle(cornerRadius: Tokens.Radius.row))
    }

    private var logList: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
            Text(info.isSubPath ? "최근 커밋(이 배럭)" : "최근 커밋").font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
            ForEach(info.log) { entry in
                HStack(spacing: Tokens.Spacing.s) {
                    Text(entry.hash).font(.system(size: 11).monospaced()).foregroundStyle(Tokens.textTertiary)
                    Text(entry.subject).font(Tokens.Font.body).lineLimit(1)
                    Spacer()
                    Text("\(entry.author) · \(entry.when)").font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                }
            }
        }
    }

    private var pushTitle: String {
        guard let upstream = info.state.upstream else {
            return "upstream이 없습니다. origin/\(info.state.branch)에 push하고 upstream으로 설정할까요?"
        }
        return "\(upstream)에 push할까요? 올라갈 커밋 \(info.state.ahead)개"
    }

    private func relative(_ path: String) -> String {
        path.hasPrefix(info.prefix) ? String(path.dropFirst(info.prefix.count)) : "../" + path
    }

    private func perform(_ operation: @escaping () async -> GitRepository.Outcome,
                         then: @escaping (GitRepository.Outcome) -> Void = { _ in }) {
        let target = barrack.id
        screen.begin(target)
        Task {
            let outcome = await operation()
            // The answer is about the barrack it was done in.
            if isOnScreen(target) { result = outcome }
            then(outcome)
            screen.end(target)
            await reload()
        }
    }

    /// Every refresh, the file watcher's too, checks the filters first.
    private func reload() async {
        let target = barrack.id
        await screen.load(target, onScreen: { isOnScreen(target) }) {
            await repository.reading(allowed: GitFilterConsent.fingerprint(for: barrack.path))
        }
    }

    /// Asked of the model: a task keeps the view, and the barrack, it began with.
    private func isOnScreen(_ barrackID: Barrack.ID) -> Bool { workspace.selectedBarrackID == barrackID }

    /// Agrees to the settings that were on screen: changed since, they are asked about again.
    private func allow(_ question: GitRepository.Question) {
        GitFilterConsent.allow(question.fingerprint, for: barrack.path)
        Task { await reload() }
    }
}
