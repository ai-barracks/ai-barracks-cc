import Foundation

/// NV-01d: a terminal picked while a document is being edited asks first,
/// wherever the terminal is (the toolbar's menu, the agent list).
@MainActor
enum EditMoveTests {
    static func run() async -> [TestResult] {
        [await NoticeTests.test("NV-01d", "편집 중 터미널을 고르면 화면 안·밖 모두 한 번 묻고, 그사이 닫힌 칸이면 편집을 그대로 둠", picking)]
    }

    private static func picking(_ directory: URL) async -> [String] {
        let here = NoticeTests.barrack("here", in: directory)
        let model = WorkspaceModel(barracks: [here], daemon: nil)
        defer { model.panes.map(\.id).forEach { model.closePane(id: $0) } }
        for _ in 0 ..< 2 { _ = model.launchAgent(.terminal, skipPermissions: false) }
        model.setLayout(.single)
        guard model.panes.count == 2, model.layout.paneCount == 1 else { return ["setup: \(model.panes.count) terminals"] }
        var failures: [String] = []
        for (what, index, closes) in [("on screen", 0, false), ("off screen", 1, false), ("on screen, closed meanwhile", 0, true)] {
            let pane = model.panes[index], revision = model.discardRevision
            (model.destination, model.editInProgress) = (.files, true)
            model.selectPane(id: pane.id)
            if model.destination != .files || !model.editInProgress || !model.isConfirmingNavigation { failures.append("\(what): did not ask") }
            if closes { model.closePane(id: pane.id) }
            model.confirmNavigation()
            let moved = model.destination == .sessions && !model.editInProgress && model.discardRevision == revision + 1 && model.panes.first?.id == pane.id
            let stayed = model.destination == .files && model.editInProgress && model.discardRevision == revision
            if closes ? !stayed : !moved { failures.append("\(what): \(model.destination), edit \(model.editInProgress), discarded \(model.discardRevision - revision)") }
            if model.isConfirmingNavigation { failures.append("\(what): asked twice") }
            model.cancelNavigation()
        }
        return failures
    }
}
