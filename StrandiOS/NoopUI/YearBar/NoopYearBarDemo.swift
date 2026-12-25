#if os(iOS)
import Foundation

/// `--noop-year-bar <screen>`, in every build (the test phone runs Release): one screen of the year bar over a made-up
/// year held in memory, so each can be pictured on any date. While it shows, the wearer's own bar is neither read nor
/// written. The numbers go through the same arithmetic as the real ones.
/// The sheet: `opening`, `best`, `choose`, `more`, `hold`, `locked`, `week`, `direction`, `number`, `move`.
/// The check-in: `month` (ahead), `month-behind`, `month-now` (between two check-ins).
/// The card on Today: `card`, `card-even`, `card-behind`, `card-check-in`, `card-reached`, `card-week`, `card-direction`,
/// `card-number`, `card-invite`, `card-waiting`.
@MainActor
enum NoopYearBarDemo {
    static let screens = ["opening", "best", "choose", "more", "hold", "locked", "week", "direction", "number", "move",
                          "month", "month-behind", "month-now",
                          "card", "card-even", "card-behind", "card-check-in", "card-reached", "card-week", "card-direction",
                          "card-number", "card-invite", "card-waiting"]

    static let state: String? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--noop-year-bar"), i + 1 < args.count, screens.contains(args[i + 1]) else { return nil }
        return args[i + 1]
    }()

    /// The page the sheet starts on; nil lets it start as it does for a wearer.
    static var step: NoopYearBarSheet.Step? {
        switch state {
        case "opening": .opening
        case "best": .best
        case "choose", "hold", "week": .choose
        case "more": .more
        case "direction": .direction
        case "locked": .locked
        default: nil
        }
    }

    static var holds: Bool { state == "hold" }

    /// Puts the made-up year in the store's place; what to open over Today, if anything.
    static func start() -> NoopYearBarOpen? {
        guard let state, NoopYearBarStore.shared.demo == nil else { return nil }
        let shown = made(state)
        NoopYearBarStore.shared.demo = shown
        switch state {
        case "number": return .main(.number)
        case "move": return shown.read.standing?.checkIn?.key.map { .main(.move($0)) }
        case let s where s.hasPrefix("month"): return .month
        case let s where s.hasPrefix("card"): return nil
        default: return .main(.january)
        }
    }

    static func made(_ state: String) -> NoopYearBarStore.Demo {
        var record = YearBarRecord(year: 2027)
        record.goal = .fullNights
        record.lockedOn = "2027-01-01"
        record.lockedAt = 1
        record.bar = 220
        var nights = [20, 19]
        var today = YearBarDay(2027, 3, 1)
        var late = false
        switch state {
        case "opening", "best", "choose", "more", "hold", "locked":
            return .init(record: nil, read: read(lastYear(), YearBarDay(2027, 1, 1), nil))
        case "card-invite":
            var closed = YearBarRecord(year: 2027)
            closed.closedOn = "2027-01-01"
            return .init(record: closed, read: read(lastYear(), YearBarDay(2027, 1, 3), closed))
        case "week": return .init(record: nil, read: read(firstDays(), YearBarDay(2027, 1, 8), nil))
        case "direction": return .init(record: nil, read: read(.init(), YearBarDay(2027, 1, 1), nil))
        case "card-direction":
            record.bar = nil
            return .init(record: record, read: read(.init(), YearBarDay(2027, 1, 2), record))
        case "card-week":
            record.bar = nil
            record.weekly = 4
            return .init(record: record, read: read(firstDays(), YearBarDay(2027, 1, 8), record))
        case "card-number", "number":
            record.bar = nil
            record.weekly = 4
            nights = [19]
            today = YearBarDay(2027, 2, 1)
        case "month-behind":
            nights = [17, 14, 16, 18, 11]
            today = YearBarDay(2027, 6, 1)
            late = true
        case "month-now", "card":
            nights = [20, 15]
            today = YearBarDay(2027, 2, 23)
            record.lastCheckIn = "2027-02"
        case "card-even":
            nights = [18, 14]
            today = YearBarDay(2027, 2, 23)
            record.lastCheckIn = "2027-02"
        case "card-behind":
            nights = [15, 13]
            today = YearBarDay(2027, 2, 23)
            record.lastCheckIn = "2027-02"
        case "card-reached":
            nights = [20, 19, 21, 22, 20, 24, 19, 20, 21, 22, 15]
            today = YearBarDay(2027, 11, 24)
            record.lastCheckIn = "2027-11"
        case "card-waiting":
            var empty = read(.init(), YearBarDay(2027, 1, 2), nil)
            empty.standing = nil
            return .init(record: record, read: empty)
        default: break
        }
        return .init(record: record, read: read(year(2027, nights, through: today, late: late), today, record))
    }

    private static func read(_ inputs: YearBarInputs, _ today: YearBarDay, _ record: YearBarRecord?) -> NoopYearBarRead {
        NoopYearBarRead.make(inputs, today: today, record: record, waterOn: true)
    }

    /// `full` full nights in each month, the others an hour short, up to `through`.
    private static func year(_ year: Int, _ full: [Int], through: YearBarDay, late: Bool = false) -> YearBarInputs {
        var out = YearBarInputs()
        for (m, n) in full.enumerated() {
            for d in 1...YearBarDay.days(in: m + 1, of: year) {
                let day = YearBarDay(year, m + 1, d)
                guard day <= through else { break }
                // Full nights first, so a month cut short still has them all.
                out.asleepMin[day] = d <= n ? 445 : 372
                // Minutes after noon: 11:14 PM on the full ones; the late month's usual time is 11:58 PM.
                out.onset[day] = late ? (m == full.count - 1 ? 718 : 672) : d <= n ? 674 : 715
                out.strain[day] = Double(30 + d * 7 % 40)
            }
        }
        return out
    }

    /// 193 full nights, the best month June with 24.
    private static func lastYear() -> YearBarInputs {
        var out = year(2026, [14, 13, 16, 15, 17, 24, 18, 16, 17, 14, 15, 14], through: YearBarDay(2026, 12, 31))
        // The longest night takes the place of another full one.
        out.asleepMin[YearBarDay(2026, 2, 1)] = 372
        out.asleepMin[YearBarDay(2026, 2, 14)] = 552
        for m in 1...12 {
            for d in 1...YearBarDay.days(in: m, of: 2026) {
                let day = YearBarDay(2026, m, d)
                out.steps[day] = Double(6_200 + (d * 37 + m * 11) % 50 * 100)
                out.water[day] = d % 3 == 0 ? 0.5 : 1
                if d % 3 == 1 { out.sessions.append(.init(day: day, hours: 0.75, metres: 6_000, sport: "Running")) }
            }
        }
        out.steps[YearBarDay(2026, 7, 5)] = 27_480
        out.sessions.append(.init(day: YearBarDay(2026, 9, 19), hours: 185.0 / 60, metres: 11_400, sport: "Hiking"))
        return out
    }

    /// Seven nights, four of them full.
    private static func firstDays() -> YearBarInputs {
        var out = YearBarInputs()
        for (i, full) in [true, false, true, true, false, true, false].enumerated() {
            let day = YearBarDay(2027, 1, i + 1)
            out.asleepMin[day] = full ? 450 : 380
            out.onset[day] = full ? 670 : 720
            out.strain[day] = 40
            if i % 2 == 0 { out.sessions.append(.init(day: day, hours: 0.75, metres: 5_000, sport: "Running")) }
        }
        return out
    }
}
#endif
