import AppKit
import SwiftUI

/// Git screen: this barrack's automatic commit and push (aib 1.20 `aib git
/// auto`). Shows aib's settings and last results, and has aib change them.
struct GitAutoSection: View {
    let state: GitAutoState
    let barrack: Barrack
    /// Changes when a commit or push has: read again.
    let revision: String
    /// Where the repository cannot be read: only what is on, to switch it off.
    var onlyWhenOn = false

    private struct Reading: Equatable { let barrackID: Barrack.ID; let revision: String }
    private var busy: Bool { state.isWorking(in: barrack.id) }

    var body: some View {
        let isShown = !onlyWhenOn || state.answer(in: barrack.id)?.isOn == true
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            if !isShown {
                EmptyView()
            } else if let auto = state.answer(in: barrack.id) {
                settings(auto)
                schedule(auto)
            } else if let failure = state.failure(in: barrack.id) {
                HStack(spacing: Tokens.Spacing.s) {
                    note(failure.message)
                    Spacer()
                    refreshButton
                }
            } else {
                note("자동 커밋·push 설정을 읽는 중…")
            }
            if isShown, let refusal = state.refusal(in: barrack.id) { note(refusal, Tokens.red) }
        }
        .controlSize(.small)
        .padding(isShown ? Tokens.Spacing.m : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isShown ? Tokens.panel : .clear, in: RoundedRectangle(cornerRadius: Tokens.Radius.card))
        .task(id: Reading(barrackID: barrack.id, revision: revision)) { await state.load(barrack) }
        .onChange(of: barrack.id) { state.dismissQuestion() }
        .onDisappear { state.dismissQuestion() }
        // The schedule works while the user is elsewhere.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in run { await $0.load($1) } }
        .confirmationDialog(state.question(in: barrack.id)?.title ?? "", isPresented: asking, titleVisibility: .visible,
                            presenting: state.question(in: barrack.id)) { question in
            Button(question.button) { run { await $0.confirm(question, in: $1) } }
            Button("취소", role: .cancel) {}
        } message: { question in
            Text(question.lines.joined(separator: "\n"))
        }
    }

    private var asking: Binding<Bool> {
        Binding(get: { state.question(in: barrack.id) != nil }, set: { if !$0 { state.dismissQuestion() } })
    }

    @ViewBuilder
    private func settings(_ auto: GitAuto) -> some View {
        let commitBlock = GitAutoText.commitBlock(auto), pushBlock = GitAutoText.pushBlock(auto)
        HStack(spacing: Tokens.Spacing.m) {
            picker("자동 커밋", auto.commit, block: commitBlock) { every in run { await $0.choose(.commit(every: every), in: $1) } }
                .help("이 배럭의 변경만 커밋합니다. 커밋 자체는 올리지 않지만, 이 브랜치에 자동 push가 켜져 있으면 그때 함께 올라갑니다. 예약이 켜져 있으면 켠 때부터 한 주기 뒤에 처음 시도합니다.")
            picker("자동 push", auto.push, block: pushBlock) { every in run { await $0.choosePush(every: every, in: $1) } }
                .help("이미 있는 커밋을 올립니다. 커밋을 만들지 않습니다. 예약이 켜져 있으면 켠 때부터 한 주기 뒤에 처음 시도합니다.")
            if auto.usableRemotes.count > 1, pushBlock == nil { remotePicker(auto) }
            Spacer()
            if busy { ProgressView().controlSize(.mini) }
            refreshButton
        }
        if let commitBlock { note("켤 수 없음: \(commitBlock)", Tokens.orange) }
        if let pushBlock, pushBlock != commitBlock { note("자동 push: \(pushBlock)") }
        jobLine("커밋", auto.commit, .commit, block: commitBlock) { run { await $0.choose(.commit(every: auto.commit.every), in: $1) } }
        jobLine("push", auto.push, .push, block: pushBlock) { run { await $0.choosePush(every: auto.push.every, in: $1) } }
        if auto.isUnreviewed {
            Button("결과를 확인했습니다") { run { await $0.choose(.acknowledge, in: $1) } }.disabled(busy)
        }
    }

    private func picker(_ title: String, _ job: GitAuto.Job, block: String?, choose: @escaping (String?) -> Void) -> some View {
        let selection = Binding<String?>(get: { job.every }, set: { if $0 != job.every { choose($0) } })
        return Picker(title, selection: selection) {
            ForEach(GitAutoInterval.options(current: job.every, canTurnOn: block == nil), id: \.self) { every in
                Text(GitAutoInterval.label(every)).tag(every)
            }
        }
        .fixedSize()
        // Off stays within reach when the repository or remote is broken.
        .disabled(busy || (block != nil && !job.isOn))
    }

    private func remotePicker(_ auto: GitAuto) -> some View {
        let selection = Binding(get: { state.remote(in: barrack.id)?.name ?? "" },
                                set: { name in run { await $0.pickRemote(name, in: $1) } })
        return Picker("remote", selection: selection) {
            ForEach(auto.usableRemotes) { Text(ShownLine.of($0.name)).tag($0.name) }
        }
        .fixedSize()
        .disabled(busy)
    }

    @ViewBuilder
    private func jobLine(_ title: String, _ job: GitAuto.Job, _ kind: GitAutoText.Kind, block: String?,
                         again: @escaping () -> Void) -> some View {
        if let line = GitAutoText.line(job, kind) {
            HStack(spacing: Tokens.Spacing.s) {
                note("\(title): \(line)", job.waitsForPerson || !job.files.isEmpty ? Tokens.orange : Tokens.textSecondary)
                if job.waitsForPerson { Button("다시 확인", action: again).disabled(busy || block != nil) }
            }
            ForEach(Array(GitAutoText.files(job).enumerated()), id: \.offset) { _, file in
                Text(file).font(.system(size: 11).monospaced()).foregroundStyle(Tokens.textPrimary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
        }
    }

    @ViewBuilder
    private func schedule(_ auto: GitAuto) -> some View {
        if let warning = GitAutoText.scheduleWarning(auto) {
            HStack(spacing: Tokens.Spacing.s) {
                Label(warning, systemImage: "exclamationmark.triangle").font(Tokens.Font.meta).foregroundStyle(Tokens.orange)
                Button("예약 설치…") { run { await $0.choose(.installSchedule, in: $1) } }.disabled(busy)
            }
        } else if let line = GitAutoText.scheduleLine(auto) {
            note(line, Tokens.textTertiary)
        }
    }

    private var refreshButton: some View {
        Button { run { await $0.refresh($1) } } label: { Image(systemName: "arrow.clockwise") }
            .buttonStyle(.borderless).disabled(busy).help("자동 커밋·push 상태 다시 읽기")
    }

    private func note(_ text: String, _ color: Color = Tokens.textSecondary) -> some View {
        Text(text).font(Tokens.Font.meta).foregroundStyle(color).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// For the barrack that was on screen when it was pressed.
    private func run(_ operation: @escaping @MainActor (GitAutoState, Barrack) async -> Void) {
        let (state, barrack) = (state, barrack)
        Task { await operation(state, barrack) }
    }
}
