import Foundation

// SleepNeed.swift — TONIGHT'S sleep need by WHOOP's STRUCTURE, with NOOP's own baseline.
//
// The baseline weights, strain curve and
// its night-share debt term are not known, so every numeric weight below is a TRIAL-TUNABLE
// estimate and marked as such. The shape:
//
//     tonightNeed = baselineNeed            // personalized, #242 need (SleepModel.debtNeedMin)
//                 + strainAddOn             // yesterday's effort raises tonight's need
//                 + repayment               // what the debt ledger already says is still owed
//                 − napCredit               // naps banked today, before tonight's scoring pass
//
// The OWNER-SETTLED data-flow rule (one-way, ledger → target):
//   * `SleepDebt.ledger` measures each night against that night's total need: baseline, its carried
//     debt, and `nightAdjustments` (the day before's strain add-on less that day's naps), the way
//     Debt replays closest. `SleepDebt` already folds its 55 % carry into
//     the running balance, so `repayment` reads the ledger's existing estimate at full share (a
//     SECOND carry on top would double-count; that is why `repaymentShare` is 1.0 and the cap, not
//     a re-carry, is what bounds it).
//   * A nap lowers the need of the night AFTER it. `napCredit` is today's naps, which no recorded
//     night has counted yet.
//   * Nothing reads `Tonight` back into `SleepDebt` or `personalizedNeedHours`. The score reads the
//     same recipe through `nightNeedHours`, one value per night.
public enum SleepNeed {

    // MARK: - Trial-tunable weights (the trial tunes these)

    /// Effort (0–100 axis, the stored `DailyMetric.strain`) below which yesterday earns no add-on:
    /// quiet days must not move tonight's need.
    public static let strainAddOnFloorEffort = 30.0
    /// The add-on at FULL effort (100 on the 0–100 axis). Linear ramp between floor and 100, capped
    /// here; WHOOP's real curve is proprietary and likely non-linear — the trial reshapes it.
    public static let strainAddOnCapMinutes = 60.0
    /// Share of the ledger's actionable debt `repayment` carries into tonight. 1.0 = the balance
    /// exactly as the ledger computed it (its own 55 % night-carry already happened inside the
    /// ledger) — NOT a second, stacked compounding.
    public static let repaymentShare = 1.0
    /// Cap the repayment term so one heavy debt asks for a longer night, never an absurd one
    /// (WHOOP's Sleep Coach similarly bounds its recommendation).
    public static let maxRepaymentMinutes = 120.0

    // MARK: - Per-night need

    /// Minutes added to each night's need, keyed by the day the night ends: the strain add-on of the
    /// calendar day before, less that day's naps. A day with no record adds nothing, so a gap never
    /// lends a night someone else's strain. Days with nothing to add are absent.
    public static func nightAdjustments(strainByDay: [String: Double],
                                        napMinByDay: [String: Double] = [:]) -> [String: Double] {
        var out: [String: Double] = [:]
        for (day, strain) in strainByDay {
            guard let night = CorrelationEngine.shiftDay(day, by: 1) else { continue }
            out[night, default: 0] += strainAddOn(strain: strain)
        }
        for (day, nap) in napMinByDay where nap > 0 {
            guard let night = CorrelationEngine.shiftDay(day, by: 1) else { continue }
            out[night, default: 0] -= nap
        }
        return out.filter { $0.value != 0 }
    }

    /// The "yyyy-MM-dd" key of the calendar day before a night's day.
    public static func dayBefore(_ day: String) -> String? { CorrelationEngine.shiftDay(day, by: -1) }

    /// Each night's total need in hours, for the sleep score: baseline, adjustments, and the debt
    /// carried into that night (capped like `maxRepaymentMinutes`, as `tonight` caps it).
    /// `baseMinutesByDay` gives a night its own base (the need learned from the nights before it); a night not in
    /// it reads `baseMinutes`. The carried debt is weighed against the same base the night is scored with.
    public static func nightNeedHours(series: [(day: String, totalSleepMin: Double?)],
                                      baseMinutes: Double,
                                      adjustMinByDay: [String: Double],
                                      baseMinutesByDay: [String: Double] = [:],
                                      window: Int = SleepDebt.defaultWindowNights) -> [String: Double] {
        let usable = series.filter { ($0.totalSleepMin ?? 0) > 0 }
        var out: [String: Double] = [:]
        out.reserveCapacity(usable.count)
        for (index, row) in usable.enumerated() {
            out[row.day] = nightNeedMinutes(night: row.day, before: Array(usable[max(0, index - window)..<index]),
                                            baseMinutes: baseMinutesByDay[row.day] ?? baseMinutes,
                                            adjustMinByDay: adjustMinByDay, window: window) / 60
        }
        return out
    }

