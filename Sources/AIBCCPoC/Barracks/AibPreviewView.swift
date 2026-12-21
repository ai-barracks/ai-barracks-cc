import SwiftUI

/// What `aib init|sync --dry-run --json` would do: counts, the files it
/// creates or changes, and — for a new barrack — what the agent reads at
/// the start of a session (RFC v1.9 §8.2, §8.4).
struct AibPreviewView: View {
    let preview: AibPreview
    /// The purpose, done criteria, policy line and common prompt (new barrack).
    var showsAgentView = true
    @State private var showsProtocol = false
    @State private var showsAllFiles = false

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            Text("새로 생성 \(preview.summary.create) · 갱신 \(preview.summary.update) · 유지 \(preview.summary.keep)")
                .font(Tokens.Font.bodyMedium)
            let changes = preview.changes
            if changes.isEmpty {
                Text("바뀌는 파일이 없습니다").font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            } else {
                ForEach(showsAllFiles ? changes : Array(changes.prefix(8))) { file in
                    HStack(spacing: Tokens.Spacing.s) {
                        Text(file.action == .create ? "생성" : "갱신")
                            .font(Tokens.Font.meta).foregroundStyle(file.action == .create ? Tokens.green : Tokens.orange)
                            .frame(width: 28, alignment: .leading)
                        Text(file.path).font(.system(size: 11).monospaced()).lineLimit(1).truncationMode(.middle)
                    }
                }
                if changes.count > 8 {
                    Button(showsAllFiles ? "접기" : "그 밖에 \(changes.count - 8)개") { showsAllFiles.toggle() }
                        .buttonStyle(.link).font(Tokens.Font.meta)
                }
            }
            if preview.claudeSettingsChanged {
                Label(".claude/settings.json — Claude의 승인 방식·자동 메모리 설정이 이 배럭에 들어갑니다", systemImage: "gearshape")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textSecondary)
            }
            if let git = preview.git {
                let line = git.summary
                Label(line.text, systemImage: "arrow.triangle.branch")
                    .font(Tokens.Font.meta).foregroundStyle(line.warning ? Tokens.orange : Tokens.textSecondary)
                    .textSelection(.enabled)
            }
            if preview.growthPolicy.updateAvailable && preview.growthPolicy.after == "legacy" {
                Label("GROWTH.md의 교정 정책이 옛 문구입니다 — '교정 정책 업데이트'를 고르면 바꿉니다(선택)", systemImage: "arrow.triangle.2.circlepath")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.orange)
            }
            if showsAgentView { agentView }
        }
    }

    private var agentView: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.xs) {
            Divider().padding(.vertical, Tokens.Spacing.xs)
            Text("에이전트가 세션 시작 때 읽는 것").font(Tokens.Font.meta.weight(.semibold)).foregroundStyle(Tokens.textSecondary)
            LabeledContent("목적 · SOUL.md") {
                Text(preview.soul.purpose ?? "(미정)").foregroundStyle(preview.soul.purpose == nil ? Tokens.textTertiary : Tokens.textPrimary)
            }
            .font(Tokens.Font.meta)
            if let check = preview.agent.check, !check.isEmpty {
                LabeledContent("확인 명령 · agent.yaml") { Text(check).monospaced() }.font(Tokens.Font.meta)
            }
            if !preview.soul.doneCriteria.isEmpty {
                LabeledContent("완료 기준 · SOUL.md") {
                    VStack(alignment: .trailing, spacing: 2) {
                        ForEach(Array(preview.soul.doneCriteria.enumerated()), id: \.offset) { Text("· " + $0.element) }
                    }
                }
                .font(Tokens.Font.meta)
            }
            Text(preview.promptPreview.policyLine).font(.system(size: 11).monospaced()).foregroundStyle(Tokens.textSecondary)
                .textSelection(.enabled)
            DisclosureGroup("공통 프롬프트 · CLAUDE.md / AGENTS.md / GEMINI.md", isExpanded: $showsProtocol) {
                ScrollView {
                    Text(preview.promptPreview.protocol).font(.system(size: 11).monospaced())
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 180)
            }
            .font(Tokens.Font.meta)
        }
    }
}

/// The barrack's approval policy beside the New Agent buttons (RFC v1.9 §8.7).
struct ApprovalBadge: View {
    let approval: Approval

    var body: some View {
        Label("승인: \(approval.label)", systemImage: approval == .all ? "hand.raised.fill" : "hand.raised")
            .font(Tokens.Font.meta)
            .foregroundStyle(approval == .all ? Tokens.orange : Tokens.textSecondary)
            .lineLimit(1)
            .fixedSize()
            .help("agent.yaml approval: \(approval.rawValue) — \(approval.detail)")
    }
}
