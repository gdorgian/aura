import Foundation
import StrandAnalytics
import WhoopStore

/// One day's calories read correctly. `DailyMetric.activeKcalEst` holds two different quantities: on a
/// strap day it is the worn-time TOTAL (basal included, `Calories.estimateDayCalories`); on a day a
/// wearable import filled it is that wearable's measured ACTIVE energy. `Sources` says which, and how long
/// the strap was worn, so EnergyEngine can split a strap total into resting and active. The Energy screen,
/// the Effort tile, the calorie goal, the coach and the explorer all read through here.
enum DayEnergy {

    /// Metric-series key of the worn seconds the engine stores beside each strap day's calorie total.
    static let wornSecondsKey = "strap_worn_s"
    /// Metric-series key of a device's worn seconds over the calendar day (`Calories.wornSeconds`), stored
    /// under the device's own id (the strap's computed id, `fitbit-health`). The same window and rule for every
    /// device, so the day figures can come from the one worn longest (`Repository.dayOwners`).
    static let dayWornSecondsKey = "worn_day_s"

    struct Sources: Equatable, Sendable {
        /// Days whose figure is an import's measured active energy (`Repository.activeKcalDays`).
        var activeKcalDays: Set<String> = []
        /// Worn seconds behind each strap day's total (`Repository.strapWornSecondsByDay`).
        var wornSecondsByDay: [String: Double] = [:]
    }

    /// EnergyEngine's inputs for one day's stored figure. An imported active figure enters as measured
    /// active energy (the engine models the basal half); a strap figure enters as the worn-time total.
    static func inputs(_ row: DailyMetric, sources: Sources) -> EnergyEngine.DayInputs {
        if sources.activeKcalDays.contains(row.day) {
            return .init(day: row.day, appleActiveKcal: row.activeKcalEst, steps: row.steps)
        }
        return .init(day: row.day, strapTotalKcal: row.activeKcalEst,
                     strapCoverageSeconds: sources.wornSecondsByDay[row.day].map { Int($0.rounded()) },
                     steps: row.steps)
    }

    /// A complete past day's energy from its merged row.
    static func pastDay(_ row: DailyMetric, sources: Sources, profile: UserProfile) -> DailyEnergySummary {
        EnergyEngine.summarize(inputs(row, sources: sources), profile: profile)
    }

    /// The day's active energy (above resting), or nil when nothing measured it or the strap's worn time
    /// is unknown (a day scored before worn time was stored).
    static func activeKcal(_ row: DailyMetric, sources: Sources, profile: UserProfile) -> Double? {
        guard row.activeKcalEst != nil else { return nil }
        return pastDay(row, sources: sources, profile: profile).activeBurnedSoFar
    }

    /// The day's total burn, or nil when nothing measured it.
    static func totalKcal(_ row: DailyMetric, sources: Sources, profile: UserProfile) -> Double? {
        guard row.activeKcalEst != nil else { return nil }
        return pastDay(row, sources: sources, profile: profile).totalBurnedSoFar
    }
}

extension Repository {
    /// What `DayEnergy` needs to read this repository's calorie figures correctly.
    var energySources: DayEnergy.Sources {
        DayEnergy.Sources(activeKcalDays: activeKcalDays, wornSecondsByDay: strapWornSecondsByDay)
    }
}
