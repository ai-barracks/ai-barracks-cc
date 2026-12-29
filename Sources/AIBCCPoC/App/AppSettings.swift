import AppKit
import GhosttyTerminal
import SwiftUI

/// User settings (v1 TerminalSettings + System info parity). Self-tests
/// always run on the defaults so a user's choice cannot skew a result.
enum AppSettings {
    static let fontSizeKey = "terminalFontSize"
    static let cursorKey = "terminalCursorStyle"
    static let fontFamilyKey = "terminalFontFamily"
    static let appearanceKey = "appearance"
    static let fontSizeRange: ClosedRange<Double> = 10...24
    /// v1 TerminalSettings lineHeight: 1.0–2.0 in steps of 0.1 (P04).
    static let lineHeightKey = "terminalLineHeight"
    static let lineHeightRange: ClosedRange<Double> = 1.0...2.0
    static let lineHeightStep = 0.1
    /// The first-run sheet (new barrack defaults, aib 1.9.0) was shown once.
    static let firstRunShownKey = "firstRunDefaultsShown"
    /// Notifications name the session's task (on unless turned off).
    static let noticeTaskKey = "noticeShowsTask"

    static func showsTaskInNotices(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: noticeTaskKey) as? Bool ?? true
    }

    struct Terminal: Equatable {
        var fontSize = Double(AppConstants.Terminal.fontSize)
        var cursor = TerminalCursorStyle.block
        var fontFamily = ""
        var lineHeight = 1.0
    }

    static func clampedLineHeight(_ value: Double) -> Double {
        let stepped = (value / lineHeightStep).rounded() * lineHeightStep
        return min(max(stepped, lineHeightRange.lowerBound), lineHeightRange.upperBound)
    }

    static var isSelfTest: Bool { CommandLine.arguments.contains { $0.hasPrefix("--selftest") } }

    static func terminal(_ defaults: UserDefaults = .standard) -> Terminal {
        guard !isSelfTest else { return Terminal() }
        let size = defaults.object(forKey: fontSizeKey) as? Double ?? Double(AppConstants.Terminal.fontSize)
        return Terminal(fontSize: min(max(size, fontSizeRange.lowerBound), fontSizeRange.upperBound),
                        cursor: TerminalCursorStyle(rawValue: defaults.string(forKey: cursorKey) ?? "") ?? .block,
                        fontFamily: defaults.string(forKey: fontFamilyKey) ?? "",
                        lineHeight: clampedLineHeight(defaults.object(forKey: lineHeightKey) as? Double ?? 1.0))
    }

    /// "system" follows macOS; "light"/"dark" force the window appearance.
    @MainActor
    static func applyAppearance(_ defaults: UserDefaults = .standard) {
        switch defaults.string(forKey: appearanceKey) {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }

    static var monospacedFamilies: [String] {
        NSFontManager.shared.availableFontFamilies.filter { family in
            NSFont(name: family, size: 13).map { $0.isFixedPitch } ?? false
        }
    }
}

struct SettingsView: View {
    let workspace: WorkspaceModel
    @AppStorage(AppSettings.fontSizeKey) private var fontSize = Double(AppConstants.Terminal.fontSize)
    @AppStorage(AppSettings.cursorKey) private var cursor = TerminalCursorStyle.block.rawValue
    @AppStorage(AppSettings.fontFamilyKey) private var fontFamily = ""
    @AppStorage(AppSettings.lineHeightKey) private var lineHeight = 1.0
    @AppStorage(AppSettings.appearanceKey) private var appearance = "system"
    @AppStorage(AppConstants.Daemon.keepSessionsOnQuitKey) private var keepSessions = true
    @State private var aibVersion = "확인 중…"

    var body: some View {
        Form {
            Section("터미널") {
                Stepper("글꼴 크기 \(Int(fontSize))pt", value: $fontSize, in: AppSettings.fontSizeRange)
                Stepper("줄 간격 \(String(format: "%.1f", lineHeight))", value: $lineHeight,
                        in: AppSettings.lineHeightRange, step: AppSettings.lineHeightStep)
                Picker("커서", selection: $cursor) {
                    Text("블록").tag("block"); Text("막대").tag("bar"); Text("밑줄").tag("underline")
                }
                Picker("글꼴", selection: $fontFamily) {
                    Text("기본 (권장)").tag("")
                    ForEach(AppSettings.monospacedFamilies, id: \.self) { Text($0).tag($0) }
                }
                Text("한글 글꼴을 고정폭 글꼴 대신 지정하면 영문 칸 폭이 넓어질 수 있습니다.")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
            }
            Section("화면") {
                Picker("모드", selection: $appearance) {
                    Text("시스템").tag("system"); Text("라이트").tag("light"); Text("다크").tag("dark")
                }
            }
            Section("세션") {
                Toggle("앱 종료 시 세션 유지", isOn: $keepSessions).disabled(workspace.daemon == nil)
            }
            NoticeSettingsSection()
            Section {
                Button("기본값과 이 Mac의 상태 보기…") { workspace.isFirstRunPresented = true }
            } header: {
                Text("새 배럭 기본값")
            } footer: {
                Text("새로 만드는 배럭의 실행 전 승인·Claude 자동 메모리 첫 값(aib defaults). 기존 배럭은 각자의 설정을 씁니다.")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
            }
            ActivationSettingsSection(scheduler: workspace.activation)
            V1ImportSection(workspace: workspace)
            Section {
                ForEach(ProviderProfiles.clients) { ProviderProfileRow(client: $0) }
            } header: {
                Text("모델 프로필 (새 세션)")
            } footer: {
                Text("⌘N으로 여는 새 세션에만 적용(aib start --model/--effort). 목록 조회는 모델 요청을 보내지 않습니다 — Codex는 설치된 CLI·계정이 알리는 목록, Claude는 문서상 alias이며 실제 지원 여부는 CLI가 확인합니다.")
                    .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
            }
            ShortcutSettingsSection()
            UpdateSettingsSection()
            Section("정보") {
                LabeledContent("AIBCC", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")
                LabeledContent("aib CLI", value: aibVersion)
                LabeledContent("PTY", value: workspace.daemon == nil ? "앱 소유(exec)" : "데몬(세션 유지)")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .onChange(of: fontSize) { workspace.applySettings() }
        .onChange(of: cursor) { workspace.applySettings() }
        .onChange(of: fontFamily) { workspace.applySettings() }
        .onChange(of: lineHeight) { workspace.applySettings() }
        .onChange(of: appearance) { AppSettings.applyAppearance() }
        .task {
            let path = workspace.selectedBarrack?.path ?? NSHomeDirectory()
            let output = await AibShell.run("aib version", in: path).trimmingCharacters(in: .whitespacesAndNewlines)
            aibVersion = output.isEmpty ? "찾을 수 없음 (PATH)" : output
        }
    }
}

private struct NoticeSettingsSection: View {
    @AppStorage(AppSettings.noticeTaskKey) private var showsTask = true

    var body: some View {
        Section {
            Toggle("알림에 작업 이름 표시", isOn: $showsTask)
        } header: {
            Text("알림")
        } footer: {
            Text("끄면 세션 ID가 나옵니다. 잠금 화면이나 화면 공유에 작업 이름이 보이는 것이 걱정될 때 끄세요.")
                .font(Tokens.Font.meta).foregroundStyle(Tokens.textTertiary)
        }
    }
}
