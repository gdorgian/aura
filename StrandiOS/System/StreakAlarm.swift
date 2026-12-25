#if os(iOS)
import AlarmKit
import Foundation
import SwiftUI

/// An opt-in alarm, a real one that rings through silent mode, on evenings the wear streak would end with the
/// band still off. Planned by the same re-plan as the evening notice, so putting the band on takes it back
/// before it rings, and on days the streak is safe there is none.
///
/// Off by default. The time is one of a few late-evening hours, stored as "HH:mm".
enum StreakAlarm {
    static let timeKey = "notices.streakAlarm"
    private static let idKey = "notices.streakAlarm.id"
    private static let dateKey = "notices.streakAlarm.date"

    static let times = ["21:00", "22:00", "23:00"]

    /// The chosen time, or nil when off.
    static var time: String? {
        let raw = UserDefaults.standard.string(forKey: timeKey) ?? ""
        return times.contains(raw) ? raw : nil
    }

    /// Sets the time (nil turns it off) and asks for alarm permission the first time it is turned on.
    static func set(_ time: String?) async {
        UserDefaults.standard.set(time ?? "", forKey: timeKey)
        guard time != nil, #available(iOS 26.0, *) else { return }
        if AlarmManager.shared.authorizationState == .notDetermined {
            _ = try? await AlarmManager.shared.requestAuthorization()
        }
    }

    /// Reconcile the alarm with the streak as just read. An alarm already ringing is left alone unless the
    /// streak is no longer at risk.
    static func plan(days: Int?, atRisk: Bool, now: Date = Date(), calendar: Calendar = .current) async {
        guard #available(iOS 26.0, *) else { return }
        let defaults = UserDefaults.standard
        let wanted: Date? = {
            guard atRisk, let days, days > 0, let time,
                  AlarmManager.shared.authorizationState == .authorized else { return nil }
            let parts = time.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2,
                  let at = calendar.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: now),
                  at > now else { return nil }
            return at
        }()

        if let raw = defaults.string(forKey: idKey), let id = UUID(uuidString: raw) {
            let planned = defaults.object(forKey: dateKey) as? Date
            if let planned, planned == wanted { return }
            let ringingOrDone = (planned ?? .distantPast) <= now
            if !ringingOrDone || !atRisk { try? AlarmManager.shared.cancel(id: id) }
            defaults.removeObject(forKey: idKey)
            defaults.removeObject(forKey: dateKey)
        }
        guard let wanted, let days else { return }

        let alert = AlarmPresentation.Alert(
            title: "Keep your \(days)-day streak",
            stopButton: AlarmButton(text: "OK", textColor: .white, systemImageName: "flame.fill"))
        let attributes = AlarmAttributes<StreakAlarmMetadata>(presentation: AlarmPresentation(alert: alert),
                                                              metadata: StreakAlarmMetadata(),
                                                              tintColor: .orange)
        let id = UUID()
        do {
            _ = try await AlarmManager.shared.schedule(
                id: id,
                configuration: .alarm(schedule: .fixed(wanted), attributes: attributes))
            defaults.set(id.uuidString, forKey: idKey)
            defaults.set(wanted, forKey: dateKey)
        } catch {
            // Permission withdrawn in Settings or the system refused: the evening notice still stands.
        }
    }
}

@available(iOS 26.0, *)
nonisolated struct StreakAlarmMetadata: AlarmMetadata {}
#endif
