import Foundation
import WhoopStore

// MARK: - Sober: cutting down (23 Dec 2026)
//
// Less of something, with a limit a week and, if wanted, days with none. It is a log row of its own kind (`soberGoal`), so
// nothing that reads counters ever sees it: no reset, no longest run, no chip and no Clear Run. What was had is what the
// log already holds for the habit (`DetoxLog.holds`), and for a habit the log does not know, a `soberGoal` row of its own.

enum SoberGoal {
    static let item = "soberGoal"
    private static let cut = "cut|", had = "had", plan = "plan"

    enum Unit: String, CaseIterable, Identifiable {
        case drinks, cigarettes, cups, hours, money, times
        var id: String { rawValue }

        var title: String {
            switch self {
            case .drinks: "sober.unit.drinks"
            case .cigarettes: "Cigarettes"
            case .cups: "sober.unit.cups"
            case .hours: "Hours"
            case .money: "Money"
            case .times: "Times"
            }
        }

        /// How much one press of a stepper is.
        var step: Double { self == .money ? 10 : 1 }

        static func usual(for pack: SoberPack) -> Unit {
            switch pack {
            case .alcohol: .drinks
            case .smoking: .cigarettes
            case .caffeine: .cups
            case .phone: .hours
            case .gambling: .money
            default: .times
            }
        }

        static func choices(for pack: SoberPack) -> [Unit] {
            let first = usual(for: pack)
            return first == .times ? (pack == .general ? [.times, .hours, .money] : [.times]) : [first, .times]
        }
    }

    struct Setup: Equatable {
        var limit: Double
        var unit: Unit
        /// Days a week with none; 0 asks for none.
        var freeDays = 0
        /// What a week was before, and what one costs: the money kept. Both or neither.
        var usual: Double?
        var price: Double?
        var currency: String?

        init(limit: Double, unit: Unit, freeDays: Int = 0, usual: Double? = nil, price: Double? = nil, currency: String? = nil) {
            self.limit = max(0, limit)
            self.unit = unit
            self.freeDays = min(7, max(0, freeDays))
            self.usual = usual.flatMap { $0 > 0 ? $0 : nil }
            self.price = price.flatMap { $0 > 0 ? $0 : nil }
            self.currency = currency.flatMap { $0.isEmpty ? nil : $0 }
        }

        init?(row: LogEntryRow) {
            guard let stored = row.unit, stored.hasPrefix(SoberGoal.cut), let limit = row.amount else { return nil }
            let parts = stored.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            func part(_ i: Int) -> String { parts.count > i ? parts[i] : "" }
            self.init(limit: limit, unit: Unit(rawValue: part(1)) ?? .times, freeDays: Int(part(2)) ?? 0,
                      usual: Double(part(3)), price: Double(part(4)), currency: part(5))
        }

        var stored: (amount: Double, unit: String) {
            (limit, SoberGoal.cut + [unit.rawValue, String(freeDays), usual.map { String($0) } ?? "", price.map { String($0) } ?? "", currency ?? ""]
                .joined(separator: "|"))
        }

        /// What "How much today?" offers: from none to half as much again as a day's fair share, in round steps. Ten at
        /// most, eight where each carries its unit, so they stay on two rows.
        var dayChoices: [Double] {
            let share = limit / unit.step / Double(max(1, 7 - freeDays))
            let top = max(5, (share * 1.5).rounded(.up)), most = unit == .money || unit == .hours ? 7.0 : 9
            let jump = [1.0, 2, 5, 10, 20, 50, 100, 200, 500].first { top / $0 <= most } ?? 500
            return (0...Int(min(most, (top / jump).rounded(.up)))).map { Double($0) * jump * unit.step }
        }
    }

    /// One goal, as the page shows it.
    struct State: Equatable, Identifiable {
        var row: LogEntryRow
        var target: DetoxLog.Target
        var setup: Setup
        /// The keys of this week's seven days, first day first.
        var week: [String]
        /// What was had, by day, since the goal began.
        var used: [String: Double] = [:]
        /// How many the wearer planned, by day.
        var planned: [String: Double] = [:]
        /// The hour of the day a plan is for, where the wearer gave one: its notice goes an hour before.
        var plannedHour: [String: Int] = [:]
        /// Money kept over the weeks already whole.
        var kept: Double?

