#if os(iOS)
import AlarmKit
import AppIntents
import Foundation
import SwiftUI

/// The phone half of the wake alarm: a real system alarm (it rings through silent mode) at the alarm time,
/// unless the wake was stopped first. The strap buzz comes before or after it (`WakeTiming`).
///
/// One system alarm per wake, keyed by the epoch of the wake's FIRST signal (buzz or ring), so a stop or
/// snooze anywhere after that finds it, and planning the next morning never drops the one about to ring.
enum WakeAlarm {
    private static let plannedKey = "alarm.phone.planned"   // [first-signal epoch: alarm UUID]

    static var authorized: Bool {
        guard #available(iOS 26.0, *) else { return false }
        return AlarmManager.shared.authorizationState == .authorized
    }

    /// Asks for alarm permission the first time the alarm is turned on.
    static func requestAccess() async {
        guard #available(iOS 26.0, *) else { return }
        if AlarmManager.shared.authorizationState == .notDetermined {
            _ = try? await AlarmManager.shared.requestAuthorization()
        }
    }

    /// Every change runs after the one before it, so two quick re-arms never plan the same wake twice.
    @MainActor private static var chain: Task<Void, Never>?
    @MainActor static func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = chain
        chain = Task { @MainActor in
            await previous?.value
            await work()
        }
    }

    /// Reconcile with the next wake: `key` is its first signal, `ring` the phone time (nil = alarm off or
    /// phone silent). A planned alarm for a wake that has started is left to ring or be stopped; one for a
    /// later wake that changed is replaced. Returns whether the wake's system alarm is booked: false when it
    /// is not wanted, not allowed, or the system refused it.
    @discardableResult
    static func plan(key: Date?, ring: Date?, snooze: Int?, now: Date = Date()) async -> Bool {
        guard #available(iOS 26.0, *) else { return false }
        var planned = plannedMap
        let wanted = ring == nil ? nil : key.map { Int($0.timeIntervalSince1970) }
        for (key, id) in planned {
            guard let epoch = Int(key) else { planned[key] = nil; continue }
            let passed = TimeInterval(epoch) <= now.timeIntervalSince1970
            if passed {
                // In flight or done. Forget it after two hours; until then only Stop removes it.
                if now.timeIntervalSince1970 - TimeInterval(epoch) > 7200 { planned[key] = nil }
            } else if epoch != wanted {
                try? AlarmManager.shared.cancel(id: id)
                planned[key] = nil
            }
        }
        if let wanted, planned[String(wanted)] == nil, authorized, let ring, ring > now {
            let id = UUID()
            do {
                _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration(ring: ring, snooze: snooze))
                planned[String(wanted)] = id
            } catch {
                // Refused or permission withdrawn: the notification backup still stands.
            }
        }
        plannedMap = planned
        return wanted.map { planned[String($0)] != nil } ?? false
    }

    /// The alarm was stopped on the strap or in the app: the phone stays quiet for this wake.
    static func standDown(now: Date = Date()) {
        guard #available(iOS 26.0, *) else { return }
        var planned = plannedMap
        for (key, id) in planned {
            guard let epoch = Int(key), TimeInterval(epoch) <= now.timeIntervalSince1970 + 60 else { continue }
            try? AlarmManager.shared.stop(id: id)
            try? AlarmManager.shared.cancel(id: id)
            planned[key] = nil
        }
        plannedMap = planned
    }

    /// Snoozed on the phone: the system rings it again itself, so the snoozed wake takes over that alarm
    /// instead of planning a second one.
    static func adoptSnooze(wake: Date, now: Date = Date()) {
        var planned = plannedMap
        guard let current = planned.keys.compactMap(Int.init).filter({ TimeInterval($0) <= now.timeIntervalSince1970 }).max(),
              let id = planned[String(current)] else { return }
        planned[String(current)] = nil
        planned[String(Int(wake.timeIntervalSince1970))] = id
        plannedMap = planned
    }

    @available(iOS 26.0, *)
    private static func configuration(ring: Date, snooze: Int?) -> AlarmManager.AlarmConfiguration<WakeAlarmMetadata> {
        let alert: AlarmPresentation.Alert
        if let snooze {
            alert = AlarmPresentation.Alert(
                title: "Good morning",
                stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "sun.max.fill"),
                secondaryButton: AlarmButton(text: "Snooze", textColor: .white, systemImageName: "moon.zzz.fill"),
                secondaryButtonBehavior: .countdown)
        } else {
            alert = AlarmPresentation.Alert(
                title: "Good morning",
                stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "sun.max.fill"))
        }
        let attributes = AlarmAttributes<WakeAlarmMetadata>(presentation: AlarmPresentation(alert: alert),
                                                            metadata: WakeAlarmMetadata(),
                                                            tintColor: Color(hex: 0x8B99D6))
        return AlarmManager.AlarmConfiguration(
            countdownDuration: snooze.map { Alarm.CountdownDuration(preAlert: nil, postAlert: TimeInterval($0 * 60)) },
            schedule: .fixed(ring),
            attributes: attributes,
            stopIntent: WakeAlarmStopIntent(),
            secondaryIntent: snooze == nil ? nil : WakeAlarmSnoozeIntent())
    }

    private static var plannedMap: [String: UUID] {
        get {
            let raw = UserDefaults.standard.dictionary(forKey: plannedKey) as? [String: String] ?? [:]
            return raw.compactMapValues(UUID.init(uuidString:))
        }
        set { UserDefaults.standard.setIfChanged(newValue.mapValues(\.uuidString), forKey: plannedKey) }
    }
}

@available(iOS 26.0, *)
nonisolated struct WakeAlarmMetadata: AlarmMetadata {}

/// Stop on the Lock Screen: the system silences the phone; this silences the strap too.
struct WakeAlarmStopIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop alarm"
    static var isDiscoverable = false
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared?.wakeAlarmStopped(from: "phone")
        return .result()
    }
}

/// Snooze on the Lock Screen: the system rings the phone again after the countdown; this snoozes the strap.
struct WakeAlarmSnoozeIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Snooze alarm"
    static var isDiscoverable = false
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared?.wakeAlarmSnoozed()
        return .result()
    }
}
#endif
