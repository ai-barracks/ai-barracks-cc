import AppKit
import SwiftUI

/// Screens for visual review (explicit suite `--selftest-only=gallery`):
/// every destination and inspector tab of the selected barrack, set
/// programmatically and captured (needs scripts/capture-watcher.sh).
@MainActor
struct GallerySuite {
    let harness: SelfTestHarness

    func run() async -> [TestResult] {
        let start = ContinuousClock.now
        let workspace = harness.workspace
        var captures: [String] = []
        // AIBCC_GALLERY_FRAME=full: the screen's whole visible frame (how a
        // wide window uses its width, 2026-11-09 feedback).
        if ProcessInfo.processInfo.environment["AIBCC_GALLERY_FRAME"] == "full",
           let window = harness.window, let screen = window.screen ?? NSScreen.main {
            window.setFrame(screen.visibleFrame, display: true)
            await harness.pause(.seconds(1))
        }
        workspace.isArtifactPanelVisible = true
        for destination in Destination.allCases {
            workspace.destination = destination
            // Files with something to look at: a document inside a folder.
            if destination == .files, let barrack = workspace.selectedBarrack {
                let folders = FileTree.children(of: barrack.url, showHidden: false).filter(\.isDirectory)
                let document = folders.lazy.flatMap { FileTree.children(of: $0.url, showHidden: false) }
                    .first { FileTree.kind(of: $0.url) == .markdown }
                if let document { workspace.fileBrowser.open(document.url, in: barrack) }
            }
            await harness.pause(.seconds(2))
            if let image = await harness.requestCapture(label: "gallery-\(destination.rawValue)") {
                captures.append(image.lastPathComponent)
            }
            // The same tree ordered by modified date, newest first.
            if destination == .files {
                UserDefaults.standard.set(FileOrder.Key.modified.rawValue, forKey: AppConstants.Files.sortKeyKey)
                UserDefaults.standard.set(false, forKey: AppConstants.Files.sortAscendingKey)
                await harness.pause(.seconds(1))
                if let image = await harness.requestCapture(label: "gallery-files-by-date") { captures.append(image.lastPathComponent) }
                UserDefaults.standard.removeObject(forKey: AppConstants.Files.sortKeyKey)
                UserDefaults.standard.removeObject(forKey: AppConstants.Files.sortAscendingKey)
            }
        }
        // Live sessions in History: where each is open (2.13).
        if let barrack = workspace.selectedBarrack {
            for session in workspace.liveness.sessions(of: barrack.id).prefix(4) {
                workspace.show(session: session.id, in: barrack.id)
                await harness.pause(.seconds(3))
                if let image = await harness.requestCapture(label: "gallery-place-\(session.id)") { captures.append(image.lastPathComponent) }
            }
            if let left = workspace.liveness.moved[barrack.id]?.keys.sorted().first {
                workspace.show(session: left, in: barrack.id)
                await harness.pause(.seconds(2))
                if let image = await harness.requestCapture(label: "gallery-place-moved") { captures.append(image.lastPathComponent) }
            }
        }
        // The 주의 list as its popover shows it, in a window of its own.
        let list = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 364, height: 520), styleMask: [.titled], backing: .buffered, defer: false)
        list.isReleasedWhenClosed = false
        list.contentView = NSHostingView(rootView: AttentionPopover(workspace: workspace) {}.background(Tokens.work))
        list.orderFront(nil)
        await harness.pause(.seconds(1))
        if let image = await harness.requestCapture(label: "gallery-attention-list", of: list) { captures.append(image.lastPathComponent) }
        list.close()
        // P01: more terminals than slots, with the agent list beside them.
        // Each titles its screen, as an agent does with what it is on.
        let many = (1 ... 6).compactMap {
            workspace.runInPane(title: "gallery \($0)", command: "printf '\\033]0;%s\\007' '갤러리 작업 \($0) 진행 중'; sleep 120")
        }
        workspace.setLayout(.quad)
        workspace.destination = .sessions
        await harness.pause(.seconds(2))
        if let image = await harness.requestCapture(label: "gallery-agents-many") { captures.append(image.lastPathComponent) }
        // A held terminal brought up: the list keeps its order.
        if let held = workspace.panes.dropFirst(workspace.layout.paneCount).last {
            workspace.selectPane(id: held.id)
            await harness.pause(.seconds(2))
            if let image = await harness.requestCapture(label: "gallery-agents-selected") { captures.append(image.lastPathComponent) }
        }
        many.forEach { workspace.closePane(id: $0.id) }
        if let window = harness.window {
            workspace.isPalettePresented = true
            await harness.pause(.seconds(1))
            EventSynthesizer.type("ghostty", in: window)
            await harness.pause(.seconds(2))
            if let image = await harness.requestCapture(label: "gallery-palette") { captures.append(image.lastPathComponent) }
            workspace.isPalettePresented = false
            await harness.pause(.milliseconds(500))
        }
        if let barrack = workspace.selectedBarrack {
            for name in ["RULES.md", "SOUL.md", "GROWTH.md", "agent.yaml"] {
                workspace.destination = .rules
                await harness.pause(.milliseconds(500))
                workspace.pendingDocument = barrack.url.appendingPathComponent(name)
                workspace.pendingStructuredEdit = true
                await harness.pause(.seconds(2))
                if let image = await harness.requestCapture(label: "gallery-form-\(name)") { captures.append(image.lastPathComponent) }
                workspace.pendingStructuredEdit = false
            }
        }
        workspace.destination = .skills
        await harness.pause(.seconds(1))
        workspace.pendingStructuredEdit = true
        await harness.pause(.seconds(2))
        if let image = await harness.requestCapture(label: "gallery-skill-editor") { captures.append(image.lastPathComponent) }
        workspace.pendingStructuredEdit = false
        workspace.destination = .history
        await harness.pause(.seconds(2))
        if let image = await harness.requestCapture(label: "gallery-history") { captures.append(image.lastPathComponent) }
        captures += await startSheets()
        workspace.destination = .sessions
        return [.make("GL-01", "화면 갤러리 \(captures.count)장 — 육안 검토", status: .unverified,
                      evidence: ["captures": captures.joined(separator: ", ")], startedAt: start)]
    }

    /// A barrack from elsewhere that brings commands of its own.
    static func commandFolder(at folder: URL) {
        let hook = #"[{"hooks":[{"type":"command","command":"true"}]}]"#
        let files = ["agent.yaml": "name: shared_project\ncheck: \"npm test\"\n", "scripts/council.sh": "true\n",
                     ".claude/settings.json": #"{"hooks":{"SessionStart":\#(hook),"PreToolUse":\#(hook),"Stop":\#(hook)}}"#,
                     ".mcp.json": #"{"mcpServers":{"github":{},"postgres":{}}}"#]
        for (name, text) in files {
            let file = folder.appendingPathComponent(name)
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: file)
        }
    }

    /// The sheets that start an agent (2.12: the same options in both), each in
    /// a window of its own. Nothing is started.
    private func startSheets() async -> [String] {
        let workspace = harness.workspace
        var captures: [String] = []
        func capture(_ label: String, _ size: NSSize, _ view: some View) async {
            let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 120, y: 120), size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view.background(Tokens.work))
            window.orderFront(nil)
            await harness.pause(.seconds(4))  // Continue reads its evidence from aib
            if let image = await harness.requestCapture(label: label, of: window) { captures.append(image.lastPathComponent) }
            window.close()
        }
        await capture("gallery-new-agent", NSSize(width: 420, height: 340), NewAgentSheet(workspace: workspace))
        if let barrack = workspace.selectedBarrack, let session = SessionRecords.list(barrackPath: barrack.path).first {
            await capture("gallery-continue", NSSize(width: AppConstants.Handoff.sheetWidth, height: AppConstants.Handoff.sheetHeight),
                          HandoffSheet(workspace: workspace, target: HandoffTarget(sessionID: session.id, client: "claude"), barrack: barrack.path))
        }
        // 2.14: what a folder can run, before it is added and before its status is read.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aibcc-gallery-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        Self.commandFolder(at: folder)
        await capture("gallery-add-barrack", NSSize(width: 600, height: 420), AddBarrackSheet(workspace: workspace, path: folder.path))
        await capture("gallery-git-question", NSSize(width: 620, height: 460),
                      GitFilterQuestion(question: .init(names: ["filter.redact.clean", "filter.redact.process"], fingerprint: "")) {})
        return captures
    }
}
