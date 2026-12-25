#if os(iOS)
import Foundation

/// The year bar's words. Each goal has its own whole phrases, so no language has to build one from parts.
enum NoopYearBarText {
    // MARK: Numbers and dates

    /// "220", "145 h", "450 km".
    static func value(_ goal: YearBarGoal, _ v: Double) -> String {
        switch goal {
        case .activeHours: return String(localized: "\(plain(v)) h")
        case .distance:
            let system = distanceSystem
            let n = system == .imperial ? v / 1609.344 : v / 1000
            return "\(plain(n)) \(UnitFormatter.distanceUnit(system))"
        default: return plain(v)
        }
    }

    static func plain(_ v: Double) -> String { Int(v.rounded()).formatted(.number.locale(AppLanguage.activeLocale)) }

    private static var distanceSystem: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitPrefs.massSystem, override: UserDefaults.standard.string(forKey: UnitPrefs.distanceSystemKey) ?? "")
    }

    /// "2027", never "2,027".
    static func year(_ y: Int) -> String { String(y) }

    /// "11:30 PM" from minutes after noon.
    static func time(_ afterNoon: Double) -> String {
        let minute = (Int(afterNoon.rounded()) + 720) % 1440
        let noon = Calendar.current.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
        return AppClock.hourMinute(Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: noon) ?? noon)
    }

    private static func date(_ day: YearBarDay) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        return cal.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: 12)) ?? Date()
    }

    /// "February 1".
    static func date(_ day: YearBarDay) -> String {
        date(day).formatted(.dateTime.month(.wide).day().locale(AppLanguage.activeLocale))
    }

    private static let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.locale = AppLanguage.activeLocale
        return cal
    }()

    /// 0 for January.
    static func month(_ i: Int) -> String { calendar.standaloneMonthSymbols[i] }
    static let monthLetters = calendar.veryShortStandaloneMonthSymbols
    /// Monday is 0.
    static func weekdayLetter(_ i: Int) -> String { calendar.veryShortStandaloneWeekdaySymbols[(i + 1) % 7] }

    // MARK: Goals

    static func symbol(_ goal: YearBarGoal) -> String {
        switch goal {
        case .fullNights: "moon.fill"
        case .asleepBy: "moon.zzz.fill"
        case .easyDays: "leaf.fill"
        case .sessions: "figure.run"
        case .activeHours: "timer"
        case .water: "drop.fill"
        case .distance: "map.fill"
        }
    }

    static func name(_ goal: YearBarGoal, _ limit: YearBarLimit) -> String {
        switch goal {
        case .fullNights: String(localized: "Full nights")
        case .asleepBy: String(localized: "Asleep by \(time(limit.asleepBy ?? 0))")
        case .easyDays: String(localized: "Easy days after hard ones")
        case .sessions: String(localized: "Training sessions")
        case .activeHours: String(localized: "Active hours")
        case .water: String(localized: "Days with enough water")
        case .distance: String(localized: "Distance: \(sport(limit))")
        }
    }

    static func chip(_ goal: YearBarGoal, _ limit: YearBarLimit) -> String {
        switch goal {
        case .fullNights: String(localized: "Sleep")
        case .sessions: String(localized: "Training")
        case .easyDays: String(localized: "Easy days")
        case .water: String(localized: "Water")
        case .distance: sport(limit)
        default: name(goal, limit)
        }
    }

    static func sport(_ limit: YearBarLimit) -> String { (limit.sport ?? "").noopLocalized }

    /// Under a direction on the first-days screen.
    static func direction(_ goal: YearBarGoal) -> String {
        switch goal {
        case .easyDays: String(localized: "One after each hard day")
        case .sessions: String(localized: "More sessions")
        case .water: String(localized: "More days with enough")
        default: String(localized: "More full nights")
        }
    }

    static func inYear(_ goal: YearBarGoal, _ limit: YearBarLimit, _ year: Int) -> String {
        let y = Self.year(year)
        return switch goal {
        case .fullNights: String(localized: "full nights in \(y)")
        case .asleepBy: String(localized: "nights asleep by \(time(limit.asleepBy ?? 0)) in \(y)")
        case .easyDays: String(localized: "easy days in \(y)")
        case .sessions: String(localized: "training sessions in \(y)")
        case .activeHours: String(localized: "active hours in \(y)")
        case .water: String(localized: "days with enough water in \(y)")
        case .distance: String(localized: "\(sport(limit)) in \(y)")
        }
    }

    static func aWeek(_ goal: YearBarGoal, _ limit: YearBarLimit) -> String {
        switch goal {
        case .asleepBy: String(localized: "nights a week asleep by \(time(limit.asleepBy ?? 0))")
        case .easyDays: String(localized: "easy days a week")
        case .water: String(localized: "days a week with enough water")
        case .sessions: String(localized: "sessions a week")
        default: String(localized: "full nights a week")
        }
    }

    /// Under the count on Today: "of 220 full nights".
    static func of(_ goal: YearBarGoal, _ limit: YearBarLimit, _ bar: Double) -> String {
        let n = Int(bar.rounded())
        return switch goal {
        case .fullNights: String(localized: "of \(n) full nights")
        case .asleepBy: String(localized: "of \(plain(bar)) nights asleep by \(time(limit.asleepBy ?? 0))")
        case .easyDays: String(localized: "of \(n) easy days")
        case .sessions: String(localized: "of \(n) sessions")
        case .activeHours: String(localized: "of \(n) active hours")
        case .water: String(localized: "of \(n) days with enough water")
        case .distance: String(localized: "of \(value(goal, bar)), \(sport(limit))")
        }
    }

    /// "19 full nights".
    static func amount(_ goal: YearBarGoal, _ limit: YearBarLimit, _ v: Double) -> String {
        let n = Int(v.rounded())
        return switch goal {
        case .fullNights: String(localized: "\(n) full nights")
        case .asleepBy: String(localized: "\(n) nights on time")
        case .easyDays: String(localized: "\(n) easy days")
        case .sessions: String(localized: "\(n) sessions")
        case .activeHours: String(localized: "\(n) active hours")
        case .water: String(localized: "\(n) days with enough water")
        case .distance: String(localized: "\(value(goal, v)), \(sport(limit))")
        }
    }

    static func rule(_ goal: YearBarGoal, _ limit: YearBarLimit) -> String {
        switch goal {
        case .fullNights: String(localized: "A full night is 7 hours or more asleep.")
        case .asleepBy: String(localized: "A night counts when you are asleep by \(time(limit.asleepBy ?? 0)).")
        case .easyDays: String(localized: "An easy day counts when it follows a hard one.")
        case .sessions: String(localized: "Every session you record or confirm counts.")
        case .activeHours: String(localized: "All the time in your sessions counts.")
        case .water: String(localized: "A day counts when you drink most of what you need.")
        case .distance: String(localized: "Every session with a distance counts.")
        }
    }

    // MARK: Heights

    static func kind(_ height: YearBarHeight, moving: Bool = false) -> String {
        switch height.kind {
        case .easier: String(localized: "Easier")
        case .you: String(localized: "For you")
        case .hold: moving ? String(localized: "Your bar now") : String(localized: "Hold it")
        case .harder: String(localized: "Harder")
        }
    }

    static func step(_ height: YearBarHeight) -> String? {
        // A bar brought down to the most a year may ask is not a step from last year.
        if height.kind == .you, height.step == .less { return nil }
        return switch height.step {
        case .none: nil
        case .month: String(localized: "one more a month")
        case .twoWeeks: String(localized: "one more every two weeks")
        case .week: String(localized: "one more a week")
        case .less: String(localized: "one fewer a month")
        }
    }

    /// The card under the bar: what this height asks.
    static func asks(_ offer: NoopYearBarRead.Offer, _ height: YearBarHeight) -> String {
        if offer.goal == .distance {
            return height.kind == .you ? String(localized: "About a tenth more than last year.")
                : height.kind == .harder ? String(localized: "A step past that.") : String(localized: "About the same as last year.")
        }
        let nights = offer.goal == .fullNights
        return switch height.step {
        case .none: String(localized: "The same as last year.")
        case .less: String(localized: "A little less than last year.")
        case .month: nights ? String(localized: "One more full night a month.") : String(localized: "One more a month.")
        case .twoWeeks: nights ? String(localized: "One more full night every two weeks.") : String(localized: "One more every two weeks.")
        case .week: nights ? String(localized: "One more full night a week.") : String(localized: "One more a week.")
        }
    }

    /// "About 18 a month. You did 24 in June."
    static func monthly(_ offer: NoopYearBarRead.Offer, _ height: YearBarHeight) -> String {
        let each = value(offer.goal, height.value / 12)
        guard let past = offer.past, let best = past.bestMonth else { return String(localized: "About \(each) a month.") }
        return String(localized: "About \(each) a month. You did \(value(offer.goal, past.months[best])) in \(month(best)).")
    }

    /// Nil when no week can hold it, late in a year far behind.
    static func perWeek(_ goal: YearBarGoal, _ v: Double) -> String? {
        guard YearBarMath.fits(goal, weekly: v) else { return nil }
        if goal == .distance { return String(localized: "About \(value(goal, max(1000, v))) a week from here") }
        return v < 1 ? String(localized: "Less than one a week from here") : String(localized: "About \(value(goal, v)) a week from here")
    }

    /// "Harder, 245 full nights, one more a week".
    static func spoken(_ offer: NoopYearBarRead.Offer, _ height: YearBarHeight, weekly: Bool, moving: Bool) -> String {
        let what = weekly ? "\(plain(height.value)) \(aWeek(offer.goal, offer.limit))" : amount(offer.goal, offer.limit, height.value)
        return [kind(height, moving: moving), what, step(height)].compactMap { $0 }.joined(separator: ", ")
    }
}
#endif
