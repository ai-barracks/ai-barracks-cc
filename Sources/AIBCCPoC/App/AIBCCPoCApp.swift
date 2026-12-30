import AppKit
import SwiftUI

@main
struct AIBCCPoCApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var workspace = {
        // A self-test probe child runs its check and exits before anything else.
        SelfTestProbe.runIfRequested()
        SingleInstance.enforce()
        return WorkspaceModel()
    }()
    @AppStorage(AppConstants.Daemon.keepSessionsOnQuitKey) private var keepSessionsOnQuit = true
    @State private var artifacts = ArtifactStore()

    var body: some Scene {
        // Single window: panes own their native views, which cannot live in
        // two view hierarchies at once (Codex review r2 #10).
        Window("AIBCC Swift PoC", id: "main") {
            MainView(workspace: workspace, artifacts: artifacts)
                .frame(
                    minWidth: AppConstants.Layout.minWindowWidth,
                    minHeight: AppConstants.Layout.minWindowHeight
                )
                .onOpenURL { workspace.open(link: $0) }
        }
        // The terminal is the main work surface (P0): open wide enough for a
        // readable single pane next to the sidebar and the artifact panel.
        .defaultSize(width: AppConstants.Layout.defaultWindowWidth, height: AppConstants.Layout.defaultWindowHeight)
        .commands {
            // SwiftUI's default pasteboard items stay disabled when the first
            // responder is an AppKit view (the terminal), and a disabled
            // item still swallows its shortcut: Cmd+V never reached the
            // terminal (self-test IN-07, 2026-10-31). Forward to the first
            // responder instead — terminal or document viewer.
            CommandGroup(replacing: .pasteboard) {
                ResponderCommand(title: "잘라내기", selector: #selector(NSText.cut(_:)), key: "x")
                ResponderCommand(title: "복사하기", selector: #selector(NSText.copy(_:)), key: "c")
                ResponderCommand(title: "붙여넣기", selector: #selector(NSText.paste(_:)), key: "v")
                ResponderCommand(title: "전체 선택", selector: #selector(NSText.selectAll(_:)), key: "a")
            }
            // Every key below is the user's (Settings → 단축키); the menus
            // show it, ShortcutCenter runs it by key position.
            CommandGroup(after: .appInfo) {
                Button("업데이트 확인…") { Task { await workspace.checkForUpdates() } }
            }
            CommandGroup(after: .newItem) {
                ShortcutMenuItem(action: .palette, workspace: workspace, title: "명령·검색…")
            }
            CommandMenu("에이전트") {
                ForEach([ShortcutAction.newAgent, .newTerminal, .nextAttention, .acknowledgeFinished, .council, .learning]) {
                    ShortcutMenuItem(action: $0, workspace: workspace)
                }
                Divider()
                // The agent's session-end protocol, then the close; again
                // while pending: keep the terminal.
                ShortcutMenuItem(action: .wrapUp, workspace: workspace)
                ShortcutMenuItem(action: .closeTerminal, workspace: workspace)
                Divider()
                Toggle("앱 종료 시 세션 유지", isOn: $keepSessionsOnQuit)
                    .disabled(workspace.daemon == nil)
                Button("세션 모두 종료…") { workspace.confirmEndAllSessions() }
                    .disabled(workspace.daemon == nil)
            }
            CommandMenu("레이아웃") {
                ForEach([ShortcutAction.layoutSingle, .layoutDouble, .layoutTwoRows, .layoutQuad]) {
                    ShortcutMenuItem(action: $0, workspace: workspace)
                }
                Divider()
                ForEach([ShortcutAction.focusNextPane, .focusPreviousPane, .toggleOutputs, .toggleAgentList]) {
                    ShortcutMenuItem(action: $0, workspace: workspace)
                }
                Divider()
                Button("입력 호출 로그 저장 (IME fixture)") {
                    if let file = workspace.exportInputCallLogs() {
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    }
                }
                .keyboardShortcut("l", modifiers: [.command, .option, .shift])
            }
            CommandMenu("이동") {
                ForEach(ShortcutAction.allCases.filter { $0.destination != nil }) {
                    ShortcutMenuItem(action: $0, workspace: workspace)
                }
                Divider()
                ShortcutMenuItem(action: .nextBarrack, workspace: workspace)
                ShortcutMenuItem(action: .previousBarrack, workspace: workspace)
                Divider()
                Button("토큰 사용량…") { workspace.isUsageSheetPresented = true }
            }
        }
        // v1 tray parity: the app stays here when its window closes, so
        // notices and health checks keep running; Quit ends it.
        Settings {
            SettingsView(workspace: workspace)
        }
        MenuBarExtra {
            MenuBarContent(workspace: workspace)
        } label: {
            let attention = workspace.liveness.attentionCount
            Image(systemName: attention > 0 ? "exclamationmark.circle.fill" : "square.grid.2x2")
        }
    }
}

private struct MenuBarContent: View {
    let workspace: WorkspaceModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text("주의 \(workspace.liveness.attentionCount) · 작업 중 \(workspace.liveness.workingCount)")
        Button("AIBCC 열기") { show() }
        Button("다음 주의 항목으로") { show(); workspace.goToNextAttention() }
            .disabled(workspace.liveness.attentionCount == 0)
        Divider()
        Button("종료") { NSApp.terminate(nil) }
    }

    private func show() {
        openWindow(id: "main")
        NSApp.activate()
    }
}

/// Menu command that sends a standard action to the current first responder.
private struct ResponderCommand: View {
    let title: String
    let selector: Selector
    let key: KeyEquivalent

    var body: some View {
        Button(title) { NSApp.sendAction(selector, to: nil, from: nil) }
            .keyboardShortcut(key, modifiers: .command)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_: Notification) {
        guard !AppSettings.isSelfTest else { return }
        AppSettings.applyAppearance()
        // The PATH the user's terminal has, for agents and aib (UserShell).
        Task { await UserShell.resolve() }
    }

    /// Closing the window keeps the app in the menu bar (v1: tray). Self-
    /// tests still end with their window.
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        CommandLine.arguments.contains { $0.hasPrefix("--selftest") }
    }

    /// "앱 종료 시 세션 유지" off: end the shells with the app.
    func applicationWillTerminate(_: Notification) {
        // No child may start from here on, and none in flight outlives the app.
        BoundedProcess.shutdown()
        let keep = UserDefaults.standard.object(forKey: AppConstants.Daemon.keepSessionsOnQuitKey) as? Bool ?? true
        guard !keep, let socket = DaemonBackend.socketPath(for: CommandLine.arguments) else { return }
        DaemonBackend.shutdownSessions(at: socket)
    }
}

/// One app per user: two instances would share the daemon's saved layout
/// and treat each other's sessions as orphans (known issue #4). Self-test
/// runs use their own socket and are exempt.
enum SingleInstance {
    static func enforce(arguments: [String] = CommandLine.arguments) {
        let selfTest = arguments.contains { $0.hasPrefix("--selftest") }
        guard !selfTest, let id = Bundle.main.bundleIdentifier else { return }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        guard let other = others.first else { return }
        other.activate()
        exit(0)
    }
}