    /// The need of the night that ends on `night` (minutes), before it is recorded: the number
    /// `nightNeedHours` scores that night with once it is in, given the same base, strain and naps.
    /// The plan for the coming night (bedtime, the alarm row, the bedtime nudge) reads this, so it asks
    /// for the need the ring will measure the night against. Only nights before `night` carry debt.
    public static func plannedNightNeedMinutes(night: String,
                                               series: [(day: String, totalSleepMin: Double?)],
                                               baseMinutes: Double,
                                               adjustMinByDay: [String: Double],
                                               window: Int = SleepDebt.defaultWindowNights) -> Double {
        let before = series.filter { $0.day < night && ($0.totalSleepMin ?? 0) > 0 }.suffix(window)
        return nightNeedMinutes(night: night, before: Array(before), baseMinutes: baseMinutes,
                                adjustMinByDay: adjustMinByDay, window: window)
    }

    /// The day key of the coming night: the night after the newest recorded one, and never one that
    /// ended before `today` (the 04:00 logical day), so a missed night does not leave the plan behind.
    public static func comingNightDay(latestNight: String?, today: String) -> String? {
        let afterToday = CorrelationEngine.shiftDay(today, by: 1)
        guard let latestNight, let afterLatest = CorrelationEngine.shiftDay(latestNight, by: 1) else { return afterToday }
        guard let afterToday else { return afterLatest }
        return max(afterLatest, afterToday)
    }

    /// One night's need: its base, its adjustment, and the debt the nights `before` it carry, capped.
    private static func nightNeedMinutes(night: String, before: [(day: String, totalSleepMin: Double?)],
                                         baseMinutes: Double, adjustMinByDay: [String: Double],
                                         window: Int) -> Double {
        let carried = SleepDebt.ledger(series: before, needHours: baseMinutes / 60,
                                       adjustMinByDay: adjustMinByDay, window: window).magnitudeMin
        let minutes = baseMinutes + (adjustMinByDay[night] ?? 0)
            + min(carried * repaymentShare, maxRepaymentMinutes)
        return max(minutes, 0)
    }

    // MARK: - The recipe

    /// One night's tonight-need read-out, piecewise so a surface can name its parts.
    public struct Tonight: Equatable, Sendable {
        /// The personalized baseline this night is computed from (minutes) — `debtNeedMin`.
        public let baseMin: Double
        /// Yesterday's-effort add-on (minutes).
        public let strainAddOnMin: Double
        /// The debt ledger's still-owed estimate, carried into tonight (minutes).
        public let repaymentMin: Double
        /// Today's not-yet-ledgered naps (minutes) — reduces what the night still owes.
        public let napCreditMin: Double
        /// The display number: `max(0, base + addOn + repayment − napCredit)`.
        public var totalMin: Double {
            max(0, baseMin + strainAddOnMin + repaymentMin - napCreditMin)
        }

        public init(baseMin: Double, strainAddOnMin: Double, repaymentMin: Double, napCreditMin: Double) {
            self.baseMin = baseMin
            self.strainAddOnMin = strainAddOnMin
            self.repaymentMin = repaymentMin
            self.napCreditMin = napCreditMin
        }
    }

    /// The add-on one night of effort (0–100 stored Effort axis) demands of tonight's sleep.
    /// Linear between `strainAddOnFloorEffort` (zero) and full effort (the cap); nil strain (no
    /// readable effort for yesterday) earns nothing — never guess a need from missing data.
    public static func strainAddOn(strain: Double?) -> Double {
        guard let strain else { return 0 }
        let clamped = min(max(strain, strainAddOnFloorEffort), 100.0)
        let share = (clamped - strainAddOnFloorEffort) / (100.0 - strainAddOnFloorEffort)
        return share * strainAddOnCapMinutes
    }

    /// The full recipe. `debtBalanceMin` is the LEDGER's signed balance (negative = debt, per the
    /// ledger's own convention); a positive balance (surplus, which the ledger never reports) is
    /// treated as zero repayment, never as a reduced need.
    public static func tonight(baseMinutes: Double,
                               strain: Double?,
                               ledgerDebtBalanceMin: Double?,
                               napMinutesNotInLedger: Double = 0) -> Tonight {
        let debt = ledgerDebtBalanceMin ?? 0
        let owed = debt < 0 ? -debt : 0
        let repayment = min(owed * repaymentShare, maxRepaymentMinutes)
        let nap = max(napMinutesNotInLedger, 0)
        return Tonight(baseMin: baseMinutes,
                       strainAddOnMin: strainAddOn(strain: strain),
                       repaymentMin: repayment,
                       napCreditMin: nap)
    }
}
