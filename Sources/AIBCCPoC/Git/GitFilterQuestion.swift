import SwiftUI

/// Shown instead of the repository when its settings name commands that
/// reading the status would run. Names only: a value may hold a secret.
struct GitFilterQuestion: View {
    let question: GitRepository.Question
    let allow: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("이 저장소의 설정에 명령이 있습니다", systemImage: "exclamationmark.shield")
        } description: {
            VStack(spacing: Tokens.Spacing.m) {
                VStack(spacing: 2) {
                    ForEach(Array(Self.shown(question.names).enumerated()), id: \.offset) { _, name in
                        Text(name).font(.system(size: 12).monospaced()).foregroundStyle(Tokens.textPrimary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Text("상태를 볼 때마다 이 명령이 실행됩니다. 값에는 비밀이 있을 수 있어 보이지 않습니다. 설정이 바뀌면 다시 묻지만, 명령이 부르는 스크립트의 내용이 바뀌는 것은 알지 못합니다.")
                VStack(spacing: 2) {
                    Text("값은 터미널에서 볼 수 있습니다.")
                    Text(Self.command).font(.system(size: 11).monospaced()).textSelection(.enabled)
                }
                .font(Tokens.Font.meta)
            }
            .frame(maxWidth: 460)
        } actions: {
            Button("허용하고 열기", action: allow)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    static let command = "git config --get-regexp '^(filter|lfs)'"

    /// The names come from the folder: one line each, not too long, not too many.
    static func shown(_ names: [String]) -> [String] {
        let limit = AppConstants.Git.visibleFilters
        return names.prefix(limit).map { ShownLine.of($0) } + (names.count > limit ? ["외 \(names.count - limit)개"] : [])
    }
}
