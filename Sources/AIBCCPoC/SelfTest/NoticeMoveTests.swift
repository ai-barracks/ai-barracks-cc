import AppKit
import os
import SwiftUI
import UserNotifications

/// The 2.14 review: what a notice may name, and where a click on it leads when
/// the user, the session or an open edit has moved on meanwhile.
@MainActor
enum NoticeMoveTests {
    static func run() async -> [TestResult] {
        [await NoticeTests.test("NC-02d", "작업 이름이 들어가는 알림은 모두 설정을 따름(주의·Stale), 한 줄 60자", names),
         await NoticeTests.test("NC-02e", "터미널을 기다리는 동안 사용자가 옮기거나 다른 알림을 누르면 데려가지 않음", waiting),
         await NoticeTests.test("NC-02f", "편집 확인창이 뜬 사이 대상이 없어지면 편집도 버리지 않고 그대로", editing),
         await NoticeTests.test("NC-02g", "macOS가 넘긴 클릭이 모델까지 이어짐, 앱이 앞에 있어도 배너를 보임", delegate),
         await NoticeTests.test("NC-02h", "완료 알림을 누르면 주의 목록에서 고른 것처럼 확인한 것이 됨", acknowledged),
         await NoticeTests.test("AT-02b", "⌘⇧A는 History에서 실제로 고른 세션 다음으로, 기록을 열면 '세션 기록' 탭", history),
         await NoticeTests.test("AT-02c", "ID가 같은 세션이 두 배럭에 있어도 알림이 섞이거나 빠지지 않음", sameID)]
    }

    private static func place(_ model: WorkspaceModel) -> String {
        "\(model.selectedBarrack?.name ?? "") \(model.destination)" + (model.destination == .history ? " \(model.pendingSessionID ?? "")" : "")
    }

    // MARK: - NC-02d

