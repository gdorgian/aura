import Foundation
import StrandAnalytics

/// Fulfils onboarding's “I would rather not say” promise without asking again. Once enough sleep
/// history exists for Repository's guarded habitual-midsleep calculation, derive the detector's
/// awake band from it and persist the result. Until then the normal day-worker guard remains.
enum NoopScheduleInference {
    /// The explicit night-shift choices are always night-worker layouts. A schedule learned from sleep
    /// history leaves the usual hours only for someone who normally sleeps by day.
    static func isNightWorker(kind: String, defaults: UserDefaults = .standard) -> Bool {
        if kind == "permanent-nights" || kind == "rotating" { return true }
        guard kind == "learned",
              let awakeStart = defaults.object(forKey: SleepSchedulePrefs.awakeStartKey) as? Int,
              let awakeEnd = defaults.object(forKey: SleepSchedulePrefs.awakeEndKey) as? Int else {
            return false
        }
        return SleepSchedule(awakeStartHour: awakeStart, awakeEndHour: awakeEnd) != .dayWorker
    }

    /// The awake hours for a usual midpoint of sleep. A late night is still a night: only a midpoint
    /// between 08:00 and 20:00 means the wearer sleeps by day and needs other hours.
    static func learned(midpointHour: Int) -> SleepSchedule {
        guard (8..<20).contains(midpointHour) else { return .dayWorker }
        return SleepSchedule(awakeStartHour: (midpointHour + 8) % 24, awakeEndHour: (midpointHour + 20) % 24)
    }

    static func applyIfReady(repo: Repository, defaults: UserDefaults = .standard) async {
        await MainActor.run { repairLateSleeper(defaults) }
        guard defaults.bool(forKey: "noop.schedule.inferFromHistory") else { return }
        guard let midsleepSeconds = await repo.habitualMidsleepSec(days: 90) else { return }

        let schedule = learned(midpointHour: ((midsleepSeconds / 3_600) % 24 + 24) % 24)
        await MainActor.run {
            SleepSchedulePrefs.store(schedule, in: defaults)
            defaults.set("learned", forKey: "noop.schedule.kind")
            defaults.set(false, forKey: "noop.schedule.inferFromHistory")
        }
    }

    /// Versions up to 12.3 moved the hours for any midpoint, so a late sleeper was taken for a night
    /// worker. Hours learned from a night's midpoint go back to the usual ones.
    @MainActor static func repairLateSleeper(_ defaults: UserDefaults) {
        guard defaults.string(forKey: "noop.schedule.kind") == "learned",
              let awakeStart = defaults.object(forKey: SleepSchedulePrefs.awakeStartKey) as? Int,
              learned(midpointHour: midpointHour(awakeStart: awakeStart)) == .dayWorker,
              SleepSchedulePrefs.resolve(defaults) != .dayWorker else { return }
        SleepSchedulePrefs.store(.dayWorker, in: defaults)
    }

    private static func midpointHour(awakeStart: Int) -> Int { (awakeStart + 16) % 24 }
}
