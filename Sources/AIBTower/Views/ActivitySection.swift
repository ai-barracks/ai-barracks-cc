import AIBShared
import SwiftUI

/// What moves now, last and small: the user need not watch it.
struct ActivitySection: View {
    let activity: [Board.Activity]
    let now: Date
    @State var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: Tokens.Spacing.m) {
                    Text("지금").font(.system(size: 13, weight: .semibold)).foregroundStyle(Tokens.textPrimary)
                    count(.waiting, "입력 대기", Tokens.orange)
                    count(.working, "작업 중", Tokens.teal)
                    count(.quiet, "조용함", Tokens.idle)
                    Spacer()
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.system(size: 11)).foregroundStyle(Tokens.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("열려 있는 세션")
            if isOpen {
                ForEach(activity) { row in
                    HStack(spacing: Tokens.Spacing.s) {
                        Circle().fill(color(row.state)).frame(width: 6, height: 6)
                        BarrackTag(name: row.barrack)
                        Text(row.session.task ?? row.session.last?.text ?? row.session.client ?? row.session.id)
                            .font(Tokens.Font.body).foregroundStyle(Tokens.textSecondary).lineLimit(1)
                        Spacer(minLength: Tokens.Spacing.s)
                        Text(label(row)).font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                    }
                }
            }
        }
    }

    private func count(_ state: Board.Activity.State, _ name: String, _ tint: Color) -> some View {
        let n = activity.filter { $0.state == state }.count
        return HStack(spacing: 4) {
            Circle().fill(n == 0 ? Tokens.line : tint).frame(width: 6, height: 6)
            Text("\(name) \(n)").font(Tokens.Font.meta).foregroundStyle(n == 0 ? Tokens.textTertiary : Tokens.textSecondary)
        }
    }

    private func color(_ state: Board.Activity.State) -> Color {
        switch state {
        case .waiting: Tokens.orange
        case .working: Tokens.teal
        case .quiet: Tokens.idle
        }
    }

    private func label(_ row: Board.Activity) -> String {
        guard let since = row.since else { return "시각 없음" }
        switch row.state {
        case .waiting: return "입력 대기 \(When.span(since: since, now: now))"
        case .working: return "작업 중"
        case .quiet: return "\(When.span(since: since, now: now)) 조용함"
        }
    }
}
