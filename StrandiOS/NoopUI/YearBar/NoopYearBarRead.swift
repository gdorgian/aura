#if os(iOS)
import Foundation
import StrandFitness

/// What the year bar's screens say, worked out once from the days and handed to them whole, so no screen counts.
struct NoopYearBarRead: Equatable, Sendable {
    /// One goal as it can be chosen.
    struct Offer: Equatable, Sendable, Identifiable {
        let goal: YearBarGoal
        let limit: YearBarLimit
        /// Last year of it; nil while there is only a week to go on.
        var past: YearBarPast?
        var heights: [YearBarHeight] = []
        /// The seven days before today, oldest first; nil for a day without a measure.
        var week: [Bool?] = []
        var id: YearBarGoal { goal }

        var suggested: YearBarHeight? { heights.first { $0.kind == .you || $0.kind == .hold } }
    }

    /// The best of last year.
    struct Bests: Equatable, Sendable {
        struct Day: Equatable, Sendable {
            let day: YearBarDay
            let value: Double
            var sport = ""
        }
        var goal: YearBarGoal
        var limit: YearBarLimit
        var past: YearBarPast
        var longestNight: Day?
        var mostSteps: Day?
        var longestSession: Day?
        var count: Int { [longestNight, mostSteps, longestSession].compactMap { $0 }.count }
    }

    /// Where a locked bar stands.
    struct Standing: Equatable, Sendable {
        /// Counted from 1 January to today.
        var count = 0.0
        var months = [Double](repeating: 0, count: 12)
        var ahead = 0
        var reached = false
        /// What is left, a week.
        var weekly = 0.0
        /// This week from Monday, while the bar is a weekly one.
        var weekCount = 0
        /// When the week or the direction becomes a number, and the heights once it has.
        var numberDay: YearBarDay?
        var number: Offer?
        /// What the check-in that waits says.
        var checkIn: CheckIn?
        /// This month so far, behind the card on every other day.
        var soFar: CheckIn?
    }

    /// One month and the year up to its end: the month just finished for the check-in, or this one so far.
    struct CheckIn: Equatable, Sendable {
        /// "2027-03", the month whose check-in waits; nil for a look in between, when the bar stays where it is.
        let key: String?
        /// The month it is about, 1 to 12.
        let month: Int
        let monthCount: Double
        let count: Double
        let months: [Double]
        let ahead: Int
        /// A bar still within reach, when the present one is not.
        var lower: Double?
        /// The month whose pace the lower bar keeps, 0 for January.
        var bestMonth: Int?
        var weekly = 0.0
        var lowerWeekly = 0.0
        /// Nights without a reading.
        var missing = 0
        /// The usual sleep time, minutes after noon: on this month's full nights, and in this month and the best one.
        var asleepFull: Double?
        var asleepMonth: Double?
        var asleepBest: Double?
        /// What the wearer may move the bar to: the three heights of the year as it goes, and the bar itself.
        var move: Offer
    }

    var today: YearBarDay
    var tier: YearBarMath.Tier = .direction
    var offers: [Offer] = []
    var suggested: YearBarGoal?
    var bests: Bests?
    /// Named on the screens without a number: when it would come if the bar were locked today.
    var numberDay: YearBarDay
    /// The days of this week or month so far, for "Seven days in".
    var daysIn = 0
    var standing: Standing?

    // MARK: Making it

