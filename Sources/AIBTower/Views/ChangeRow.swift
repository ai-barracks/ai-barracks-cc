import AIBShared
import SwiftUI

struct ChangeRow: View {
    let change: Board.Change
    let now: Date
    /// nil: already looked at.
    var onLooked: (() -> Void)?
    @Binding var isOpen: Bool

    var body: some View {
        Card {
            HStack(spacing: Tokens.Spacing.s) {
                Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(change.kind == .checkFailed || change.kind == .reviewed ? Tokens.red : Tokens.textSecondary).frame(width: 14)
                    .accessibilityLabel(kind)
                BarrackTag(name: change.barrack)
                Text("\(kind) · \(When.label(change.at, now: now)) · \(change.origin.label)").font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                Spacer()
                if let onLooked { QuietButton(title: "확인", symbol: "checkmark", help: "본 것으로 표시합니다. 새 줄이 붙으면 다시 나옵니다", action: onLooked) }
                Button { isOpen.toggle() } label: { Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.system(size: 11)) }
                    .buttonStyle(.borderless).foregroundStyle(Tokens.textSecondary).help(isOpen ? "접기" : "근거 펼치기")
                    .accessibilityLabel(isOpen ? "접기" : "근거 펼치기")
            }
            Text(change.title).font(.system(size: 14, weight: .medium)).foregroundStyle(Tokens.textPrimary)
                .lineLimit(isOpen ? nil : 2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if let detail = change.detail, detail != change.title {
                Text(detail).font(Tokens.Font.body).foregroundStyle(Tokens.textSecondary).lineLimit(isOpen ? nil : 2).textSelection(.enabled)
            }
            ForEach(Array(change.gaps.enumerated()), id: \.offset) { gap in
                Label("미확인: \(gap.element)", systemImage: "questionmark.circle").font(Tokens.Font.body).foregroundStyle(Tokens.orange)
            }
            if isOpen { Evidence(change: change, now: now) }
        }
    }

    private var kind: String {
        switch change.kind {
        case .result: "결과"
        case .answered: "답 받음"
        case .stopped: "하지 않기로 함"
        case .gap: "확인하지 못함"
        case .session: "세션의 마지막 기록"
        case .checkFailed: "확인 실패"
        case .reviewed: "검토 결과"
        }
    }

    private var symbol: String {
        switch change.kind {
        case .result: "arrow.right.circle"
        case .answered: "bubble.left"
        case .stopped: "minus.circle"
        case .gap: "questionmark.circle"
        case .session: "text.alignleft"
        case .checkFailed: "xmark.circle"
        case .reviewed: "eye"
        }
    }
}

/// Where the row comes from: the lines in order, then what is known of the
/// session as a whole, each with who said it.
private struct Evidence: View {
    let change: Board.Change
    let now: Date

    var body: some View {
        Divider()
        if let item = change.item, item.records.count > 1 || item.records.first?.details.isEmpty == false {
            ForEach(item.records) { record in
                VStack(alignment: .leading, spacing: 2) {
                    row(Self.word(record.kind), record.text, When.label(When.date(record.at), now: now))
                    ForEach(Array(record.details.enumerated()), id: \.offset) { row("", "· \($0.element)", nil) }
                }
            }
            Divider()
        }
        if let session = change.session {
            if let done = session.done { row("완료 기준", done, Origin.agent.label) }
            if let check = session.check { row("확인", check.text, check.origin.label) }
            if let run = session.run {
                row("실행", "\(run.command) → \(run.result == "pass" ? "통과" : run.result == "timeout" ? "시간 초과" : "실패")\(run.exit.map { " (종료 \($0))" } ?? "")",
                    "\(run.origin.label) · \(When.label(When.date(run.at), now: now))")
            }
            if let cross = session.cross {
                row("검토", "\(cross.verdict == "met" ? "완료 기준 충족" : cross.verdict == "not_met" ? "미충족" : "불분명"): \(cross.summary)",
                    "\(cross.origin.label) (\(cross.by))" + (cross.stale ? " · 그 뒤에 바뀜" : ""))
            }
            Text("완료 기준부터는 세션 전체에 대한 것이며, 이 결과 하나만의 근거는 아닙니다.").font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
        }
        HStack(spacing: Tokens.Spacing.m) {
            if let source = change.item?.source ?? change.session?.source { QuietButton(title: "기록 열기", symbol: "doc.text") { Actions.openRecord(change.path, source) } }
            if Actions.commandCenter != nil, let session = change.session?.id ?? change.item?.session {
                QuietButton(title: "세션으로 가기", symbol: "terminal", help: "CommandCenter에서 이 세션과 열린 곳을 봅니다") { Actions.openInCommandCenter(change.path, session) }
            }
            if let id = change.item?.id { QuietButton(title: "@\(id) 복사", symbol: "number", help: "에이전트에게 이 항목을 가리킬 때 씁니다") { Actions.copy("@\(id)") } }
        }
    }

    static func word(_ kind: Item.Record.Kind) -> String {
        switch kind {
        case .ask: "질문"
        case .answer: "답"
        case .result: "결과"
        case .gap: "미확인"
        case .stop: "중단"
        }
    }

    private func row(_ label: String, _ text: String, _ note: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.s) {
            Text(label).font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary).frame(width: 52, alignment: .leading)
            Text(text).font(Tokens.Font.body).foregroundStyle(Tokens.textSecondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Tokens.Spacing.s)
            if let note { Text(note).font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary).lineLimit(1) }
        }
    }
}
