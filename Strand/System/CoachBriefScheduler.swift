import Foundation
import UserNotifications
#if os(iOS)
import BackgroundTasks
#endif

/// What is left of the retired PRD-K5 morning coaching brief: the Coach master switch, the brief
/// notification's category, and the launch-time clean-up of anything an older build scheduled. Svea's
/// proactive controls replaced the daily timer, with their own consent and execution path.
@MainActor
enum CoachBriefScheduler {

    // MARK: - Persisted settings (own keys)

    private enum K {
        static let enabled = "coachBrief.enabled"          // master enable; default OFF
        static let hasUnconsumed = "coachBrief.hasUnconsumedBrief"
        // K10: the brief text mirrored into the App Group so the widget extension (separate process)
        // can read it. The app's own UserDefaults.standard isn't visible to the widget.
        static let widgetBriefKey = "coachBrief.widgetText"
        static let widgetBriefDateKey = "coachBrief.widgetDate"
    }

    /// Category id the posted notification carries, so `NotificationPresenter` can recognise a brief tap
    /// (as opposed to any other local notification) and route it to Coach.
    static let notificationCategoryId = "coach-brief"
    private static let requestIdPrefix = "coach-brief-"

    #if os(iOS)
    /// Called at every iOS launch before the coach or its background tasks are attached. This is
    /// deliberately idempotent: older builds may have left a request, notification, or widget cache
    /// behind, and an upgrade can be interrupted between launches. Keep the locally stored brief
    /// text itself (the user's data); only retire its delivery state and the extension's stale copy.
    static func retireIOSScheduleIfNeeded() {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: K.enabled) { defaults.set(false, forKey: K.enabled) }
        if defaults.bool(forKey: K.hasUnconsumed) { defaults.set(false, forKey: K.hasUnconsumed) }

        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: bgTaskIdentifier)

        let center = UNUserNotificationCenter.current()
        let prefix = requestIdPrefix
        let category = notificationCategoryId
        center.getPendingNotificationRequests { requests in
            let ids = requests.filter {
                $0.identifier.hasPrefix(prefix) && $0.content.categoryIdentifier == category
            }.map(\.identifier)
            if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
        }
        center.getDeliveredNotifications { notifications in
            let ids = notifications.map(\.request).filter {
                $0.identifier.hasPrefix(prefix) && $0.content.categoryIdentifier == category
            }.map(\.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }

        if let group = UserDefaults(suiteName: WidgetSnapshot.suiteName) {
            group.removeIfPresent(forKey: K.widgetBriefKey)
            group.removeIfPresent(forKey: K.widgetBriefDateKey)
        }
    }

    /// The old brief's BGTask identifier, kept so the launch clean-up can cancel a request an older build
    /// submitted. Must stay in `BGTaskSchedulerPermittedIdentifiers` (Info.plist / project.yml).
    static let bgTaskIdentifier = (Bundle.main.bundleIdentifier ?? "com.noopapp.noop") + ".coachbrief"
    #endif
    /// The Coach master switch, under the same `noop.` key Android writes and `RootTabView` binds.
    ///
    /// Read through `object(forKey:)` rather than `bool(forKey:)` because this pref defaults to TRUE and
    /// `bool(forKey:)` answers FALSE for a key that was never written. Taking the shorter spelling here
    /// would have disabled the Coach for every install that had never opened the toggle, which is exactly
    /// the population whose behaviour must not change.
    static var coachMasterEnabled: Bool {
        #if os(iOS)
        // Aura's own opt-in: off means nothing leaves for a model, however the screen was reached.
        guard UserDefaults.standard.bool(forKey: "noop.ai.companion") else { return false }
        #endif
        guard UserDefaults.standard.object(forKey: "noop.coachEnabled") != nil else { return true }
        return UserDefaults.standard.bool(forKey: "noop.coachEnabled")
    }
}
