import SwiftUI

/// History ▸ session: the check command aib ran for it (aib 1.14 `aib check
/// run`) and a button to run it now. The exit code judges, not the agent:
/// for an active session aib writes the result to its Check; an ended
/// (sealed) session file is left as it is and only the record changes.
struct CheckRunControl: View {
    let barrack: String
    let sessionID: String
    let check: DoneCheck
    let ended: Bool
    /// History's record for this session (it re-reads after a run).
    let run: CheckRun?
    var onChange: () -> Void = {}
    /// agent.yaml `check` ("" when unset; nil until read).
    @State private var command: String?
    @State private var running = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let run {
                HStack(spacing: Tokens.Spacing.s) {
                    Text("aib 실행").font(Tokens.Font.meta).foregroundStyle(color(run))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(color(run).opacity(0.5)))
                        .fixedSize()
                    Text("`\(run.command)` → \(run.word) · \(run.summary)")
                        .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
                        .lineLimit(1).truncationMode(.middle).help(run.help)
                    if !run.wrote(check) {
                        Text(check.result == nil ? "Check에는 아직 결과 없음" : "Check는 에이전트가 다시 씀")
                            .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                            .help("세션의 Check 줄이 aib가 적은 줄과 다릅니다. 칩은 에이전트가 적은 Check를 보여 줍니다.")
                    }
                }
                if !run.tail.isEmpty {
                    DisclosureGroup("출력 끝") {
                        ScrollView(.horizontal) {
                            Text(run.tail).font(.system(size: 10.5).monospaced()).foregroundStyle(Tokens.textSecondary)
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 160)
                    }
                    .font(Tokens.Font.meta)
                }
            }
            if let command, !command.isEmpty {
                HStack(spacing: Tokens.Spacing.s) {
                    if running {
                        ProgressView().controlSize(.small)
                        Text("확인 명령 실행 중… (최대 \(AppConstants.CheckRun.aibTimeout / 60)분)")
                            .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
                    } else {
                        Button(run == nil ? "확인 명령 실행" : "다시 실행") { Task { await start() } }
                            .controlSize(.small)
                            .help(ended
                                  ? "aib가 `\(command)`을 돌리고 종료 코드로 판정합니다. 끝난 세션이라 세션 파일은 바꾸지 않고 실행 기록만 남깁니다."
                                  : "aib가 `\(command)`을 돌리고 종료 코드로 판정해 이 세션의 Check에 적습니다.")
                    }
                    if let failure {
                        Text(failure).font(Tokens.Font.meta).foregroundStyle(Tokens.red).lineLimit(1).help(failure)
                    }
                }
            }
        }
        .task(id: barrack) { command = CheckRunClient.configuredCommand(barrack) }
    }

    private func start() async {
        running = true
        failure = nil
        let result = await CheckRunClient.run(sessionID: sessionID, in: barrack)
        running = false
        switch result {
        case .success: onChange()
        case let .failure(error): failure = error.message
        }
    }

    private func color(_ run: CheckRun) -> Color {
        run.result == .pass ? Tokens.green : Tokens.red
    }
}