    static func make(_ read: YearBarInputs, today: YearBarDay, record: YearBarRecord?, waterOn: Bool) -> NoopYearBarRead {
        var inputs = read
        // Today's strain is still rising: an easy day counted in the morning would be taken back after a workout.
        inputs.strain[today] = nil
        let year = today.year
        let last = (YearBarDay(year - 1, 1, 1), YearBarDay(year - 1, 12, 31))
        let first = YearBarDay(year, 1, 1)
        let worn = inputs.worn
        let yesterday = today.adding(-1)
        let measuredBefore: (YearBarDay) -> Int = { day in worn.reduce(0) { $1 < day ? $0 + 1 : $0 } }
        let recorded = measuredBefore(today)
        var out = NoopYearBarRead(today: today, numberDay: YearBarMath.firstNumber(locked: today, today: today, measured: recorded))
        out.daysIn = recorded

        if let record, record.year == year, record.locked, let goal = record.goal {
            out.standing = standing(goal, inputs: inputs, record: record, today: today, measured: measuredBefore)
            return out
        }

        out.tier = YearBarMath.tier(lastYear: worn.reduce(0) { $1 >= last.0 && $1 <= last.1 ? $0 + 1 : $0 },
                                    soFar: worn.reduce(0) { $1 >= first && $1 < today ? $0 + 1 : $0 })
        switch out.tier {
        case .year:
            // The limits come from last year's days alone, the ones the number is made from.
            let before = inputs.within(last.0, last.1)
            var past: [YearBarGoal: YearBarPast] = [:]
            for goal in YearBarGoal.allCases where goal != .water || waterOn {
                guard let limit = YearBarMath.limit(goal, inputs: before) else { continue }
                let count = YearBarCount(goal, limit: limit, inputs: inputs)
                guard let p = YearBarPast(count, year: year - 1), p.measured >= 90, p.total > 0 else { continue }
                let heights = heights(goal, limit: limit, past: p, strain: before.strain, days: YearBarDay.days(inYear: year))
                guard !heights.isEmpty else { continue }
                past[goal] = p
                out.offers.append(Offer(goal: goal, limit: limit, past: p, heights: heights))
            }
            out.suggested = YearBarMath.suggested(past) ?? out.offers.first?.goal
            out.bests = bests(before, past: past, offers: out.offers, suggested: out.suggested)
            if out.offers.isEmpty { out.tier = .direction }
        case .week:
            for goal in YearBarGoal.allCases where goal.countsDays && (goal != .water || waterOn) {
                guard let limit = YearBarMath.limit(goal, inputs: inputs) else { continue }
                let count = YearBarCount(goal, limit: limit, inputs: inputs)
                let measured = count.measured(last.0, yesterday)
                guard measured >= 5 else { continue }
                let average = YearBarMath.week(total: count.total(last.0, yesterday), measured: measured)
                out.offers.append(Offer(goal: goal, limit: limit, heights: YearBarMath.weekHeights(goal, average: average),
                                        week: (1...7).reversed().map { back in count.days[today.adding(-back)].map { $0 > 0 } }))
            }
            out.suggested = out.offers.first?.goal
            if out.offers.isEmpty { out.tier = .direction }
        case .direction: break
        }
        if out.tier == .direction {
            out.offers = [YearBarGoal.fullNights, .easyDays, .sessions, .water].filter { $0 != .water || waterOn }
                .map { Offer(goal: $0, limit: YearBarLimit()) }
            out.suggested = .fullNights
        }
        return out
    }

    private static func heights(_ goal: YearBarGoal, limit: YearBarLimit, past: YearBarPast, strain: [YearBarDay: Double],
                                days: Int) -> [YearBarHeight] {
        if goal == .distance {
            return YearBarMath.distanceHeights(last: past.total, most: past.bestPace, nice: { PeriodGoal.nice($0, .distance) },
                                               step: { PeriodGoal.step($0, .distance) })
        }
        var hard: Double?
        if goal == .easyDays, let from = limit.hard, past.measured > 0 {
            // Hard days in a year, a part year carried to a whole one as its easy days are.
            let sum = Double(strain.values.reduce(0) { $1 >= from ? $0 + 1 : $0 })
            hard = past.isPace && past.months.reduce(0, +) > 0 ? sum * past.total / past.months.reduce(0, +) : sum
        }
        return YearBarMath.heights(last: past.total, most: YearBarMath.most(goal, bestPace: past.bestPace, hardDays: hard, days: days))
    }

    private static func bests(_ inputs: YearBarInputs, past: [YearBarGoal: YearBarPast], offers: [Offer],
                              suggested: YearBarGoal?) -> Bests? {
        guard let goal = past[.fullNights] != nil ? .fullNights : suggested, let p = past[goal], p.bestMonth != nil,
              let offer = offers.first(where: { $0.goal == goal }) else { return nil }
        // The later of two alike, so the same year always reads the same.
        func top(_ days: [YearBarDay: Double]) -> Bests.Day? {
            days.max { ($0.value, $0.key) < ($1.value, $1.key) }.flatMap { $0.value > 0 ? Bests.Day(day: $0.key, value: $0.value) : nil }
        }
        let session = inputs.sessions.max { ($0.hours, $0.day) < ($1.hours, $1.day) }
        let out = Bests(goal: goal, limit: offer.limit, past: p, longestNight: top(inputs.asleepMin), mostSteps: top(inputs.steps),
                        longestSession: session.map { Bests.Day(day: $0.day, value: $0.hours * 60, sport: $0.sport) })
        return out.count >= 2 ? out : nil
    }

