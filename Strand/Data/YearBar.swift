import Foundation

// The year bar (24 Dec 2026): one goal for the year, set in January, drawn as a bar of light on the horizon.
//
// Everything here is plain arithmetic on days, without a screen, a store or a clock. A day is a calendar date, never a
// span of seconds, so a leap year, a change of clocks or a flight does not move a count.

/// A calendar date: "2027-02-14".
struct YearBarDay: Hashable, Comparable, Sendable {
    let year: Int
    /// 1 to 12.
    let month: Int
    let day: Int

    init(_ year: Int, _ month: Int, _ day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// A stored day key.
    init?(key: String) {
        let parts = key.split(separator: "-")
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), d >= 1, d <= Self.days(in: m, of: y) else { return nil }
        self.init(y, m, d)
    }

    /// The wearer's date at `moment`, in their time zone.
    init(_ moment: Date, timeZone: TimeZone = .current) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: moment)
        self.init(c.year ?? 2000, c.month ?? 1, c.day ?? 1)
    }

    var key: String { String(format: "%04d-%02d-%02d", year, month, day) }
    /// "2027-02", what a check-in is filed under.
    var monthKey: String { String(format: "%04d-%02d", year, month) }

    static func < (a: Self, b: Self) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    static func days(in month: Int, of year: Int) -> Int {
        switch month {
        case 2: days(inYear: year) == 366 ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    static func days(inYear year: Int) -> Int { (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 366 : 365 }

    /// 1 January is 1.
    var ofYear: Int { (1..<month).reduce(day) { $0 + Self.days(in: $1, of: year) } }

    /// Days since a fixed day, so two dates subtract.
    var number: Int {
        let y = year - 1
        return y * 365 + y / 4 - y / 100 + y / 400 + ofYear
    }

    /// Monday is 0.
    var weekday: Int { (number - 1) % 7 }

    func adding(_ days: Int) -> YearBarDay {
        var y = year, n = ofYear + days
        while n < 1 { y -= 1; n += Self.days(inYear: y) }
        while n > Self.days(inYear: y) { n -= Self.days(inYear: y); y += 1 }
        var m = 1
        while n > Self.days(in: m, of: y) { n -= Self.days(in: m, of: y); m += 1 }
        return YearBarDay(y, m, n)
    }

    /// The first of the next month.
    var nextMonth: YearBarDay { month == 12 ? YearBarDay(year + 1, 1, 1) : YearBarDay(year, month + 1, 1) }
}

/// What the year can be about. The stored names stay.
enum YearBarGoal: String, Codable, CaseIterable, Sendable {
    case fullNights, asleepBy, easyDays, sessions, activeHours, water, distance

    /// Counted by the day, so a week of them reads as a number out of seven.
    var countsDays: Bool { self != .activeHours && self != .distance }
}

/// What a day must reach to count. Fixed when the bar is locked, so a day that counted goes on counting.
struct YearBarLimit: Codable, Equatable, Sendable {
    /// Asleep by: minutes after noon.
    var asleepBy: Double?
    /// Easy days: the strain from which a day was hard, and up to which the next one was easy.
    var hard: Double?
    var easy: Double?
    /// Distance: the sport.
    var sport: String?

    /// A full night, the same as the Full Nights trophy.
    static let fullNight = 420.0
    static let water = 0.8
}

/// The days a count is made from, already read and keyed by date.
struct YearBarInputs: Equatable, Sendable {
    struct Session: Equatable, Sendable {
        var day: YearBarDay
        var hours: Double
        var metres: Double
        var sport: String
    }
    var asleepMin: [YearBarDay: Double] = [:]
    /// When the main night began, minutes after noon, by the day it ended.
    var onset: [YearBarDay: Double] = [:]
    var strain: [YearBarDay: Double] = [:]
    /// The day's water as a share of its need; a day with nothing logged is not here.
    var water: [YearBarDay: Double] = [:]
    var sessions: [Session] = []
    var steps: [YearBarDay: Double] = [:]

    /// Every day something was measured.
    var worn: Set<YearBarDay> { Set(asleepMin.keys).union(onset.keys).union(strain.keys) }
}

/// One goal's count, by day.
struct YearBarCount: Equatable, Sendable {
    /// What each day added; a measured day that added nothing is 0.
    var days: [YearBarDay: Double] = [:]

    init(days: [YearBarDay: Double] = [:]) { self.days = days }

    init(_ goal: YearBarGoal, limit: YearBarLimit, inputs: YearBarInputs) {
        switch goal {
        case .fullNights: days = inputs.asleepMin.mapValues { $0 >= YearBarLimit.fullNight ? 1 : 0 }
        case .asleepBy:
            let by = limit.asleepBy ?? 0
            days = inputs.onset.mapValues { $0 <= by ? 1 : 0 }
        case .easyDays:
            let hard = limit.hard ?? .infinity, easy = limit.easy ?? -.infinity
            for (day, strain) in inputs.strain {
                days[day] = strain <= easy && (inputs.strain[day.adding(-1)] ?? -.infinity) >= hard ? 1 : 0
            }
        case .water: days = inputs.water.mapValues { $0 >= YearBarLimit.water ? 1 : 0 }
        case .sessions, .activeHours, .distance:
            for day in inputs.worn { days[day] = 0 }
            for s in inputs.sessions {
                switch goal {
                case .activeHours: days[s.day, default: 0] += s.hours
                case .distance: days[s.day, default: 0] += s.sport == limit.sport ? s.metres : 0
                default: days[s.day, default: 0] += 1
                }
            }
        }
    }

    /// From `first` up to and with `last`.
    func total(_ first: YearBarDay, _ last: YearBarDay) -> Double {
        days.reduce(0) { $1.key >= first && $1.key <= last ? $0 + $1.value : $0 }
    }

    func measured(_ first: YearBarDay, _ last: YearBarDay) -> Int {
        days.reduce(0) { $1.key >= first && $1.key <= last ? $0 + 1 : $0 }
    }

    /// January first.
    func months(of year: Int, through last: YearBarDay) -> [Double] {
        var out = [Double](repeating: 0, count: 12)
        for (day, amount) in days where day.year == year && day <= last { out[day.month - 1] += amount }
        return out
    }
}

/// A finished year of one goal: what it came to, its best month, and how much of it was measured.
struct YearBarPast: Equatable, Sendable {
    let year: Int
    /// The year's total, a part year carried to a whole one.
    let total: Double
    /// Aura was not there from January on: the total is a pace.
    let isPace: Bool
    let months: [Double]
    let measured: Int

    init(year: Int, total: Double, isPace: Bool = false, months: [Double], measured: Int) {
        self.year = year
        self.total = total
        self.isPace = isPace
        self.months = months
        self.measured = measured
    }

    /// Nil for a year with no day of it.
    init?(_ count: YearBarCount, year: Int) {
        let first = YearBarDay(year, 1, 1), last = YearBarDay(year, 12, 31)
        guard let began = count.days.keys.filter({ $0.year == year }).min() else { return nil }
        let sum = count.total(first, last)
        let length = YearBarDay.days(inYear: year)
        // A first week without the strap is still the whole year.
        let part = began.ofYear > 14
        self.init(year: year, total: part ? sum * Double(length) / Double(length - began.ofYear + 1) : sum, isPace: part,
                  months: count.months(of: year, through: last), measured: count.measured(first, last))
    }

    /// The month with the most, 0 for January; the later of two alike. Nil when nothing counted.
    var bestMonth: Int? {
        guard let top = months.max(), top > 0 else { return nil }
        return months.lastIndex(of: top)
    }

    /// The best month kept up for a whole year.
    var bestPace: Double {
        months.indices.map { months[$0] / Double(YearBarDay.days(in: $0 + 1, of: year)) }.max().map { $0 * Double(YearBarDay.days(inYear: year)) } ?? 0
    }

    /// How far the best month was above the average one.
    var gap: Double { (months.max() ?? 0) - total / 12 }
}

/// One of the heights the bar can rest on.
struct YearBarHeight: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case easier, you, hold, harder }
    /// What it asks beyond last year; `less` is a little under it.
    enum Step: Equatable, Sendable { case none, month, twoWeeks, week, less }
    let kind: Kind
    let value: Double
    let step: Step
}

