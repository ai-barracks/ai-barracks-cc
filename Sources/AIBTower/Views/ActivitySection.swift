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
                        Circle().fill(color(row.state)).frame(width: 6, height: 6).accessibilityHidden(true)
                        BarrackTag(name: row.barrack)
                        Text(row.session.task ?? row.session.last?.text ?? row.session.client ?? row.session.id)
                            .font(Tokens.Font.body).foregroundStyle(Tokens.textSecondary).lineLimit(1)
                        Spacer(minLength: Tokens.Spacing.s)
                        Text(ActivityLabel.text(row.state, since: row.since, now: now)).font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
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

}

/// The state always in words: the dot's color alone says nothing to VoiceOver.
enum ActivityLabel {
    static func text(_ state: Board.Activity.State, since: Date?, now: Date) -> String {
        let name = switch state {
        case .waiting: "입력 대기"
        case .working: "작업 중"
        case .quiet: "조용함"
        }
        if state == .working { return name }
        return "\(name) · \(since.map { When.span(since: $0, now: now) } ?? "시각 없음")"
    }
}