    private static func standing(_ goal: YearBarGoal, inputs: YearBarInputs, record: YearBarRecord, today: YearBarDay,
                                 measured: (YearBarDay) -> Int) -> Standing {
        let year = today.year, length = YearBarDay.days(inYear: year), first = YearBarDay(year, 1, 1)
        // A direction chosen before there were enough days has its limits from the days there are now.
        let limit = record.hasLimit ? record.limit : YearBarMath.limit(goal, inputs: inputs) ?? record.limit
        let count = YearBarCount(goal, limit: limit, inputs: inputs)
        var out = Standing(count: count.total(first, today), months: count.months(of: year, through: today))
        guard let bar = record.bar else {
            let monday = today.adding(-today.weekday)
            out.weekCount = Int(count.total(monday, today))
            guard let lockedOn = record.lockedOn.flatMap(YearBarDay.init(key:)) else { return out }
            if let came = YearBarMath.numberCame(locked: lockedOn, today: today, measured: measured) {
                out.numberDay = came
                out.number = firstNumber(goal, limit: limit, count: count, strain: inputs.strain, today: today)
            } else {
                out.numberDay = YearBarMath.firstNumber(locked: lockedOn, today: today, measured: measured(today))
            }
            return out
        }
        out.reached = out.count >= bar
        out.ahead = ahead(goal, count: out.count, bar: bar, daysGone: today.ofYear, days: length)
        out.weekly = YearBarMath.weekly(bar: bar, count: out.count, daysLeft: length - today.ofYear + 1)
        func month(_ key: String?, _ end: YearBarDay) -> CheckIn {
            checkIn(key, goal: goal, limit: limit, bar: bar, count: count, inputs: inputs, end: end, seen: min(end, today.adding(-1)))
        }
        // To the end of the month before, whenever in the month it is opened.
        out.checkIn = YearBarMath.checkIn(today: today, record: record).map { month($0, YearBarDay(year, today.month, 1).adding(-1)) }
        out.soFar = month(nil, today)
        return out
    }

    /// A distance is ahead by whole kilometres, not by the metre.
    private static func ahead(_ goal: YearBarGoal, count: Double, bar: Double, daysGone: Int, days: Int) -> Int {
        let metres = YearBarMath.ahead(count: count, bar: bar, daysGone: daysGone, days: days)
        return goal == .distance ? metres / 1000 * 1000 : metres
    }

    /// The number a week or a direction becomes, and the heights around it.
    private static func firstNumber(_ goal: YearBarGoal, limit: YearBarLimit, count: YearBarCount, strain: [YearBarDay: Double],
                                    today: YearBarDay) -> Offer {
        let year = today.year, first = YearBarDay(year, 1, 1), before = today.adding(-1)
        let start = YearBarDay(year - 1, 1, 1)
        let left = YearBarDay.days(inYear: year) - before.ofYear
        let week = YearBarMath.week(total: count.total(start, before), measured: count.measured(start, before))
        let number = max(5, YearBarMath.carried(count: count.total(first, before), week: week, daysLeft: left))
        // The hard days so far, as a year of them.
        let hard = limit.hard.map { from in
            Double(strain.reduce(0) { $1.key >= first && $1.key <= before && $1.value >= from ? $0 + 1 : $0 })
                * Double(YearBarDay.days(inYear: year)) / Double(before.ofYear)
        }
        var heights = YearBarMath.heights(last: number, most: pace(goal, count: count, hardDays: hard, through: before))
        // The steps are a whole year's; a number that comes late asks more a month than they say.
        if today.month > 3 { heights = heights.map { YearBarHeight(kind: $0.kind, value: $0.value, step: .none) } }
        return Offer(goal: goal, limit: limit, heights: heights)
    }

    /// The best month so far as a year, for what the bar may ask while the year runs.
    private static func pace(_ goal: YearBarGoal, count: YearBarCount, hardDays: Double?, through day: YearBarDay) -> Double {
        let length = Double(YearBarDay.days(inYear: day.year))
        let months = count.months(of: day.year, through: day)
        let best = months.indices.map { months[$0] / Double(YearBarDay.days(in: $0 + 1, of: day.year)) }.max() ?? 0
        return YearBarMath.most(goal, bestPace: best * length, hardDays: hardDays, days: Int(length))
    }