    private static func names(_ directory: URL) async -> [String] {
        let here = NoticeTests.barrack("here", in: directory)
        let task = "급여 이체 오류\u{202E} 원인 찾기 " + String(repeating: "아주 긴 이름 ", count: 12)
        let old = Date(timeIntervalSinceNow: -3 * 3600 - 60)
        for (id, named) in [("s-named", task), ("s-new", "(pending)")] {
            NoticeTests.record(id, task: named, in: here)
            try? FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: here.path + "/sessions/\(id).md")
        }
        try? Data("| s-named | Claude Code | - | active | \(task) |\n| s-new | Codex | - | active | (pending) |\n| s-none | Codex | - | active |  |\n".utf8)
            .write(to: here.url.appendingPathComponent("SESSIONS.md"))
        NoticeTests.live("s-named", "blocked", in: here)
        let suite = "aibcc-notice-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return ["no scratch defaults"] }
        defer { defaults.removePersistentDomain(forName: suite) }
        var failures: [String] = []
        for (on, name) in [(true, ShownLine.of(task)), (false, "s-named")] {
            defaults.set(on, forKey: AppSettings.noticeTaskKey)
            let model = WorkspaceModel(barracks: [here], daemon: nil)
            model.notices.defaults = defaults
            model.announce(model.liveness.sessions(of: here.id).map { NewAttention(barrackID: here.id, session: $0) })
            await HealthMonitor(workspace: model, notices: model.notices).checkStale()
            let bodies = model.notices.notices.map(\.body)
            let expected = [name, "Claude Code idle 3h — \(name)", "Codex idle 3h — s-new"]
            if bodies != expected { failures.append("\(on ? "on" : "off"): \(bodies)") }
        }
        return failures
    }

    // MARK: - NC-02e

    private static func waiting(_ directory: URL) async -> [String] {
        // Two terminals that were there before the click.
        let known = { @MainActor (launch: NoticeTests.Launch, index: Int) in launch.model.noteFocused(launch.model.grids[launch.there.id]?.panes[index].id ?? UUID()) }
        let cases: [(what: String, expected: String, before: @MainActor (NoticeTests.Launch) -> Void, during: @MainActor (NoticeTests.Launch) async -> Void)] = [
            ("another screen", "here files", { _ in }, { $0.model.destination = .files }),
            ("another barrack", "there files", { _ in }, { ($0.model.selectedBarrackID, $0.model.destination) = ($0.there.id, .files) }),
            ("another terminal", "here sessions", { known($0, 0) }, { known($0, 1) }),
            ("a terminal just opened (⌘T)", "here sessions", { _ in }, {
                $0.model.perform(ShortcutAction.newTerminal)
                if let opened = $0.model.panes.last { $0.model.noteFocused(opened.id) }
            }),
            ("a newer click", "here history s-waiting", { NoticeTests.live("s-waiting", "blocked", in: $0.here) },
             { await $0.model.follow(NoticeTarget(barrackID: $0.here.id, sessionID: "s-waiting", wasRunning: true)) }),
            ("a newer click that leads nowhere", "here sessions", { _ in }, { $0.model.open(clicked: nil) }),
            ("the session ended", "here sessions", { _ in },
             { try? FileManager.default.removeItem(at: $0.there.url.appendingPathComponent("sessions/.live/s-agent.status")) }),
            // The window that opens gives a terminal the keyboard: nobody moved.
            ("the first focus of a launch", "there sessions", { _ in }, { known($0, 0) }),
        ]
        var failures: [String] = []
        for (index, one) in cases.enumerated() {
            guard let launch = NoticeTests.Launch(in: directory.appendingPathComponent("n\(index)")) else { failures.append("\(one.what): setup"); continue }
            defer { launch.backend.shutdownSessions() }
            one.before(launch)
            let meanwhile = Task {
                try? await Task.sleep(for: .milliseconds(20))
                let waited = place(launch.model) == "here sessions"
                await one.during(launch)
                return waited
            }
            // In the turn the app was made in: its terminals cannot have attached yet.
            await launch.model.follow(launch.target)
            if !(await meanwhile.value) { failures.append("\(one.what): did not wait") }
            if place(launch.model) != one.expected { failures.append("\(one.what): \(place(launch.model))") }
        }
        return failures
    }

    // MARK: - NC-02f

    private static func editing(_ directory: URL) async -> [String] {
        let (here, there) = (NoticeTests.barrack("here", in: directory), NoticeTests.barrack("there", in: directory))
        let file = there.url.appendingPathComponent("sessions/.live/s-waiting.status")
        var failures: [String] = []
        let cases: [(what: String, expected: String, edits: Bool, meanwhile: @MainActor (WorkspaceModel) -> Void)] = [
            ("the session ended", "here files", true, { _ in try? FileManager.default.removeItem(at: file) }),
            ("the barrack went", "here files", true, { $0.reloadRegistry([here]) }),
            ("a newer click that leads nowhere", "here files", true, { $0.open(clicked: nil) }),
            ("nothing changed", "there history s-waiting", false, { _ in }),
        ]
        for (one, toast) in cases.flatMap({ [($0, false), ($0, true)] }) {
            let what = "\(toast ? "toast" : "click"), \(one.what)"
            NoticeTests.live("s-waiting", "blocked", in: there)
            let model = WorkspaceModel(barracks: [here, there], daemon: nil)
            (model.selectedBarrackID, model.destination, model.editInProgress) = (here.id, .files, true)
            model.announce(model.liveness.sessions(of: there.id).map { NewAttention(barrackID: there.id, session: $0) })
            guard let notice = model.notices.notices.last else { return ["no notice"] }
            if toast { model.perform(notice) } else { model.open(clicked: notice.target) }
            for _ in 0 ..< 20 where !model.isConfirmingNavigation { try? await Task.sleep(for: .milliseconds(10)) }
            if !model.isConfirmingNavigation || place(model) != "here files" { failures.append("\(what): did not ask") }
            one.meanwhile(model)
            model.confirmNavigation()
            try? await Task.sleep(for: .milliseconds(30))
            if place(model) != one.expected { failures.append("\(what): \(place(model))") }
            if model.editInProgress != one.edits || model.discardRevision != (one.edits ? 0 : 1) { failures.append("\(what): the edit was \(one.edits ? "discarded" : "kept")") }
            if model.isConfirmingNavigation { failures.append("\(what): still asking") }
        }
        // Two clicks in one turn: the last one counts, though its task runs first.
        NoticeTests.live("s-waiting", "blocked", in: there)
        let model = WorkspaceModel(barracks: [here, there], daemon: nil)
        (model.selectedBarrackID, model.destination) = (here.id, .files)
        model.open(clicked: NoticeTarget(barrackID: there.id, sessionID: "s-waiting", wasRunning: true))
        model.open(clicked: nil)
        try? await Task.sleep(for: .milliseconds(50))
        if place(model) != "here files" { failures.append("two clicks at once: \(place(model))") }
        return failures
    }

    // MARK: - NC-02g

    /// What macOS hands the delegate, as far as it is read: an app cannot make
    /// a UNNotificationResponse. The request inside is a real one.
    private final class Handed: NSObject {
        @objc let request: UNNotificationRequest
        init(_ request: UNNotificationRequest) { self.request = request }
    }

    private final class HandedResponse: NSObject {
        @objc let actionIdentifier: String
        @objc let notification: Handed
        init(_ action: String, _ request: UNNotificationRequest) { (actionIdentifier, notification) = (action, Handed(request)) }
    }

    private static func delegate(_ directory: URL) async -> [String] {
        let (here, there) = (NoticeTests.barrack("here", in: directory), NoticeTests.barrack("there", in: directory))
        NoticeTests.live("s-waiting", "blocked", in: there)
        let model = WorkspaceModel(barracks: [here, there], daemon: nil)
        guard let delegate: any UNUserNotificationCenterDelegate = model.notices.responder else { return ["nobody hears a click"] }
        let center = UNUserNotificationCenter.current()
        var failures: [String] = []
        /// Hands over a click (or a dismissal) and gives the app a moment.
        func hand(_ action: String, _ notice: AppNotice) async -> String {
            (model.selectedBarrackID, model.destination) = (here.id, .files)
            let answered = OSAllocatedUnfairLock(initialState: false)
            let response = unsafeBitCast(HandedResponse(action, NoticeCenter.request(for: notice)), to: UNNotificationResponse.self)
            delegate.userNotificationCenter?(center, didReceive: response) { answered.withLock { $0 = true } }
            if !answered.withLock({ $0 }) { failures.append("macOS was not answered") }
            for _ in 0 ..< 20 where model.destination == .files { try? await Task.sleep(for: .milliseconds(25)) }
            return place(model)
        }
        model.announce(model.liveness.sessions(of: there.id).map { NewAttention(barrackID: there.id, session: $0) })
        guard let notice = model.notices.notices.last else { return ["no notice"] }
        let dismissed = await hand(UNNotificationDismissActionIdentifier, notice)
        if dismissed != "here files" || model.notices.notices.isEmpty { failures.append("a dismissal led to \(dismissed)") }
        let clicked = await hand(UNNotificationDefaultActionIdentifier, notice)
        if clicked != "there history s-waiting" { failures.append("a click led to \(clicked)") }
        if !model.notices.notices.isEmpty { failures.append("its toast stayed") }
        let sync = await hand(UNNotificationDefaultActionIdentifier, AppNotice(kind: .sync, title: "", body: "", actionLabel: nil, barrackID: nil, sessionID: nil))
        if sync != "here files" { failures.append("a notice of no session led to \(sync)") }
        let options = OSAllocatedUnfairLock<UNNotificationPresentationOptions?>(initialState: nil)
        let arriving = unsafeBitCast(Handed(NoticeCenter.request(for: notice)), to: UNNotification.self)
        delegate.userNotificationCenter?(center, willPresent: arriving) { answer in options.withLock { $0 = answer } }
        let shown = options.withLock { $0 }
        if shown != [.banner, .list, .sound] { failures.append("in front of the app: \(String(describing: shown))") }
        return failures
    }

    // MARK: - NC-02h

    private static func acknowledged(_ directory: URL) async -> [String] {
        let (here, there) = (NoticeTests.barrack("here", in: directory), NoticeTests.barrack("there", in: directory))
        for id in ["s-clicked", "s-toast"] { NoticeTests.live(id, "done", in: there) }
        NoticeTests.live("s-blocked", "blocked", in: there)
        let model = WorkspaceModel(barracks: [here, there], daemon: nil)
        let left = { model.attentionItems.map(\.session.id).sorted() }
        if left() != ["s-blocked", "s-clicked", "s-toast"] { return ["setup \(left())"] }
        for id in ["s-clicked", "s-blocked"] { await model.follow(NoticeTarget(barrackID: there.id, sessionID: id, wasRunning: true)) }
        var failures = left() == ["s-blocked", "s-toast"] ? [] : ["after the clicks: \(left())"]
        model.announce(model.liveness.sessions(of: there.id).filter { $0.id == "s-toast" }.map { NewAttention(barrackID: there.id, session: $0) })
        guard let toast = model.notices.notices.last else { return failures + ["no toast"] }
        model.perform(toast)
        for _ in 0 ..< 20 where left() != ["s-blocked"] { try? await Task.sleep(for: .milliseconds(10)) }
        if left() != ["s-blocked"] { failures.append("after the toast: \(left())") }
        return failures
    }

    // MARK: - AT-02b

    private static func history(_ directory: URL) async -> [String] {
        let here = NoticeTests.barrack("here", in: directory)
        let ids = ["claude-20261229-090300-aaaaaaaa", "claude-20261229-090200-bbbbbbbb", "claude-20261229-090100-cccccccc"]
        for (index, id) in ids.enumerated() {
            NoticeTests.live(id, "blocked", age: 10 * (index + 1), in: here)
            NoticeTests.record(id, task: "작업 \(index)", in: here)
        }
        let model = WorkspaceModel(barracks: [here], daemon: nil)
        var failures: [String] = []
        let next = { model.goToNextAttention()?.id ?? "none" }
        if next() != ids[0] { failures.append("not the first") }
        model.viewedRecord = SessionKey(barrackID: here.id, sessionID: ids[1])
        if next() != ids[2] { failures.append("not the one after the record the user picked") }
        model.viewedRecord = SessionKey(barrackID: here.id, sessionID: ids[1])
        model.historyShowsArchive = true
        if next() != ids[0] { failures.append("a record behind the output tab counts as looked at") }
        model.viewedRecord = SessionKey(barrackID: "/elsewhere", sessionID: ids[0])
        if next() != ids[0] { failures.append("another barrack's record counts as looked at") }
        let hit = SearchHit(barrackID: here.id, barrackName: "here", source: .session, title: ids[0], snippet: "", file: here.url)
        let ways: [(String, () -> Void)] = [
            ("⌘⇧A", { model.goToNextAttention() }), ("the record", { model.openSessionRecord(ids[0]) }), ("a search hit", { model.open(hit) }),
            ("a stale notice", { model.perform(AppNotice(kind: .stale, title: "", body: "", actionLabel: nil, barrackID: here.id, sessionID: ids[0])) }),
        ]
        for (what, go) in ways {
            (model.destination, model.historyShowsArchive) = (.files, true)
            go()
            if model.destination != .history || model.historyShowsArchive { failures.append("\(what): opened the output tab") }
        }
        return failures + (await picked(model, here, ids))
    }

    /// The real History screen, in a window nobody sees: what is picked in its
    /// list reaches the model; the newest one it shows by itself does not.
    private static func picked(_ model: WorkspaceModel, _ barrack: Barrack, _ ids: [String]) async -> [String] {
        (model.pendingSessionID, model.viewedRecord, model.historyShowsArchive) = (nil, nil, false)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: HistoryDestinationView(workspace: model, barrack: barrack))
        func table(_ view: NSView?) -> NSTableView? { (view as? NSTableView) ?? view?.subviews.lazy.compactMap { table($0) }.first }
        func wait(_ condition: () -> Bool) async -> Bool {
            for _ in 0 ..< 80 {
                window.contentView?.layoutSubtreeIfNeeded()
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return false
        }
        guard await wait({ table(window.contentView).map { $0.numberOfRows == ids.count && $0.selectedRow == 0 } ?? false }), let list = table(window.contentView)
        else { return ["the list did not show: \(table(window.contentView)?.numberOfRows ?? -1)"] }
        var failures = model.viewedRecord == nil ? [] : ["the newest record counts as picked"]
        list.selectRowIndexes([1], byExtendingSelection: false)
        let reached = await wait { model.viewedRecord == SessionKey(barrackID: barrack.id, sessionID: ids[1]) }
        if !reached { failures.append("a pick did not reach the model: \(String(describing: model.viewedRecord))") }
        // Back to the row that was only shown at first: this time it is picked.
        list.selectRowIndexes([0], byExtendingSelection: false)
        let returned = await wait { model.viewedRecord == SessionKey(barrackID: barrack.id, sessionID: ids[0]) }
        if !returned { failures.append("a pick of the first row: \(String(describing: model.viewedRecord))") }
        model.openSessionRecord(ids[2])
        let opened = await wait { list.selectedRow == 2 && model.viewedRecord?.sessionID == ids[2] }
        if !opened { failures.append("an opened record: row \(list.selectedRow), \(String(describing: model.viewedRecord))") }
        return failures
    }

    // MARK: - AT-02c

    private static func sameID(_ directory: URL) async -> [String] {
        let (here, copy) = (NoticeTests.barrack("here", in: directory), NoticeTests.barrack("copy", in: directory))
        for (barrack, name) in [(here, "원본 작업"), (copy, "사본 작업")] {
            for id in ["s-first", "s-both"] {
                NoticeTests.record(id, task: name, in: barrack)
                NoticeTests.live(id, "working", in: barrack)
            }
        }
        let model = WorkspaceModel(barracks: [here, copy], daemon: nil)
        guard let defaults = UserDefaults(suiteName: "aibcc-notice-\(UUID().uuidString)") else { return ["no scratch defaults"] }
        model.notices.defaults = defaults
        var failures: [String] = []
        /// The notices one look at the live files makes.
        func look() -> [String] {
            model.notices.notices.map(\.id).forEach(model.notices.dismiss)
            model.liveness.refresh()
            return model.notices.notices.map { "\($0.title) / \($0.body) / \($0.target?.barrackID == here.id ? "here" : "copy")" }.sorted()
        }
        let (ours, theirs) = ("here: 입력 대기 / 원본 작업 / here", "copy: 입력 대기 / 사본 작업 / copy")
        NoticeTests.live("s-first", "blocked", in: here)
        let first = look()
        if first != [ours] { failures.append("the first: \(first)") }
        NoticeTests.live("s-first", "blocked", in: copy)
        let second = look()
        if second != [theirs] { failures.append("then its copy: \(second)") }
        for barrack in [here, copy] { NoticeTests.live("s-both", "blocked", in: barrack) }
        let both = look()
        if both != [theirs, ours] { failures.append("at once: \(both)") }
        // Asked for in one barrack, where it has no record: not opened in the other.
        model.show(session: "s-asked", in: here.id)
        if model.pendingSessionID != "s-asked" { failures.append("setup of a request") }
        model.selectedBarrackID = copy.id
        if let kept = model.pendingSessionID { failures.append("the other barrack is asked for \(kept)") }
        model.show(session: "s-asked", in: here.id)
        if place(model) != "here history s-asked" { failures.append("a request with a barrack change: \(place(model))") }
        if Set(AttentionPopover.rows(model.attentionItems).map(\.id)).count != 4 { failures.append("the list takes two sessions for one") }
        return failures
    }
}
