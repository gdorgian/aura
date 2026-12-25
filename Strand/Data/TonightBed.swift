import Foundation
import StrandAnalytics

/// Tonight's bedtime for what does not hold the day's record (Nutrition, the time-of-day cards, the bedtime notice).
/// `EveningPlan.Night.tonight` decides it, from the figures Today last read, as it does for the alarm row and the tile.
@MainActor enum TonightBed {
    /// Set by `NoopDayStore` with each day it reads; nil until then, and the usual bedtime stands.
    static var night: EveningPlan.Night?

    /// The bedtime counted back from the alarm that ends the coming night; nil without one.
    /// `need`: the coming night's need, for a caller that knows it before Today was read.
    static func byAlarm(need: Double? = nil, now: Date = Date()) -> EveningPlan.LightsOut? {
        let night = Self.night ?? need.map { EveningPlan.Night(needMin: $0, adviceMinute: nil, wokeAt: nil) }
        guard let bed = night?.tonight(alarm: AppModel.shared?.nextWakeAlarm, now: now), bed.alarm != nil else { return nil }
        return bed
    }

    /// `byAlarm` as a minute of the day.
    static func alarmMinute(now: Date = Date()) -> Int? {
        byAlarm(now: now).map {
            let c = Calendar.current.dateComponents([.hour, .minute], from: $0.at)
            return (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
    }
}
