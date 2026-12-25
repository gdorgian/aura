import Foundation
import Observation
import WhoopStore
import StrandAnalytics

// MARK: - Experiments: the wearer's own tests (9 Nov 2026)
//
// The maths lives in `ExperimentEngine` (StrandAnalytics). This side keeps the plans the wearer started, on the
// phone, and turns the store's nights and logs into what the engine reads:
// - a night is the evening of day D; what it did shows in the sleep that ended on the morning of D+1, which the
//   store files under D+1 (its wake day). So outcome[D] = the record of D+1.
// - the night counts as "done" when the plan's log item was logged on day D, and not answered "No".

/// What an experiment can measure, read from a night's record.
enum ExperimentOutcomes {
    static let all: [ExperimentOutcome] = [
        ExperimentOutcome(key: "deepMin", title: "Deep sleep", unit: "min", better: .higher),
        ExperimentOutcome(key: "remMin", title: "REM sleep", unit: "min", better: .higher),
        ExperimentOutcome(key: "totalSleepMin", title: "Time asleep", unit: "min", better: .higher),
        ExperimentOutcome(key: "avgHrv", title: "HRV", unit: "ms", better: .higher),
        ExperimentOutcome(key: "restingHr", title: "Resting heart rate", unit: "bpm", better: .lower),
        ExperimentOutcome(key: "recovery", title: "Recovery", unit: "%", better: .higher),
        ExperimentOutcome(key: "efficiency", title: "Sleep efficiency", unit: "%", better: .higher),
        ExperimentOutcome(key: "disturbances", title: "Wake-ups", unit: "", better: .lower),
    ]

    static func outcome(_ key: String) -> ExperimentOutcome? { all.first { $0.key == key } }

    static func value(_ key: String, in m: DailyMetric) -> Double? {
        switch key {
        case "deepMin": m.deepMin
        case "remMin": m.remMin
        case "totalSleepMin": m.totalSleepMin
        case "avgHrv": m.avgHrv
        case "restingHr": m.restingHr.map(Double.init)
        case "recovery": m.recovery
        case "efficiency": m.efficiency.map { $0 <= 1 ? $0 * 100 : $0 }
        case "disturbances": m.disturbances.map(Double.init)
        default: nil
        }
    }

    /// Each night's value, keyed by the evening it belongs to (the record's wake day minus one).
    static func byNight(_ key: String, days: [DailyMetric]) -> [String: Double] {
        var out: [String: Double] = [:]
        for m in days {
            guard let v = value(key, in: m), v.isFinite, let night = CorrelationEngine.shiftDay(m.day, by: -1) else { continue }
            out[night] = v
        }
        return out
    }
}

/// One experiment the wearer started, as kept on the phone.
struct StoredExperiment: Codable, Identifiable, Equatable {
    var plan: ExperimentPlan
    /// Set when the wearer stopped it before its last night: the last night counted.
    var stoppedAfter: String?
    var createdAt: Int
    var id: String { plan.id }

    /// Its planned last night, or the night it was stopped.
    var lastDay: String { stoppedAfter ?? ExperimentSchedule.lastDay(plan) ?? plan.startDay }

    func isFinished(today: String) -> Bool { stoppedAfter != nil || lastDay < today }
}

@MainActor
@Observable
final class ExperimentStore {
    static let shared = ExperimentStore()
    private static let key = "noop.experiments.v1"

    private(set) var all: [StoredExperiment] = []

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let list = try? JSONDecoder().decode([StoredExperiment].self, from: data) {
            all = list
        }
    }

    /// The one running now, if any. One at a time: two at once would muddle each other's nights.
    func running(today: String) -> StoredExperiment? { all.first { !$0.isFinished(today: today) } }

    func finished(today: String) -> [StoredExperiment] {
        all.filter { $0.isFinished(today: today) }.sorted { $0.lastDay > $1.lastDay }
    }

    func start(_ plan: ExperimentPlan) {
        all.append(StoredExperiment(plan: plan, stoppedAfter: nil, createdAt: Int(Date().timeIntervalSince1970)))
        save()
    }

    /// Stops after `lastNight`; the engine then says at most "early".
    func stop(_ id: String, lastNight: String) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].stoppedAfter = max(lastNight, CorrelationEngine.shiftDay(all[i].plan.startDay, by: -1) ?? lastNight)
        save()
    }

    func remove(_ id: String) {
        all.removeAll { $0.id == id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(all) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

extension Repository {
    /// The engine's report for one experiment, from the store's nights and the log.
    func experimentReport(_ e: StoredExperiment, today: String) async -> ExperimentReport {
        let outcomes = ExperimentOutcomes.byNight(e.plan.outcome.key, days: days)
        let last = min(e.lastDay, CorrelationEngine.shiftDay(today, by: -1) ?? today)
        let logged = await experimentNightsDone(e.plan, to: max(last, e.plan.startDay))
        return ExperimentEngine.report(plan: e.plan, outcomes: outcomes, logged: logged, lastNight: last,
                                       stoppedAfter: e.stoppedAfter)
    }

    /// The nights the experiment's thing was done, by the evening they began. Most things are a logged answer; an
    /// overnight fast is read from the food log and started fasts: a fast of the wearer's goal over that night's sleep
    /// (`FastLog.wakeDay`).
    func experimentNightsDone(_ plan: ExperimentPlan, to last: String) async -> Set<String> {
        guard plan.itemID == FastLog.item else {
            return Set(await logEntries(from: plan.startDay, to: last).filter { $0.item == plan.itemID && $0.answer != false }.map(\.day))
        }
        let goals = NutritionGoals.load()
        let span = (Repository.dayKeyDate(last).flatMap { end in Repository.dayKeyDate(plan.startDay).map { end.timeIntervalSince($0) / 86_400 } } ?? 0)
        let fasts = await fastHistory(days: Int(span) + 3, rule: goals.fastRule)
        let sleeps = await allSleepSessions(days: Int(span) + 5)
        return Set(fasts.filter { $0.hours >= Double(goals.fastGoalHours) }.compactMap { fast in
            FastLog.wakeDay(of: fast, sleeps: sleeps).flatMap { CorrelationEngine.shiftDay($0, by: -1) }
        }.filter { $0 >= plan.startDay && $0 <= last })
    }

    /// How many nights of the outcome the noise baseline has before `start` (ten are needed).
    func experimentBaseline(_ outcome: ExperimentOutcome, before start: String) -> ExperimentNoise {
        ExperimentNoise.measure(values: ExperimentOutcomes.byNight(outcome.key, days: days), before: start)
    }
}
