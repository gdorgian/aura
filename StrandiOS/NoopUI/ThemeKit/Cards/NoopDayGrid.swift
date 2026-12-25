import Foundation

// MARK: - Days laid out in weeks

/// Whole weeks as columns, a day per row, up to a last day. Built with the calendar, so neither a year's end nor a
/// change of the clocks drops or repeats a day.
struct NoopDayGrid: Equatable, Sendable {
    /// "yyyy-MM-dd" by column and row; the last column ends with the last day.
    let days: [String]
    /// The column in which each month begins, and a day in it. The month the grid opens in is named when it has room.
    let months: [(column: Int, date: Date)]

    static func == (a: NoopDayGrid, b: NoopDayGrid) -> Bool { a.days == b.days }

    init(weeks: Int, to last: Date, calendar: Calendar = .current) {
        let last = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: last) ?? last
        let row = (calendar.component(.weekday, from: last) - calendar.firstWeekday + 7) % 7
        let count = (weeks - 1) * 7 + row + 1
        let dates = (0..<count).compactMap { calendar.date(byAdding: .day, value: $0 - count + 1, to: last) }
        days = dates.map { Self.key($0, calendar) }
        var months: [(column: Int, date: Date)] = []
        for (i, date) in dates.enumerated() where i == 0 || calendar.component(.day, from: date) == 1 {
            // The opening month's name would run into the next one's.
            if let first = months.first, first.column == 0, i / 7 < 2 { months.removeFirst() }
            months.append((i / 7, date))
        }
        self.months = months
    }

    static func key(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The weekdays' first letters, top to bottom.
    static func letters(_ calendar: Calendar = .current) -> [String] {
        let all = calendar.veryShortStandaloneWeekdaySymbols
        return (0..<7).map { all[($0 + calendar.firstWeekday - 1) % 7] }
    }
}

/// One score over the calendar's weeks: how many days fell in each of its three steps.
struct NoopScoreDays: Equatable, Sendable {
    /// By the grid's days; nil without a score.
    let values: [Double?]
    /// Low, middle, high.
    let counts: [Int]
    var scored: Int { counts.reduce(0, +) }

    init(_ values: [Double?], steps: (middle: Double, high: Double)) {
        self.values = values
        var counts = [0, 0, 0]
        for v in values.compactMap({ $0 }) { counts[Self.step(v, steps)] += 1 }
        self.counts = counts
    }

    static func step(_ v: Double, _ steps: (middle: Double, high: Double)) -> Int { v >= steps.high ? 2 : v >= steps.middle ? 1 : 0 }
    func share(_ step: Int) -> Double { scored == 0 ? 0 : Double(counts[step]) / Double(scored) }
}

/// Training and sleep side by side over twelve weeks.
struct NoopTrainingDays: Equatable, Sendable {
    enum Level: Int, Sendable { case rest, trained, hard }
    /// Strain 14 of 21, as it is stored (0 to 100).
    static let hard = 14.0 / 21 * 100

    let levels: [Level]
    let slept: [Bool]
    /// Days since the first record in the grid, that one included; 0 without any.
    let span: Int
    var trained: Int { levels.filter { $0 != .rest }.count }
    var onTarget: Int { slept.filter { $0 }.count }
    /// Training days a week; nil before there is a week.
    var perWeek: Double? { span < 7 ? nil : Double(trained) / Double(span) * 7 }

    /// `asleep` in minutes and `strain` by day; `workouts` are the days with a session the wearer still has in Aura.
    init(days: [String], asleep: [String: Double], strain: [String: Double], workouts: Set<String>, need: Double) {
        levels = days.map { !workouts.contains($0) ? .rest : (strain[$0] ?? 0) >= Self.hard ? .hard : .trained }
        slept = days.map { need > 0 && (asleep[$0] ?? 0) >= need }
        let first = days.firstIndex { workouts.contains($0) || (asleep[$0] ?? 0) > 0 }
        span = first.map { days.count - $0 } ?? 0
    }
}