        var id: String { row.id }
        var started: Int { row.start ?? 0 }
        var usedThisWeek: Double { week.reduce(0) { $0 + (used[$1] ?? 0) } }
        /// Days of this week up to `today` with none in them, from the day the goal began.
        func freeDays(today: String) -> Int {
            let first = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(started)))
            return week.filter { $0 <= today && $0 >= first && (used[$0] ?? 0) == 0 }.count
        }

        /// The goal as a counter, for the urge screen: it knows counters alone.
        var asCounter: DetoxLog.State {
            .init(row: row, target: target, setup: .init(), started: started, lastSlip: nil, slips: 0, noted: 0, longest: 0)
        }
    }

    /// Whether a counter on the urge screen is really a goal (`State.asCounter`).
    static func isGoal(_ counter: DetoxLog.State) -> Bool { counter.row.item == item }

    /// How much one log row is, in `unit`. A coffee's milligrams and a food's kilocalories are one cup or one time; minutes
    /// and money are only known from the wearer's own rows.
    static func amount(_ row: LogEntryRow, unit: Unit) -> Double {
        if row.item == item { return row.amount ?? 1 }
        guard unit != .hours, unit != .money else { return 0 }
        return row.unit == nil && row.item != FoodLog.item && row.item != "coffee" ? (row.amount.flatMap { $0 > 0 ? $0 : nil } ?? 1) : 1
    }

    /// The goals running at `now`, newest first, one per target.
    static func running(entries: [LogEntryRow], foods: [String: FoodLogRow], now: Int, calendar: Calendar = .current) -> [State] {
        let open = entries.filter { $0.item == item && $0.end == nil && $0.unit?.hasPrefix(cut) == true }
        var out: [State] = []
        for row in open.sorted(by: { ($0.start ?? 0) > ($1.start ?? 0) }) {
            guard let target = DetoxLog.Target(key: row.note ?? ""), let setup = Setup(row: row), let start = row.start,
                  !out.contains(where: { $0.target == target }) else { continue }
            let first = Date(timeIntervalSince1970: TimeInterval(start)), at = Date(timeIntervalSince1970: TimeInterval(now))
            let firstDay = Repository.localDayKey(first)
            var used: [String: Double] = [:], planned: [String: Double] = [:], hours: [String: Int] = [:]
            for e in entries where e.day >= firstDay && e.answer != false {
                let own = e.item == item && e.note == row.note
                if own, let unit = e.unit, unit == plan || unit.hasPrefix(plan + "|") {
                    planned[e.day] = e.amount ?? 0
                    hours[e.day] = Int(unit.dropFirst(plan.count + 1)).flatMap { (0..<24).contains($0) ? $0 : nil }
                }
                if (own && e.unit == had) || (e.item != item && e.item != DetoxLog.slipItem && e.item != target.optionalItem && DetoxLog.holds(e, food: foods[e.id], target: target)) {
                    used[e.day, default: 0] += amount(e, unit: setup.unit)
                }
            }
            out.append(State(row: row, target: target, setup: setup, week: weekDays(at, calendar: calendar), used: used, planned: planned,
                             plannedHour: hours, kept: kept(setup, used: used, from: first, now: at, calendar: calendar)))
        }
        return out
    }

    static func weekDays(_ now: Date, calendar: Calendar) -> [String] {
        guard let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }.map(Repository.localDayKey)
    }

    /// What was not bought, over the calendar weeks that began after the goal did and are over: a week still running, or the
    /// one it began in, would guess.
    private static func kept(_ setup: Setup, used: [String: Double], from: Date, now: Date, calendar: Calendar) -> Double? {
        guard let usual = setup.usual, let price = setup.price, let this = calendar.dateInterval(of: .weekOfYear, for: now)?.start,
              var week = calendar.dateInterval(of: .weekOfYear, for: from)?.start else { return nil }
        if week < calendar.startOfDay(for: from) { week = calendar.date(byAdding: .day, value: 7, to: week) ?? this }
        var sum = 0.0, weeks = 0
        while week < this {
            let had = weekDays(week, calendar: calendar).reduce(0) { $0 + (used[$1] ?? 0) }
            sum += max(0, usual - had) * price
            weeks += 1
            guard let next = calendar.date(byAdding: .day, value: 7, to: week), next > week else { break }
            week = next
        }
        return weeks == 0 ? nil : sum
    }

    /// The log item one more is saved as, so it is on the Timeline and counts everywhere; nil for a habit the log does not
    /// know, or one it holds in other units.
    static func logItem(_ target: DetoxLog.Target, unit: Unit) -> String? {
        switch (SoberPack.of(target), unit) {
        case (.alcohol, .drinks), (.alcohol, .times): "alcohol"
        case (.smoking, .cigarettes), (.smoking, .times): "tobacco"
        case (.vaping, .times): "vape"
        case (.cannabis, .times): "cannabis"
        default: nil
        }
    }

    static func goalRow(_ target: DetoxLog.Target, setup: Setup, start: Date, day: String) -> LogEntryRow {
        let stored = setup.stored
        return row(item + "-" + UUID().uuidString, target, amount: stored.amount, unit: stored.unit, at: start, day: day)
    }

    static func hadRow(_ target: DetoxLog.Target, amount: Double, at: Date, day: String) -> LogEntryRow {
        row(item + "-had-" + UUID().uuidString, target, amount: amount, unit: had, at: at, day: day)
    }

    /// One plan a day: a second answer replaces the first. `hour` is the hour of the day it is for, kept after the unit
    /// ("plan|19"), since a row's start is when it was written.
    static func planRow(_ target: DetoxLog.Target, amount: Double, hour: Int? = nil, at: Date, day: String) -> LogEntryRow {
        row(item + "-plan-" + day + "-" + target.key, target, amount: amount, unit: hour.map { plan + "|" + String($0) } ?? plan, at: at, day: day)
    }

    private static func row(_ id: String, _ target: DetoxLog.Target, amount: Double, unit: String, at: Date, day: String) -> LogEntryRow {
        let start = Int(at.timeIntervalSince1970)
        return LogEntryRow(id: id, deviceId: LogBook.deviceId, item: item, day: day, start: start, amount: amount, unit: unit, answer: true,
                           source: LogBook.Source.sheet.rawValue, note: target.key, createdAt: Int(Date().timeIntervalSince1970))
    }

    /// What goes with a goal when it is deleted: its row, what the wearer wrote, its own entries and its urges. Drinks and
    /// the rest of the log stay.
    static func belongings(of goal: LogEntryRow, in rows: [LogEntryRow]) -> [String] {
        let from = goal.start ?? .max
        return [goal.id, SoberPlan.id(counter: goal.id)]
            + rows.filter { r in
                r.note == goal.note && r.id != goal.id && (r.start ?? -1) >= from
                    && (r.item == DetoxLog.urgeItem || (r.item == item && r.unit?.hasPrefix(cut) != true))
            }.map(\.id)
    }
}
