import SwiftUI

/// "토큰 사용량": what Claude Code and Codex used in each barrack, side by
/// side (`aib usage --all --json`). Numbers only: no money, no advice.
struct UsageSheet: View {
    static let symbol = "chart.bar"

    var model = UsageModel.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            header
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text("이 맥에 남은 Claude Code·Codex 대화 기록에서 셉니다. aib council·verify, claude.ai, 다른 기기는 빠집니다.")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                Spacer()
                Button("닫기") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(Tokens.Spacing.l * 1.5)
        .frame(width: AppConstants.Usage.sheetWidth, height: AppConstants.Usage.sheetHeight)
        .task { await model.reload() }
    }

    private var header: some View {
        HStack(spacing: Tokens.Spacing.m) {
            Text("토큰 사용량").font(Tokens.Font.title)
            if let report = model.report {
                Text("\(report.period.since) ~ \(report.period.until)").font(Tokens.Font.numeric).foregroundStyle(Tokens.textSecondary)
                    .help("\(report.asOf.replacingOccurrences(of: "T", with: " "))에 읽음")
            }
            Spacer()
            if model.isLoading { ProgressView().controlSize(.small) }
            Picker("기간", selection: Binding(get: { model.days }, set: { days in Task { await model.load(days: days) } })) {
                ForEach(AppConstants.Usage.periods, id: \.self) { Text("\($0)일").tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Button { Task { await model.reload() } } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).disabled(model.isLoading).help("다시 읽기")
        }
    }

    @ViewBuilder
    private var content: some View {
        if let report = model.report {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                if let failure = model.failure { failureLine(failure) }
                UsageReportView(report: report)
            }
        } else if let failure = model.failure {
            VStack(spacing: Tokens.Spacing.m) { failureLine(failure) }
        } else {
            VStack(spacing: Tokens.Spacing.s) {
                ProgressView()
                Text("대화 기록을 읽는 중입니다").font(Tokens.Font.body)
                Text("처음에는 모든 기록을 읽어 15초쯤 걸리고, 다음부터는 바뀐 것만 읽습니다. 창을 닫아도 계속 읽습니다.")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
            }
        }
    }

    private func failureLine(_ failure: UsageClient.Failure) -> some View {
        HStack {
            Text(failure.message(installed: AibUpdate.shared.installed)).font(Tokens.Font.body).foregroundStyle(Tokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Button("다시 시도") { Task { await model.reload() } }.controlSize(.small).disabled(model.isLoading)
        }
    }
}

/// The table, the cache of each model and aib's notices.
struct UsageReportView: View {
    let report: UsageReport

    var body: some View {
        let groups = report.groups
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                if groups.isEmpty {
                    Text("이 기간의 기록이 없습니다.").foregroundStyle(Tokens.textSecondary)
                } else {
                    line("", ["요청", "새 입력", "캐시 쓰기", "캐시 읽기", "출력"]).font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                    let most = groups.map(\.total.tokens).max() ?? 0
                    ForEach(groups) { group in
                        groupRow(group, most: most)
                        Divider()
                    }
                }
                section("모델별 캐시", report.cache.map { ($0.model, $0.text) })
                section("aib 알림", report.notices.map { ("", $0.text) })
            }
            .font(Tokens.Font.body)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, Tokens.Spacing.m)
        }
    }

    private func groupRow(_ group: UsageReport.Group, most: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            line(group.name, Self.cells(group.total)).fontWeight(.medium).help(group.id)
            UsageBar(main: group.main.tokens, sub: group.sub?.tokens ?? 0, calls: group.calls?.tokens ?? 0, most: most)
            if group.sub != nil || group.calls != nil {
                Group {
                    line("본 대화", Self.cells(group.main))
                    if let sub = group.sub { line("서브에이전트", Self.cells(sub)) }
                    if let calls = group.calls { line("교차 확인·council", Self.cells(calls)) }
                }
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            }
        }
    }

    private static func cells(_ totals: UsageTotals) -> [String] {
        [totals.requests.formatted()] + [totals.input, totals.write, totals.read, totals.output].map(TokenCount.short)
    }

    private func line(_ name: String, _ cells: [String]) -> some View {
        HStack(spacing: 0) {
            Text(name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: Tokens.Spacing.s)
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                Text(cell).monospacedDigit().lineLimit(1).frame(width: AppConstants.Usage.numberWidth, alignment: .trailing)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ lines: [(name: String, text: String)]) -> some View {
        if !lines.isEmpty {
            Text(title).font(Tokens.Font.bodyMedium).padding(.top, Tokens.Spacing.s)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 1) {
                    if !item.name.isEmpty { Text(item.name) }
                    Text(item.text).font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
                .textSelection(.enabled)
            }
        }
    }
}

/// All tokens of a barrack against the largest one: the main conversation
/// dark, subagents and aib's own calls light.
private struct UsageBar: View {
    let main, sub, calls, most: Int

    var body: some View {
        GeometryReader { proxy in
            let width = { (tokens: Int) in most > 0 ? proxy.size.width * CGFloat(tokens) / CGFloat(most) : 0 }
            HStack(spacing: 0) {
                Rectangle().fill(Tokens.textSecondary).frame(width: width(main))
                Rectangle().fill(Tokens.textSecondary.opacity(0.4)).frame(width: width(sub + calls))
            }
        }
        .frame(height: AppConstants.Usage.barHeight)
        .help("전체 토큰 \(TokenCount.short(main + sub + calls)): 본 대화 \(TokenCount.short(main))" + (sub > 0 ? ", 서브에이전트 \(TokenCount.short(sub))" : "")
            + (calls > 0 ? ", 교차 확인·council \(TokenCount.short(calls))" : ""))
        .accessibilityHidden(true)
    }
}
