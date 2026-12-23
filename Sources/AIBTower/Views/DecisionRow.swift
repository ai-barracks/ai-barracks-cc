import AIBShared
import SwiftUI

struct DecisionRow: View {
    let decision: Board.Decision
    let now: Date

    var body: some View {
        Card(accent: decision.waiting ? Tokens.orange : nil) {
            HStack(spacing: Tokens.Spacing.s) {
                BarrackTag(name: decision.barrack)
                Text(status).font(Tokens.Font.meta).foregroundStyle(decision.waiting ? Tokens.orange : Tokens.textTertiary)
                Spacer()
            }
            Text(decision.text).font(.system(size: 14, weight: .medium)).foregroundStyle(Tokens.textPrimary)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if let record = decision.record {
                ForEach(Array(record.details.enumerated()), id: \.offset) { line("· \($0.element)") }
                if let about = decision.about { line("관련: \(about)") }
            } else if let last = decision.session?.last?.text { line("마지막 기록: \(last)") }
            if let done = decision.session?.done { line("이 세션의 완료 기준: \(done)") }
            HStack(spacing: Tokens.Spacing.m) {
                if let record = decision.record {
                    QuietButton(title: "답 머리말 복사", symbol: "doc.on.doc", help: "에이전트와의 대화에 붙여 넣고 답을 이어 쓰면, 어느 질문의 답인지 에이전트가 압니다") {
                        Actions.copy(Actions.replyText(record))
                    }
                }
                if let source = decision.record?.source ?? decision.session?.source {
                    QuietButton(title: "기록 열기", symbol: "doc.text") { Actions.openRecord(decision.path, source) }
                }
                if Actions.commandCenter != nil, let session = decision.record?.session ?? decision.session?.id {
                    QuietButton(title: "세션으로 가기", symbol: "terminal", help: "CommandCenter에서 이 세션과 열린 곳을 봅니다") {
                        Actions.openInCommandCenter(decision.path, session)
                    }
                }
            }
        }
    }

    private var status: String {
        let when = When.label(decision.at, now: now)
        if decision.record == nil { return "입력을 기다리는 중 · 이유는 적지 않음 · \(when) · \(Origin.hook.label)" }
        return (decision.waiting ? "지금 기다리는 중 · " : "") + "\(when) · 답 기록 없음 · \(Origin.agent.label)"
    }

    private func line(_ text: String) -> some View {
        Text(text).font(Tokens.Font.body).foregroundStyle(Tokens.textSecondary).lineLimit(3).textSelection(.enabled)
    }
}
