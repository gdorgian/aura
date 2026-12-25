import Foundation
import UserNotifications

/// Foreground presentation delegate for the app's local notifications (wind-down nudge, smart-alarm
/// backup, battery/illness alerts).
///
/// Without a `UNUserNotificationCenterDelegate`, iOS/macOS suppress a notification's banner while the
/// app is in the FOREGROUND (the default). A user testing a reminder with the app open would see
/// nothing and conclude notifications are broken. Returning banner + sound + list here makes them
/// visible whether the app is open or not — matching what the user expects from a reminder.
///
/// Cross-platform (iOS + macOS). Register once at launch:
/// `UNUserNotificationCenter.current().delegate = NotificationPresenter.shared`.
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {

    static let shared = NotificationPresenter()

    private override init() { super.init() }

    /// K5: wired by the app root (`StrandApp` on macOS, `StrandiOSApp` on iOS) at launch to route a
    /// tapped scheduled morning-brief notification to the Coach screen via `NavRouter.openCoach()`. nil
    /// is a safe no-op (the tap is simply not routed) rather than a crash if this ever fires before the
    /// root has wired it.
    var onCoachBriefTapped: (() -> Void)?

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // The rest alert is for a phone in a pocket. With NOOP open the lift screen already shows the
        // rest is done, so it only sounds.
        if notification.request.content.categoryIdentifier == "noop.lift.rest" {
            completionHandler([.sound])
            return
        }
        // With Noop open the strap is about to sync anyway: the reminder only joins the list.
        if notification.request.identifier == SyncReminderPolicy.identifier {
            completionHandler([.list])
            return
        }
        completionHandler([.banner, .sound, .list])
    }

    /// Handle a tap on a delivered notification. Only the scheduled morning-brief category (K5) routes
    /// anywhere; every other notification (wind-down, smart-alarm, battery/illness) just opens the app
    /// to wherever it was, matching the pre-K5 behaviour.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        // Log a glass or In 30 min on a water reminder: handled in the background.
        if WaterReminders.handle(response, completion: completionHandler) { return }
        // +10 on a move reminder: a set logged in the background.
        if SittingReminder.handle(response, completion: completionHandler) { return }
        // Not now on a Sober notice: nothing opens.
        if SoberReminders.handle(response, completion: completionHandler) { return }
        // I took it or In 10 min on a medicine's notice.
        if NoopMedicineNotices.handle(response, completion: completionHandler) { return }
        // Done or Later on a plan's notice: handled where it is, with no screen to open.
        if NoopPlanAlerts.handle(response, completion: completionHandler) { return }
        if response.notification.request.content.categoryIdentifier == CoachBriefScheduler.notificationCategoryId {
            onCoachBriefTapped?()
        }
        let info = response.notification.request.content.userInfo
        if let start = info["activityStart"] as? Int {
            // A detected-activity notice opens that session's sheet.
            deliver(UNMutableNotificationContent.link(route: "activity", item: String(start)))
        } else if let link = (info[UNMutableNotificationContent.linkKey] as? String).flatMap(URL.init(string:)) {
            deliver(link)
        }
        completionHandler()
    }

    // MARK: One door for every tap

    /// Posted when a link is waiting. The shell takes it with `takePendingLink`.
    static let linkArrived = Notification.Name("noop.openLinkArrived")

    private let lock = NSLock()
    private var pendingLink: URL?

    /// Widgets, Live Activities and notifications all come through here. The link waits until the shell can act
    /// on it, because a tap that launches the app arrives before there is a screen to open.
    func deliver(_ url: URL) {
        lock.withLock { pendingLink = url }
        DispatchQueue.main.async { NotificationCenter.default.post(name: Self.linkArrived, object: nil) }
    }

    func takePendingLink() -> URL? {
        lock.withLock {
            defer { pendingLink = nil }
            return pendingLink
        }
    }
}

extension UNMutableNotificationContent {
    static let linkKey = "link"

    /// The same `noop://open/<route>?from=<parent>` a widget uses (`WidgetLink`, which this cross-platform file
    /// cannot import). The route is a `NoopRoute` raw value.
    static func link(route: String, parent: String? = nil, item: String? = nil) -> URL {
        var components = URLComponents()
        components.scheme = "noop"
        components.host = "open"
        components.path = "/" + route
        var items: [URLQueryItem] = []
        if let parent { items.append(URLQueryItem(name: "from", value: parent)) }
        if let item { items.append(URLQueryItem(name: "item", value: item)) }
        if !items.isEmpty { components.queryItems = items }
        return components.url ?? URL(string: "noop://open/today")!
    }

    /// Where a tap on this notification goes.
    func opens(_ route: String, from parent: String? = nil, item: String? = nil) {
        userInfo[Self.linkKey] = Self.link(route: route, parent: parent, item: item).absoluteString
    }
}
