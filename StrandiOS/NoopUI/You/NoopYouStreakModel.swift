#if os(iOS)
import StrandFitness
import SwiftUI

/// The streak card's words and marks, all made here. Pure over the wear reading, so every state is tested.
struct NoopYouStreak: Equatable {
    enum Mark: Equatable {
        case worn, freeze, paused, missed, notSynced, upcoming
        /// Today, not worn yet.
        case today
        /// Today with the streak at risk: the share of the evening still left to wear.
        case atRisk(Double)
        /// Before the wearer's first day.
        case before
    }

    struct Day: Equatable, Identifiable {
        let date: Date
        let letter: String
        let number: String
        let isToday: Bool
        let mark: Mark
        /// "Wednesday, freeze used".
        let spoken: String
        /// What a tap shows: "Wednesday · 14 h 20 min worn"; nil for a day still to come.
        let hours: String?
        var id: Date { date }
    }

    struct Repair: Equatable {
        let worn: Int
        let need: Int
        let daysLeft: Int
        /// "Wear it 3 of 5 days. One more by Saturday."
        let note: String
    }

    enum Tone { case plain, amber, good }

    var title: String
    var line: String?
    var tone = Tone.plain
    var week: [Day]
    var repair: Repair?
    var paused = false
    /// The flame burns in full: today is worn.
    var lit = false

    /// Days a freeze or a finished repair stays named after it happened.
    private static let recentDays = 2

    struct Input {
        var shown: WearDays.Shown
        var history: [WearDayStreak.WeekDay]
        var wear: WearRun.Reading?
        var pauses: [NoopGoalsStore.Pause]
        /// The share of today's ring still to wear, from 18:00 (`NoopProgressStore.atRiskShare`).
        var atRisk: Double?
        var wearLeft: TimeInterval = 0
        var now: Date
        var calendar: Calendar
        var locale: Locale
    }

    init(_ i: Input) {
        let cal = i.calendar, today = cal.startOfDay(for: i.now)
        func same(_ a: Date, _ b: Date) -> Bool { cal.isDate(a, inSameDayAs: b) }
        func isPaused(_ d: Date) -> Bool {
            let day = cal.startOfDay(for: d)
            return i.pauses.contains { cal.startOfDay(for: $0.start) <= day && day <= cal.startOfDay(for: $0.end) }
        }
        func name(_ d: Date) -> String { d.formatted(Date.FormatStyle(locale: i.locale).weekday(.wide)) }
        func daysAgo(_ d: Date) -> Int { cal.dateComponents([.day], from: cal.startOfDay(for: d), to: today).day ?? 0 }
        let frozen = i.wear?.frozen ?? []

        week = i.shown.week.map { day in
            let mark: Mark
            if day.state == .worn { mark = .worn }
            else if frozen.contains(where: { same($0, day.date) }) { mark = .freeze }
            else if isPaused(day.date), day.state != .beforeStart { mark = .paused }
            else {
                switch day.state {
                case .missed: mark = .missed
                case .upcoming: mark = .upcoming
                case .beforeStart: mark = .before
                default: mark = !day.isToday ? .notSynced : i.atRisk.map(Mark.atRisk) ?? .today
                }
            }
            let state: String = switch mark {
            case .worn: String(localized: "worn")
            case .freeze: String(localized: "freeze used")
            case .paused: String(localized: "paused")
            case .missed: String(localized: "missed")
            case .notSynced: String(localized: "not synced yet")
            case .upcoming: String(localized: "ahead")
            case .today, .atRisk: String(localized: "today")
            case .before: String(localized: "before the streak")
            }
            let hours: String? = day.state == .upcoming || day.state == .beforeStart ? nil
                : mark == .notSynced && day.seconds == 0 ? String(localized: "\(name(day.date)) · \(String(localized: "not synced yet"))")
                : String(localized: "\(name(day.date)) · \(NoopGoalsText.amount(day.seconds, .time)) worn")
            return Day(date: day.date, letter: day.letter, number: day.number, isToday: day.isToday, mark: mark,
                       spoken: "\(name(day.date)), \(state)", hours: hours)
        }
        lit = i.shown.week.contains { $0.isToday && $0.state == .worn }

        let current = i.wear?.current ?? i.shown.current
        let best = max(i.wear?.best ?? 0, i.shown.best)
        title = current == 0 ? String(localized: "Wear streak · 0 days")
            : current == 1 ? String(localized: "1-day wear streak") : String(localized: "\(current)-day wear streak")

        if let pause = i.pauses.first(where: { cal.startOfDay(for: $0.start) <= today && today <= cal.startOfDay(for: $0.end) }) {
            paused = true
            let thisWeek = cal.isDate(pause.end, equalTo: i.now, toGranularity: .weekOfYear)
            line = String(localized: "Paused through \(thisWeek ? name(pause.end) : pause.end.formatted(Date.FormatStyle(locale: i.locale).day().month(.wide)))")
            return
        }
        if let r = i.wear?.repair {
            title = String(localized: "Repair your streak")
            line = r.held == 1 ? String(localized: "1 day on hold · No freezes left.") : String(localized: "\(r.held) days on hold · No freezes left.")
            let need = max(0, WearRun.repairNeed - r.worn)
            // The window counts days that are settled, so it ends `daysLeft` days on from the first that is not.
            let open = i.history.first { $0.day == .pending && $0.date > r.since }.map { cal.startOfDay(for: $0.date) }
                ?? cal.date(byAdding: .day, value: 1, to: today) ?? today
            let last = name(cal.date(byAdding: .day, value: max(0, r.daysLeft - 1), to: open) ?? open)
            repair = Repair(worn: r.worn, need: WearRun.repairNeed, daysLeft: r.daysLeft,
                            note: String(localized: "Wear it \(WearRun.repairNeed) of \(WearRun.repairWindow) days.") + " "
                                + (need == 1 ? String(localized: "One more by \(last).") : String(localized: "\(need) more by \(last).")))
            return
        }
        if i.atRisk != nil {
            tone = .amber
            let left = NoopGoalsText.amount(max(60, i.wearLeft), .time)
            line = (i.wear?.freezesLeft ?? 0) > 0 ? String(localized: "Wear it for \(left) more today, or a freeze holds it.")
                : String(localized: "Wear it for \(left) more today")
            return
        }
        if current == 0 {
            line = best > 0 ? Self.bestText(best) + "\n" + String(localized: "Start again whenever you're ready.")
                : String(localized: "Wear your band today to start your streak.")
            return
        }
        if let day = Self.repairedOn(history: i.history, current: current, frozen: frozen, isPaused: isPaused, calendar: cal),
           daysAgo(day) < Self.recentDays {
            tone = .good
            line = String(localized: "Streak repaired · All \(current) days count.")
            return
        }
        if let used = frozen.last(where: { (0...Self.recentDays).contains(daysAgo($0)) }) {
            line = String(localized: "Freeze used on \(name(used)).")
            return
        }
        if let late = week.last(where: { $0.mark == .notSynced }) {
            line = String(localized: "\(name(late.date)) hasn't synced yet.")
            return
        }
        if best > current {
            if current == 1 { line = best == 1 ? nil : String(localized: "Day 1, personal best \(best) days") }
            else if let back = i.wear?.comeback, back > 0 {
                line = String(localized: "Day \(back) of \(WearRun.comebackNeed) to Back at It. Your best is \(best).")
            } else { line = Self.bestText(best) }
        } else if current > 1 {
            line = String(localized: "Your personal best")
        }
    }

