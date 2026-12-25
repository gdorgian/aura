import Foundation
import UserNotifications

/// Per-weekday wake-time overrides the strap smart alarm still honours ({weekday(1=Sun…7=Sat): minutes}).
/// They were set from the old upstream wind-down screen, which the iOS app never opened. The wind-down
/// reminder itself was removed on 2026-11-07; the stored key keeps its old name so saved values still read.
enum AlarmWakeOverrides {
    private static let perDayWakeKey = "windDown.perDayWakeMinutes"

    /// Clamped to a valid minute-of-day on read, so a corrupt blob can't arm the alarm at a nonsense time.
    static var perDay: [Int: Int] {
        get { read() }
        set {
            let raw = Dictionary(uniqueKeysWithValues: newValue.map { (String($0.key), $0.value) })
            UserDefaults.standard.set(try? JSONEncoder().encode(raw), forKey: perDayWakeKey)
        }
    }

    private static func read() -> [Int: Int] {
        guard let data = UserDefaults.standard.data(forKey: perDayWakeKey),
              let raw = try? JSONDecoder().decode([String: Int].self, from: data) else { return [:] }
        var out: [Int: Int] = [:]
        for (k, v) in raw {
            guard let day = Int(k), (1...7).contains(day) else { continue }
            out[day] = min(max(v, 0), 24 * 60 - 1)
        }
        return out
    }

    /// Once per install: withdraw the repeating "Time to wind down" reminders an older build may have
    /// scheduled. Nothing in the app can turn them off any more.
    static func cancelRemovedWindDownReminderOnce() {
        let doneKey = "windDown.removedReminderCancelled"
        guard !UserDefaults.standard.bool(forKey: doneKey) else { return }
        let ids = ["wind-down-nudge"] + (1...7).map { "wind-down-nudge-wd\($0)" }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
        UserDefaults.standard.set(true, forKey: doneKey)
    }
}
