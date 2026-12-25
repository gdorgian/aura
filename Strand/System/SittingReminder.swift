import Foundation
import UserNotifications

/// The Move reminder's notice: posted with the strap's buzz when it has shown no walking for the time the wearer
/// chose (`SedentaryDetector`, run after each strap sync). "+10" logs a set without opening Aura. Posted at once
/// and under one id, so it holds none of iOS's 64 pending places and a new one replaces the last.
@MainActor
enum SittingReminder {
    nonisolated static let category = "noop.sitting"
    nonisolated static let addAction = "noop.sitting.add"
    nonisolated private static let id = "inactivity-nudge"
    nonisolated private static let moveKey = "tallyMove"

    static var actionCategory: UNNotificationCategory {
        UNNotificationCategory(identifier: category,
                               actions: [UNNotificationAction(identifier: addAction, title: "+10", options: [])],
                               intentIdentifiers: [], options: [])
    }

    /// The first of the wearer's three that is counted in reps: ten seconds of a plank is not worth getting up for.
    static func move(_ raw: String?) -> Tally.Exercise? {
        NoopTallyPrefs.exercises(raw ?? "").first { !$0.seconds }
    }

    static func post(minutes: Int) {
        guard let e = move(UserDefaults.standard.string(forKey: NoopTallyPrefs.keysKey)) else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Time to move")
        content.body = String(localized: "About \(minutes) minutes sitting. +10 logs ten reps: \(e.name.noopLocalized).")
        content.categoryIdentifier = category
        content.userInfo[moveKey] = e.key
        content.opens("today")
        content.sound = .default
        // Asks nothing here: permission was asked for when the reminder was turned on.
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    /// The +10 button. Returns false for any other notification or a plain tap.
    nonisolated static func handle(_ response: UNNotificationResponse, completion: @escaping @Sendable () -> Void) -> Bool {
        let content = response.notification.request.content
        guard content.categoryIdentifier == category, response.actionIdentifier == addAction,
              let key = content.userInfo[moveKey] as? String else { return false }
        Task { @MainActor in
            // Saved before iOS is told the tap is handled: it may stop the app right after.
            _ = await TallyLoggingHook.tap(key, amount: 10, revision: nil, source: .control)
            completion()
        }
        return true
    }
}
