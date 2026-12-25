import Foundation

/// Records recent, user-facing local alerts in the bell without coupling the alert engines to SwiftUI.
/// This is intentionally separate from scheduled reminders: only an event that actually happened calls
/// this bridge. A denied system-notification permission therefore hides the banner, never the local log.
enum AlertInbox {
    enum Kind: String {
        case batteryLow = "battery-low"
        case batteryRuntime = "battery-runtime"
        case batteryFull = "battery-full"
        case batteryCritical = "battery-critical"
        case batteryBedtime = "battery-bedtime"
        case illness = "illness"
        case inactivity = "inactivity"
        case smartAlarm = "smart-alarm"
        case best = "best"
        /// The bell's Progress group: a medal, a rung or a quest done (`ProgressMoments`).
        case progress = "progress"

        var lifetime: TimeInterval {
            switch self {
            case .batteryLow, .batteryRuntime, .batteryCritical: return 3 * 24 * 60 * 60
            case .batteryFull, .batteryBedtime:                  return 24 * 60 * 60
            case .illness:                     return 2 * 24 * 60 * 60
            case .inactivity, .smartAlarm, .best, .progress: return 24 * 60 * 60
            }
        }

        /// A finding worth looking back on stays in the overview's "Earlier" list for 90 days after it leaves
        /// Today, so a dismissed notification never loses it. A full or nearly flat
        /// battery is only news on the day.
        var keepsAsFinding: Bool {
            switch self {
            case .illness, .batteryLow, .batteryCritical, .batteryBedtime, .best, .smartAlarm, .progress: return true
            case .batteryFull, .batteryRuntime, .inactivity: return false
            }
        }

        var deepLink: String? {
            switch self {
            case .batteryLow, .batteryRuntime, .batteryFull, .batteryCritical, .batteryBedtime:
                return NavRouter.Destination.devices.rawValue
            case .illness, .inactivity, .smartAlarm, .best, .progress: return nil
            }
        }
    }

    /// Safe from the BLE and notification callbacks, which do not all run on the main actor.
    /// `quiet` files it straight into the list, read, with no card on Today. One alert a kind a day, unless `id` names
    /// each one (one per moment in the Progress group).
    static func post(_ kind: Kind, id: String? = nil, title: String, message: String, quiet: Bool = false, now: Date = Date()) {
        let key = "\(kind.rawValue):\(id ?? dayKey(now))"
        let expiresAt = now.addingTimeInterval(kind.lifetime)
        let keptUntil = kind.keepsAsFinding ? now.addingTimeInterval(UpdateStore.findingKeep) : nil
        Task { @MainActor in
            UpdateStore.shared.postOrRefreshAlert(
                key: key, title: title, message: message,
                deepLink: kind.deepLink, expiresAt: expiresAt, keptUntil: keptUntil, read: quiet, now: now
            )
        }
    }

    private static func dayKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = .current
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}