    private static func bestText(_ best: Int) -> String {
        best == 1 ? String(localized: "Personal best · 1 day") : String(localized: "Personal best · \(best) days")
    }

    /// The day the last break was repaired: the third day worn after it, for a run that reaches back past the break.
    /// nil with no break in reach, or when the run started again after it.
    static func repairedOn(history: [WearDayStreak.WeekDay], current: Int, frozen: [Date], isPaused: (Date) -> Bool,
                           calendar cal: Calendar) -> Date? {
        func isBreak(_ d: WearDayStreak.WeekDay) -> Bool {
            d.day == .missed && !isPaused(d.date) && !frozen.contains { cal.isDate($0, inSameDayAs: d.date) }
        }
        guard let last = history.lastIndex(where: isBreak) else { return nil }
        guard current > history[last...].filter({ $0.day == .worn }).count else { return nil }
        // A window may hold two misses: go back to the first of them.
        var first = last, worn = 0, i = last - 1
        while i >= 0, last - i < WearRun.repairWindow {
            if history[i].day == .worn { worn += 1 }
            if worn >= WearRun.repairNeed { break }
            if isBreak(history[i]) { first = i }
            i -= 1
        }
        let back = history[first...].filter { $0.day == .worn }
        return back.count >= WearRun.repairNeed ? back[WearRun.repairNeed - 1].date : nil
    }
}

extension NoopYouStreak {
    /// The wearer's own, or nil until the first wear reading is made.
    @MainActor static func now(_ now: Date) -> NoopYouStreak? {
        let progress = NoopProgressStore.shared
        if let demo = NoopStrapDemo.current {
            return NoopYouStreak(.init(shown: demo.shown, history: [], wear: nil, pauses: [], now: now,
                                       calendar: NoopGoalsStore.cal, locale: AppClock.activeLocale))
        }
        guard let shown = WearDays.shared.shown else { return nil }
        return NoopYouStreak(.init(shown: shown, history: WearDays.shared.history, wear: progress.wear, pauses: NoopGoalsStore.shared.pauses,
                                   atRisk: progress.atRiskShare(now: now), wearLeft: progress.wearLeftToday, now: now,
                                   calendar: NoopGoalsStore.cal, locale: AppClock.activeLocale))
    }
}
#endif
