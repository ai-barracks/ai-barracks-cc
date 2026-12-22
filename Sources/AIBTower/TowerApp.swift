import AIBShared
import AppKit
import SwiftUI

struct TowerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = BoardStore()

    var body: some Scene {
        Window(TowerInfo.name, id: "board") {
            BoardView(store: store).task { store.start() }
        }
        .defaultSize(width: 820, height: 760)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("새로 읽기") { Task { await store.refresh() } }.keyboardShortcut("r")
                Button("모두 확인함") { store.markLooked(store.board.changes) }.keyboardShortcut("k", modifiers: [.command, .shift])
                    .disabled(store.board.changes.isEmpty)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The board keeps its count on the Dock icon while the window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }
    func applicationWillTerminate(_: Notification) { BoundedProcess.shutdown() }
}