enum YearBarMath {
    static func toFive(_ v: Double) -> Double { (v / 5).rounded() * 5 }

    // MARK: How much there is to go on

    enum Tier: Equatable, Sendable {
        /// 90 days or more of last year: a number for the year.
        case year
        /// 5 to 89 days: a bar for the week.
        case week
        /// Under 5: a direction.
        case direction
    }

    static func tier(lastYear: Int, soFar: Int) -> Tier {
        if lastYear >= 90 { return .year }
        return lastYear + soFar >= 5 ? .week : .direction
    }

    // MARK: The three heights

    /// From last year's `last`: one more a month, one more every two weeks, one more a week. None passes `most`, the
    /// year at the pace of the best month; where that leaves nothing to add, the suggestion is to hold last year's.
    static func heights(last: Double, most: Double) -> [YearBarHeight] {
        let steps: [(YearBarHeight.Kind, Double, YearBarHeight.Step)] =
            [(.easier, 12, .month), (.you, 26, .twoWeeks), (.harder, 52, .week)]
        let all = steps.map { YearBarHeight(kind: $0.0, value: toFive(last + $0.1), step: $0.2) }
        if all[1].value <= most { return all.filter { $0.value <= most } }
        // More than the most already (every day trained): the bar comes down to it. A number that only rounds up past it is held.
        let held = last <= max(most, toFive(most))
        let whole = held ? last.rounded() : (most / 5).rounded(.down) * 5
        guard whole > 0 else { return [] }
        var out = [held ? YearBarHeight(kind: .hold, value: whole, step: .none) : YearBarHeight(kind: .you, value: whole, step: .less)]
        let less = toFive(whole - 12)
        if less > 0, less < whole { out.insert(YearBarHeight(kind: .easier, value: less, step: .less), at: 0) }
        if all[0].value <= most, all[0].value > whole { out.append(YearBarHeight(kind: .harder, value: all[0].value, step: .month)) }
        return out
    }

