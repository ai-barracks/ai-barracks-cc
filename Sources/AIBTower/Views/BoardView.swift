import AIBShared
import SwiftUI

/// The one screen: what needs the user, what changed since they last looked,
/// what moves now — in that order.
struct BoardView: View {
    let store: BoardStore

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar(store: store)
            Divider()
            switch store.phase {
            case .loading: ProgressView("기록을 읽는 중…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .problem(failure): SetupView(failure: failure) { Task { await store.refresh() } }
            case .ready:
                ScrollView {
                    TimelineView(.periodic(from: .now, by: 60)) { timeline in
                        BoardContent(board: store.board, itemsOn: store.itemsOn, note: store.note, now: timeline.date,
                                     onLooked: { store.markLooked($0) }, onTurnOn: { Task { await store.turnItemsOn() } })
                    }
                }
            }
        }
        .background(Tokens.work)
        .frame(minWidth: 560, minHeight: 420)
    }
}

struct HeaderBar: View {
    let store: BoardStore

    var body: some View {
        HStack(spacing: Tokens.Spacing.m) {
            VStack(alignment: .leading, spacing: 1) {
                Text("배럭 \(store.barrackCount)개").font(.system(size: 13, weight: .semibold)).foregroundStyle(Tokens.textPrimary)
                Text(times).font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
            }
            Spacer()
            Button { Task { await store.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).disabled(store.isRefreshing).help("새로 읽기 (⌘R)").accessibilityLabel("새로 읽기")
            Button("모두 확인함") { store.markLooked(store.board.changes) }
                .disabled(store.board.changes.isEmpty).help("달라진 것을 모두 본 것으로 표시합니다. 결정할 것은 남습니다 (⇧⌘K)")
        }
        .padding(.horizontal, Tokens.Spacing.l).padding(.vertical, Tokens.Spacing.s)
    }

    private var times: String {
        let looked = store.seen.checkedAt.map { "마지막 확인 \(When.label($0, now: .now))" } ?? "아직 확인한 적 없음"
        return looked + (store.updatedAt.map { " · \(When.label($0, now: .now)) 읽음" } ?? "")
    }
}

/// The sections, without the scroll view: what a snapshot draws.
struct BoardContent: View {
    let board: Board
    let itemsOn: Bool?
    let note: String?
    let now: Date
    var onLooked: ([Board.Change]) -> Void = { _ in }
    var onTurnOn: () -> Void = {}
    @State var showsOld = false
    @State var showsLooked = false
    @State var showsProblems = false
    @State var opened: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let note { Label(note, systemImage: "exclamationmark.triangle").font(Tokens.Font.body).foregroundStyle(Tokens.orange).textSelection(.enabled) }
            ForEach(board.unread) { barrack in
                Label("\(barrack.barrack) 배럭을 읽지 못했습니다(\(barrack.text)). 전에 읽은 것이 있으면 그대로 둡니다.", systemImage: "exclamationmark.triangle")
                    .font(Tokens.Font.body).foregroundStyle(Tokens.orange)
            }
            if itemsOn == false { TurnOnCard(action: onTurnOn) }
            decisions
            changes
            ActivitySection(activity: board.activity, now: now, isOpen: opened.contains("activity"))
            problems
        }
        .padding(Tokens.Spacing.l)
        .frame(maxWidth: 820).frame(maxWidth: .infinity)
    }

    private var decisions: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            SectionTitle(title: "결정할 것", count: board.decisions.count, tint: Tokens.orange)
            if board.decisions.isEmpty { empty(itemsOn == false ? "에이전트가 아직 질문에 표식을 쓰지 않습니다." : board.unread.isEmpty ? "지금은 없습니다." : "읽은 배럭에는 없습니다.") }
            ForEach(board.decisions) { DecisionRow(decision: $0, now: now) }
            if !board.oldDecisions.isEmpty {
                fold("2주 넘은 질문 \(board.oldDecisions.count)개", isOpen: $showsOld)
                if showsOld { ForEach(board.oldDecisions) { DecisionRow(decision: $0, now: now) } }
            }
        }
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            SectionTitle(title: "마지막 확인 뒤 달라진 것", count: board.changes.count, tint: Tokens.teal)
            if board.changes.isEmpty { empty("새로 달라진 것이 없습니다.") }
            ForEach(board.changes) { change in ChangeRow(change: change, now: now, onLooked: { onLooked([change]) }, isOpen: isOpen(change.id)) }
            if !board.looked.isEmpty {
                fold("그 밖의 최근 \(TowerInfo.days)일 \(board.looked.count)개", isOpen: $showsLooked)
                if showsLooked { ForEach(board.looked) { ChangeRow(change: $0, now: now, isOpen: isOpen($0.id)) } }
            }
        }
    }

    @ViewBuilder private var problems: some View {
        if !board.problems.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
                fold("이어지지 않거나 읽지 못한 기록 \(board.problems.count)개", isOpen: $showsProblems)
                if showsProblems {
                    ForEach(board.problems) { problem in
                        HStack(spacing: Tokens.Spacing.s) {
                            BarrackTag(name: problem.barrack)
                            Text(problem.text).font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary).textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }

    /// Kept here, not in the row: a row moves between the two lists.
    private func isOpen(_ id: String) -> Binding<Bool> {
        Binding(get: { opened.contains(id) }, set: { if $0 { opened.insert(id) } else { opened.remove(id) } })
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(Tokens.Font.body).foregroundStyle(Tokens.textTertiary).padding(.vertical, Tokens.Spacing.xs)
    }

    private func fold(_ title: String, isOpen: Binding<Bool>) -> some View {
        Button { isOpen.wrappedValue.toggle() } label: {
            Label(title, systemImage: isOpen.wrappedValue ? "chevron.down" : "chevron.right").font(Tokens.Font.meta)
        }
        .buttonStyle(.borderless).foregroundStyle(Tokens.textTertiary)
    }
}

private struct TurnOnCard: View {
    let action: () -> Void
    var body: some View {
        Card(accent: Tokens.teal) {
            Text("에이전트가 결정과 결과에 표식을 쓰게 할까요?").font(.system(size: 13, weight: .semibold)).foregroundStyle(Tokens.textPrimary)
            Text("켜면 다음 세션부터 Claude와 Codex가 사용자가 정할 것, 달라진 결과, 확인하지 못한 것을 세션 기록에 표시하고, 여기에 모입니다. 이 맥의 모든 배럭에 적용되며, 세션마다 읽는 안내가 몇 줄 늘어납니다. 끄려면 터미널에서 aib defaults set items off를 실행합니다.")
                .font(Tokens.Font.body).foregroundStyle(Tokens.textSecondary).fixedSize(horizontal: false, vertical: true)
            Button("켜기", action: action)
        }
    }
}

/// aib is missing, too old, or failed before anything was read.
struct SetupView: View {
    let failure: AibItems.Failure
    let retry: () -> Void

    var body: some View {
        VStack(spacing: Tokens.Spacing.m) {
            Text(failure.message).font(Tokens.Font.title).foregroundStyle(Tokens.textPrimary)
            if let help { Text(help).font(Tokens.Font.body).foregroundStyle(Tokens.textSecondary).multilineTextAlignment(.center).textSelection(.enabled) }
            Button("다시 읽기", action: retry)
        }
        .frame(maxWidth: 420).frame(maxWidth: .infinity, maxHeight: .infinity).padding()
    }

    private var help: String? {
        switch failure {
        case .noAib: "터미널에서 설치합니다:\nbrew install ai-barracks/ai-barracks/ai-barracks"
        case .tooOld: "터미널에서 올린 뒤 다시 읽습니다:\naib update"
        case .failed: nil
        }
    }
}
