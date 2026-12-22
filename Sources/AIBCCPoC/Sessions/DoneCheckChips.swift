import SwiftUI

/// Done·Check as two small chips (RFC v1.9 §8.7): "Done" (the criterion on
/// hover) and the Check result, in the agent list and History.
struct DoneCheckChips: View {
    let check: DoneCheck
    let ended: Bool
    /// aib 1.12 `aib verify`: the other client's reading of the record.
    var cross: CrossCheck? = nil
    /// The record moved on since that reading (`CrossCheck.isStale`).
    var crossStale = false
    /// aib 1.14 `aib check run`: the command aib ran for this session.
    var run: CheckRun? = nil

    var body: some View {
        if !check.isEmpty {
            HStack(spacing: 4) {
                if let done = check.done {
                    chip("Done", color: Tokens.textSecondary).help("완료 기준: \(done)")
                }
                chip(check.label(ended: ended, run: run), color: color).help(check.help(ended: ended, run: run))
                if let cross { CrossCheckChip(answer: cross, stale: crossStale) }
            }
        }
    }

    private var color: Color {
        switch check.tone(ended: ended, run: run) {
        case .passed: Tokens.green
        case .failed: Tokens.red
        case .attention: Tokens.orange
        case .neutral: Tokens.textSecondary
        case .pending: Tokens.textTertiary
        }
    }

    private func chip(_ text: String, color: Color) -> some View {
        Text(text)
            .font(Tokens.Font.meta)
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(color.opacity(0.5)))
            .lineLimit(1)
            .fixedSize()
    }
}