    /// The most a year of this goal may ask: the best month's pace, and room for rest.
    static func most(_ goal: YearBarGoal, bestPace: Double, hardDays: Double? = nil, days: Int = 365) -> Double {
        switch goal {
        // Six a week, so a rest day always fits.
        case .sessions: min(bestPace, 6 * Double(days) / 7)
        case .easyDays: min(bestPace, (hardDays ?? .infinity) * 0.9)
        default: bestPace
        }
    }

    /// Distance grows by a tenth, in the steps Goals rounds to (`nice` and `step` are `PeriodGoal`'s).
    static func distanceHeights(last: Double, most: Double, nice: (Double) -> Double, step: (Double) -> Double) -> [YearBarHeight] {
        let steady = nice(last), build = max(nice(last * 1.1), steady + step(steady))
        guard build <= most else { return [YearBarHeight(kind: .hold, value: steady, step: .none)] }
        var out = [YearBarHeight(kind: .easier, value: steady, step: .none), YearBarHeight(kind: .you, value: build, step: .none)]
        let harder = build + step(build)
        if harder <= most { out.append(YearBarHeight(kind: .harder, value: harder, step: .none)) }
        return out
    }

    /// The goal whose best month stands furthest above its average one. Sleep wins a tie. Hours and distance are not
    /// compared: they are not counted in days.
    static func suggested(_ past: [YearBarGoal: YearBarPast]) -> YearBarGoal? {
        var best: (goal: YearBarGoal, gap: Double)?
        for goal in [YearBarGoal.fullNights, .asleepBy, .easyDays, .sessions, .water] {
            guard let p = past[goal], p.total > 0 else { continue }
            if best == nil || p.gap > best!.gap + 0.0001 { best = (goal, p.gap) }
        }
        return best?.goal
    }

    // MARK: The week

    /// The average week so far, over the days that were measured.
    static func week(total: Double, measured: Int) -> Double { measured > 0 ? total / Double(measured) * 7 : 0 }

    static func weekHeights(_ goal: YearBarGoal, average: Double) -> [YearBarHeight] {
        let top = goal == .sessions ? 6 : 7
        let you = min(6, max(1, Int(average.rounded())))
        var out: [YearBarHeight] = []
        if you > 1 { out.append(YearBarHeight(kind: .easier, value: Double(you - 1), step: .none)) }
        out.append(YearBarHeight(kind: .you, value: Double(you), step: .none))
        if you < top { out.append(YearBarHeight(kind: .harder, value: Double(you + 1), step: .none)) }
        return out
    }

