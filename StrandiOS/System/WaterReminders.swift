import Foundation
import UserNotifications
import UIKit
import StrandAnalytics

/// Water reminders: only when the wearer falls a glass behind pace, at most three a day, inside the drinking
/// window (`HydrationEngine.reminderHours`). Every drink logged re-plans, so a reminder that is no longer true
/// never fires. Two buttons: log the usual glass without opening the app, or ask again in 30 minutes.
/// Only for someone who logged water in the last three days: a reminder about a habit they never had is noise.
/// Also keeps the water Live Activity (`WaterLiveActivityController`) in step, under its own switch.
@MainActor
enum WaterReminders {

    nonisolated static let category = "noop.water"
    nonisolated static let logAction = "noop.water.log"
    nonisolated static let laterAction = "noop.water.later"
    private static let prefix = "noop.water."
    private static let laterId = "noop.water.later"
    /// Today's planned fire dates. Those already past were delivered: a re-plan removes only future ones.
    private static let plannedKey = "notices.water.planned"
    private static let laterKey = "notices.water.later"
    private static let laterMinutes = 30.0

    static var actionCategory: UNNotificationCategory {
        UNNotificationCategory(identifier: category,
                               actions: [
                                   UNNotificationAction(identifier: logAction, title: String(localized: "Log a glass"), options: []),
                                   UNNotificationAction(identifier: laterAction, title: String(localized: "In 30 min"), options: []),
                               ],
                               intentIdentifiers: [], options: [])
    }

    static func plan(repo: Repository, sex: String, now: Date = Date()) async {
        let center = UNUserNotificationCenter.current()
        let ids = (0..<HydrationEngine.maxRemindersPerDay).map { "\(prefix)\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        // Those removed never fired, so only the past ones stay on record.
        save(sentToday(now: now))
        // Water tracking off: nothing planned, nothing on the Lock Screen, and a notice already shown goes.
        guard NoopHydration.on else {
            center.removeDeliveredNotifications(withIdentifiers: ids + [laterId])
            WaterLiveActivityController.shared.update(day: nil, enabled: false, now: now)
            dropLater(center)
            return
        }
        let recent = loggedRecently(repo: repo, now: now)
        let remind = AuraNotices.isOn(.water) && recent
        let live = AuraNotices.isOn(.waterActivity) && recent
        let day = remind || live ? await repo.hydrationDay(sex: sex, now: now) : nil
        // The Lock Screen glass has its own switch and reads the same day.
        WaterLiveActivityController.shared.update(day: day, enabled: live, now: now)
        guard remind, let day else {
            dropLater(center)
            return
        }
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }

        let start = NoopCycleDay.dayStart(for: now)
        // A pending "in 30 min" stays while the wearer is still a glass behind, and counts as one of the day's.
        var later = UserDefaults.standard.object(forKey: laterKey) as? Date
        if let at = later, at <= now || day.status(at: now).deficitML <= Double(day.glassMl) {
            dropLater(center)
            later = nil
        }
        // Back within a glass: a delivered "behind" notice is no longer true.
        if day.status(at: now).deficitML <= Double(day.glassMl) {
            center.removeDeliveredNotifications(withIdentifiers: ids + [laterId])
        }
        let sent = sentToday(now: now)
        // With Aura open the water screen is a tap away: nothing for the next quarter hour.
        let earliest = HydrationDay.hour(now) + (UIApplication.shared.applicationState == .active ? 0.25 : 0)
        let hours = HydrationEngine.reminderHours(
            totalML: day.totalMl, needML: day.need.totalML, hour: earliest, window: day.window,
            shape: day.shape, glassML: Double(day.glassMl),
            sentHours: (sent + [later].compactMap { $0 }).map { HydrationDay.hour($0) })
        var planned = sent
        for (i, h) in hours.enumerated() {
            let at = start.addingTimeInterval(h * 3600)
            let behind = Double(day.need.totalML) * HydrationEngine.paceShare(hour: h, window: day.window, shape: day.shape) - day.totalMl
            add(id: "\(prefix)\(i)", at: at, content: content(behindMl: behind, day: day), center: center)
            planned.append(at)
        }
        save(planned)
    }

    /// The two buttons. Returns false for any other notification.
    nonisolated static func handle(_ response: UNNotificationResponse, completion: @escaping @Sendable () -> Void) -> Bool {
        let content = response.notification.request.content
        guard content.categoryIdentifier == category,
              [logAction, laterAction].contains(response.actionIdentifier) else { return false }
        let log = response.actionIdentifier == logAction
        let title = content.title, body = content.body
        Task { @MainActor in
            // A notice shown before water tracking went off: neither button acts.
            if !NoopHydration.on {
                completion()
                return
            }
            if log {
                // Logging re-plans through `hydrationSeq`, which also clears this notice.
                _ = await DrinkLoggingHook.log(HydrationDrink.water.rawValue, ml: nil)
            } else {
                let at = Date().addingTimeInterval(laterMinutes * 60)
                add(id: laterId, at: at, content: notice(title: title, body: body), center: .current())
                UserDefaults.standard.set(at, forKey: laterKey)
            }
            completion()
        }
        return true
    }

    // MARK: - Helpers

    private static func content(behindMl: Double, day: HydrationDay) -> UNMutableNotificationContent {
        func litres(_ ml: Double) -> String { (ml / 1000).formatted(.number.precision(.fractionLength(1))) }
        let behind = Int((behindMl / 10).rounded()) * 10
        return notice(title: String(localized: "Your water is \(behind) ml behind"),
                      body: String(localized: "\(litres(day.totalMl)) of \(litres(Double(day.need.totalML))) L so far. A glass now puts you back on pace."))
    }

    private static func notice(title: String, body: String) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.categoryIdentifier = category
        c.threadIdentifier = category
        c.interruptionLevel = .active
        c.sound = .default
        c.opens("hydration", from: "nutrition")
        return c
    }

    private static func add(id: String, at: Date, content: UNMutableNotificationContent, center: UNUserNotificationCenter) {
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, at.timeIntervalSinceNow), repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    private static func dropLater(_ center: UNUserNotificationCenter) {
        guard let at = UserDefaults.standard.object(forKey: laterKey) as? Date else { return }
        center.removePendingNotificationRequests(withIdentifiers: [laterId])
        UserDefaults.standard.removeIfPresent(forKey: laterKey)
        // Delivered already: it counts toward the day's three.
        if at <= Date() { save(sentToday(now: Date()) + [at]) }
    }

    private static func sentToday(now: Date) -> [Date] {
        let stored = UserDefaults.standard.array(forKey: plannedKey) as? [Date] ?? []
        return stored.filter { $0 <= now && Calendar.current.isDate($0, inSameDayAs: now) }
    }

    private static func save(_ dates: [Date]) {
        UserDefaults.standard.setIfChanged(dates, forKey: plannedKey)
    }

    /// Water is a habit of theirs: something logged in the last three days. Today's water card asks the same.
    static func loggedRecently(repo: Repository, now: Date) -> Bool {
        (0..<3).contains { k in
            guard let d = Calendar.current.date(byAdding: .day, value: -k, to: now) else { return false }
            return !repo.hydrationEntries(day: Repository.localDayKey(d)).isEmpty
        }
    }
}