    /// `seen`: the last day whose missing reading means the strap was off; tonight's night is still to come.
    private static func checkIn(_ key: String?, goal: YearBarGoal, limit: YearBarLimit, bar: Double, count: YearBarCount,
                                inputs: YearBarInputs, end: YearBarDay, seen: YearBarDay) -> CheckIn {
        let year = end.year, first = YearBarDay(year, 1, 1)
        let length = YearBarDay.days(inYear: year), left = length - end.ofYear
        let months = count.months(of: year, through: end)
        let sum = count.total(first, end)
        let monthStart = YearBarDay(end.year, end.month, 1)
        var out = CheckIn(key: key, month: end.month, monthCount: months[end.month - 1], count: sum, months: months,
                          ahead: ahead(goal, count: sum, bar: bar, daysGone: end.ofYear, days: length),
                          move: Offer(goal: goal, limit: limit, heights: moves(goal, bar: bar, count: count, sum: sum, end: end)))
        out.weekly = YearBarMath.weekly(bar: bar, count: sum, daysLeft: left)
        if key != nil, out.ahead < 0, let lower = YearBarMath.lowerBar(bar: bar, count: sum, months: months, year: year, daysLeft: left,
                                                                       round: { goal == .distance ? PeriodGoal.nice($0, .distance) : YearBarMath.toFive($0) }) {
            out.lower = lower
            out.lowerWeekly = YearBarMath.weekly(bar: lower, count: sum, daysLeft: left)
        }
        let paces = months.indices.map { months[$0] / Double(YearBarDay.days(in: $0 + 1, of: year)) }
        out.bestMonth = paces.max().flatMap { top in top > 0 ? paces.lastIndex(of: top) : nil }
        if goal == .fullNights || goal == .asleepBy, let began = count.days.keys.min() {
            let from = max(began, monthStart)
            out.missing = from > seen ? 0 : max(0, seen.number - from.number + 1 - count.measured(from, seen))
        }
        if goal == .fullNights {
            func usual(_ m: Int, full: Bool) -> Double? {
                let from = YearBarDay(year, m, 1), to = from.nextMonth.adding(-1)
                let times = inputs.onset.filter { $0.key >= from && $0.key <= to && (!full || (count.days[$0.key] ?? 0) > 0) }.map(\.value)
                return times.count >= 5 ? YearBarMath.quantile(times, 0.5) : nil
            }
            out.asleepFull = usual(end.month, full: true)
            out.asleepMonth = usual(end.month, full: false)
            if let best = out.bestMonth, best + 1 != end.month { out.asleepBest = usual(best + 1, full: false) }
        }
        return out
    }

    /// At a check-in the bar goes up or down from where it is, by twelve or a step of distance, kept within what is
    /// counted already and what the year can still hold. The step has no words: what it asks a month grows as the year
    /// goes, and the page says what each height asks a week.
    private static func moves(_ goal: YearBarGoal, bar: Double, count: YearBarCount, sum: Double, end: YearBarDay) -> [YearBarHeight] {
        let left = Double(YearBarDay.days(inYear: end.year) - end.ofYear)
        // Never past what is left of the year: every day of it, or six sessions a week.
        let most: Double
        let step: Double
        switch goal {
        case .distance:
            step = PeriodGoal.step(bar, .distance)
            most = .infinity
        case .activeHours:
            step = 12
            most = .infinity
        case .sessions:
            step = 12
            most = sum + left * 6 / 7
        case .easyDays:
            step = 12
            most = sum + left / 2
        default:
            step = 12
            most = sum + left
        }
        let down = goal == .distance ? bar - step : YearBarMath.toFive(bar - step)
        let up = goal == .distance ? bar + step : YearBarMath.toFive(bar + step)
        var out: [YearBarHeight] = []
        if down > sum, down > 0 { out.append(YearBarHeight(kind: .easier, value: down, step: .none)) }
        out.append(YearBarHeight(kind: .hold, value: bar, step: .none))
        if up <= most { out.append(YearBarHeight(kind: .harder, value: up, step: .none)) }
        return out
    }
}

extension YearBarInputs {
    /// Only the days from `first` to `last`.
    func within(_ first: YearBarDay, _ last: YearBarDay) -> YearBarInputs {
        func cut(_ days: [YearBarDay: Double]) -> [YearBarDay: Double] { days.filter { $0.key >= first && $0.key <= last } }
        return YearBarInputs(asleepMin: cut(asleepMin), onset: cut(onset), strain: cut(strain), water: cut(water),
                             sessions: sessions.filter { $0.day >= first && $0.day <= last }, steps: cut(steps))
    }
}

extension YearBarRecord {
    /// Whether what a day must reach was fixed when the bar was locked.
    var hasLimit: Bool {
        switch goal {
        case .asleepBy: limit.asleepBy != nil
        case .easyDays: limit.hard != nil && limit.easy != nil
        case .distance: limit.sport != nil
        default: true
        }
    }
}
#endif