    // MARK: The first number

    /// When the week or the direction becomes a number: the first 1st of a month after `locked` with 20 measured days
    /// behind it, February at the earliest. `measured` counts the days before `today`; those still to come are taken as
    /// worn, so the date moves on by a month when they are not.
    static func firstNumber(locked: YearBarDay, today: YearBarDay, measured: Int) -> YearBarDay {
        var first = max(max(locked, today.adding(-1)).nextMonth, YearBarDay(locked.year, 2, 1))
        while measured + max(0, first.number - today.number) < 20 { first = first.nextMonth }
        return first
    }

    /// The 1st on which the number came, or nil while it is still to come. `measured` counts the days before a date.
    static func numberCame(locked: YearBarDay, today: YearBarDay, measured: (YearBarDay) -> Int) -> YearBarDay? {
        var first = max(locked.nextMonth, YearBarDay(locked.year, 2, 1))
        while first <= today, first.year == locked.year {
            if measured(first) >= 20 { return first }
            first = first.nextMonth
        }
        return nil
    }

    /// What is counted since 1 January and the average week for the weeks left.
    static func carried(count: Double, week: Double, daysLeft: Int) -> Double { toFive(count + week * Double(daysLeft) / 7) }

    // MARK: On the way

    static func evenPace(_ bar: Double, daysGone: Int, days: Int) -> Double { bar * Double(daysGone) / Double(days) }

    /// Whole ones ahead of an even pace; negative behind it.
    static func ahead(count: Double, bar: Double, daysGone: Int, days: Int) -> Int {
        Int((count - evenPace(bar, daysGone: daysGone, days: days)).rounded(.towardZero))
    }

    /// What is left, spread over the weeks left.
    static func weekly(bar: Double, count: Double, daysLeft: Int) -> Double {
        daysLeft > 0 ? max(0, bar - count) / (Double(daysLeft) / 7) : 0
    }

    /// Whether a week can hold that many: a day counts once.
    static func fits(_ goal: YearBarGoal, weekly: Double) -> Bool { !goal.countsDays || goal == .sessions || weekly <= 7 }

    /// Behind, the bar a wearer can still reach: what they have, and their best month this year kept up to 31 December.
    /// Nil while the bar itself is still within that reach.
    static func lowerBar(bar: Double, count: Double, months: [Double], year: Int, daysLeft: Int,
                         round: (Double) -> Double = toFive) -> Double? {
        let best = months.indices.map { months[$0] / Double(YearBarDay.days(in: $0 + 1, of: year)) }.max() ?? 0
        let reach = round(count + best * Double(daysLeft))
        return reach < bar && reach > count ? reach : nil
    }

    // MARK: When it shows

    /// The sheet opens by itself once a year, in January. `waiting`: past midnight and not yet slept.
    static func isDue(today: YearBarDay, waiting: Bool, record: YearBarRecord?) -> Bool {
        today.month == 1 && !waiting && record?.year != today.year
    }

    /// What a count needs beyond the days' own rows, each a longer read: when the nights began, and last year's steps for
    /// its best. Only a bar locked this year says what it needs; without one, every goal is still to choose from.
    static func reads(today: YearBarDay, record: YearBarRecord?) -> (onsets: Bool, steps: Bool) {
        guard let record, record.year == today.year, record.locked else { return (true, true) }
        return (record.goal == .asleepBy || (record.goal == .fullNights && checkIn(today: today, record: record) != nil), false)
    }

    /// The month whose check-in waits on Today: from the 1st of the month after the lock until it is opened.
    static func checkIn(today: YearBarDay, record: YearBarRecord) -> String? {
        guard record.year == today.year, record.bar != nil, let from = record.numberOn ?? record.lockedOn,
              let start = YearBarDay(key: from), today.monthKey > start.monthKey,
              (record.lastCheckIn ?? "") < today.monthKey else { return nil }
        return today.monthKey
    }

    // MARK: Limits

