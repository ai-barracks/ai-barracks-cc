import Foundation
import Observation
import UserNotifications

/// In-app toasts and macOS notifications (v1: NotificationToast +
/// tauri notification plugin).
struct AppNotice: Identifiable, Sendable {
    enum Kind: String, Sendable {
        case stale, sync, attention, export, registry, daemon, panes, update

        /// Its action takes the user to another place (asks before
        /// dropping an open edit).
        var navigates: Bool { self == .stale || self == .attention }
    }

    let id = UUID()
    let kind: Kind
    let title: String
    let body: String
    let actionLabel: String?
    let barrackID: String?
    let sessionID: String?
    /// Where clicking the macOS notification leads; nil: only to the app.
    var target: NoticeTarget? = nil
}

/// The session a notification is about, carried in the notification itself: it
/// may be clicked long after, or start the app.
struct NoticeTarget: Equatable, Sendable {
    let barrackID: String
    let sessionID: String
    /// Its process was running when this was told. Gone by the click, the
    /// session has ended or its terminal was closed.
    let wasRunning: Bool
}

extension NoticeTarget {
    private enum Key { static let barrack = "barrack", session = "session", running = "running" }

    var userInfo: [String: Any] { [Key.barrack: barrackID, Key.session: sessionID, Key.running: wasRunning] }

    init?(userInfo: [AnyHashable: Any]) {
        guard let barrack = userInfo[Key.barrack] as? String, let session = userInfo[Key.session] as? String else { return nil }
        self.init(barrackID: barrack, sessionID: session, wasRunning: userInfo[Key.running] as? Bool ?? true)
    }
}

@MainActor
@Observable
final class NoticeCenter {
    private(set) var notices: [AppNotice] = []
    @ObservationIgnored private let native: Bool
    /// A macOS notification was clicked. Set once the saved layout is back:
    /// the click that started the app is handed over after that.
    @ObservationIgnored var onClick: ((NoticeTarget?) -> Void)?
    /// macOS keeps no reference to its delegate.
    @ObservationIgnored private(set) var responder: NoticeResponder?
    /// Where "알림에 작업 이름 표시" is read (self-tests bring their own).
    @ObservationIgnored var defaults = UserDefaults.standard
    /// Every notice that would name a task asks this first.
    var showsTask: Bool { AppSettings.showsTaskInNotices(defaults) }

    /// Self-test runs never ask for notification permission.
    init(native: Bool = !CommandLine.arguments.contains { $0.hasPrefix("--selftest") }) {
        self.native = native
        let responder = NoticeResponder { [weak self] target, id in
            if let id { self?.dismiss(id) }
            self?.onClick?(target)
        }
        self.responder = responder
        if native {
            // Before the app has finished launching, or macOS drops the click that started it.
            UNUserNotificationCenter.current().delegate = responder
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    func post(_ notice: AppNotice) {
        notices = Array((notices + [notice]).suffix(AppConstants.Health.maxToasts))
        if native { UNUserNotificationCenter.current().add(Self.request(for: notice)) }
        let id = notice.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: AppConstants.Health.toastLifetime)
            self?.dismiss(id)
        }
    }

    static func request(for notice: AppNotice) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.userInfo = notice.target?.userInfo ?? [:]
        return UNNotificationRequest(identifier: notice.id.uuidString, content: content, trigger: nil)
    }

    func dismiss(_ id: UUID) {
        notices.removeAll { $0.id == id }
    }
}

/// Hears from macOS about the app's notifications.
final class NoticeResponder: NSObject, UNUserNotificationCenterDelegate, Sendable {
    /// With no delegate macOS shows a notification of the app in front as
    /// asked; with one that says nothing it stays silent. As before: shown.
    static let presentation: UNNotificationPresentationOptions = [.banner, .list, .sound]

    private let onClick: @MainActor @Sendable (NoticeTarget?, UUID?) -> Void

    init(onClick: @escaping @MainActor @Sendable (NoticeTarget?, UUID?) -> Void) {
        self.onClick = onClick
    }

    func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(Self.presentation)
    }

    func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            let request = response.notification.request
            let target = NoticeTarget(userInfo: request.content.userInfo), id = UUID(uuidString: request.identifier)
            Task { @MainActor [onClick] in onClick(target, id) }
        }
        completionHandler()
    }
}