    /// Linear between the two nearest, as the easy-day quest reads its limits.
    static func quantile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let s = values.sorted()
        let x = p * Double(s.count - 1)
        let lo = Int(x.rounded(.down)), hi = min(s.count - 1, lo + 1)
        return s[lo] + (s[hi] - s[lo]) * (x - Double(lo))
    }

    /// The limits as this wearer's own days have them. A goal without enough days has none yet.
    static func limit(_ goal: YearBarGoal, inputs: YearBarInputs) -> YearBarLimit? {
        switch goal {
        case .asleepBy:
            guard inputs.onset.count >= 5 else { return nil }
            // The usual time, back to the half hour.
            return YearBarLimit(asleepBy: (quantile(Array(inputs.onset.values), 0.5) / 30).rounded(.down) * 30)
        case .easyDays:
            let strains = Array(inputs.strain.values)
            guard strains.count >= 14 else { return nil }
            return YearBarLimit(hard: quantile(strains, 0.75), easy: quantile(strains, 0.4))
        case .distance:
            var metres: [String: Double] = [:]
            for s in inputs.sessions where s.metres > 0 { metres[s.sport, default: 0] += s.metres }
            return metres.max { ($0.value, $1.key) < ($1.value, $0.key) }.map { YearBarLimit(sport: $0.key) }
        default: return YearBarLimit()
        }
    }
}

/// The one thing kept: the bar as it was locked. How far along it is, is counted from the days.
struct YearBarRecord: Codable, Equatable, Sendable {
    struct Move: Codable, Equatable, Sendable {
        var on: String
        var from: Double
        var to: Double
    }

    static let key = "noop.yearbar.v1"

    var year: Int
    var goal: YearBarGoal?
    var limit = YearBarLimit()
    /// The year's number: days, sessions, hours, or metres for a distance.
    var bar: Double?
    /// Until there is a number: how many a week.
    var weekly: Int?
    /// The day it was locked, and the moment, which decides between two phones.
    var lockedOn: String?
    var lockedAt: Double?
    /// The day the number came, when it was locked as a week or a direction.
    var numberOn: String?
    var moves: [Move] = []
    /// "2027-03", the last check-in opened.
    var lastCheckIn: String?
    /// The day the sheet opened by itself, and the day it was closed without locking.
    var shownOn: String?
    var closedOn: String?

    init(year: Int) { self.year = year }

    var locked: Bool { goal != nil && lockedOn != nil }

    /// The record a change on `today` is made to. Only the January sheet begins a year's record: one begun by anything
    /// else, over New Year, would keep that sheet from opening.
    static func editing(_ record: YearBarRecord?, on today: YearBarDay, begins: Bool) -> YearBarRecord? {
        if let record, record.year == today.year { return record }
        return begins ? YearBarRecord(year: today.year) : nil
    }

    static func decode(_ data: Data?) -> YearBarRecord? { data.flatMap { try? JSONDecoder().decode(Self.self, from: $0) } }

    static func load(from defaults: UserDefaults = .standard) -> YearBarRecord? { decode(defaults.data(forKey: key)) }

    func save(to defaults: UserDefaults = .standard) {
        guard self != Self.load(from: defaults) else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let data = try? encoder.encode(self) { defaults.set(data, forKey: Self.key) }
    }

    /// Two phones' records: the later year, then a locked one, then the one locked first. Check-ins seen are joined.
    static func merged(_ a: YearBarRecord, _ b: YearBarRecord) -> YearBarRecord {
        if a.year != b.year { return a.year > b.year ? a : b }
        let aFirst: Bool = switch (a.locked, b.locked) {
        case (true, false): true
        case (false, true): false
        default: (a.lockedAt ?? 0) <= (b.lockedAt ?? 0)
        }
        var out = aFirst ? a : b
        let other = aFirst ? b : a
        out.lastCheckIn = [a.lastCheckIn, b.lastCheckIn].compactMap { $0 }.max()
        // The same bar on both: the one moved further along the year is where it stands.
        if out.locked, out.lockedAt == other.lockedAt, out.goal == other.goal,
           (other.moves.last?.on ?? other.numberOn ?? "") > (out.moves.last?.on ?? out.numberOn ?? "") {
            out.bar = other.bar
            out.numberOn = other.numberOn
            out.limit = other.limit
            out.moves = other.moves
        }
        return out
    }

    static func merged(phone: Data?, backup: Data) -> Data? {
        guard let theirs = decode(backup) else { return phone }
        guard let ours = decode(phone) else { return backup }
        return try? JSONEncoder().encode(merged(ours, theirs))
    }
}
