import Foundation
import WhoopStore

/// A plain summary to take to an appointment (Roadmap "Doctor report"; after OpenStrap's doctor report, built the
/// Aura way). Only what the wearable measured, averaged over the period with its range and how many days it covers.
/// A measure with no days says "not measured"; nothing is filled in, and Aura's own scores (recovery, strain, body
/// age) are left out because they are estimates, not measurements.
struct DoctorReport: Equatable {
    struct Row: Equatable {
        let label: String
        /// "62 bpm"; nil when not measured.
        let value: String?
        /// "58–67"; nil when fewer than two days.
        let range: String?
        /// "First half 64 → second half 60"; nil when either half has no days.
        let change: String?
        let days: Int
        /// The daily readings in day order, for the sparkline and range bar; empty when not measured.
        var points: [Double] = []
        /// Second-half average against first-half: +1 up, -1 down, 0 within 3 % or unknown.
        var direction: Int = 0
    }

    let from: String
    let to: String
    let periodDays: Int
    let sleep: [Row]
    let heart: [Row]
    let activity: [Row]
    /// Nights in the period with a sleep reading: how far the averages can be trusted.
    var nightsCovered: Int = 0

    var allRows: [Row] { sleep + heart + activity }
    var notMeasured: [String] { allRows.filter { $0.value == nil }.map(\.label) }
    var isEmpty: Bool { allRows.allSatisfy { $0.value == nil } }

    /// `days` are the stored daily rows (any order); the report keeps those inside the last `periodDays` days up to
    /// `today`. Workouts are counted by the day they started.
    static func make(days: [DailyMetric], workouts: [WorkoutRow], periodDays: Int, today: String,
                     calendar: Calendar = .current) -> DoctorReport {
        let fmt = DateFormatter()
        fmt.calendar = Calendar(identifier: .gregorian)
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = calendar.timeZone
        fmt.dateFormat = "yyyy-MM-dd"
        let end = fmt.date(from: today) ?? Date()
        let start = calendar.date(byAdding: .day, value: -(periodDays - 1), to: end) ?? end
        let from = fmt.string(from: start)
        let window = days.filter { $0.day >= from && $0.day <= today }.sorted { $0.day < $1.day }
        let mid = fmt.string(from: calendar.date(byAdding: .day, value: periodDays / 2, to: start) ?? end)

        func row(_ label: String, _ unit: String, decimals: Int = 0, plausible: ClosedRange<Double>? = nil,
                 _ value: (DailyMetric) -> Double?) -> Row {
            let points = window.compactMap { d -> (day: String, v: Double)? in
                guard let v = value(d), v.isFinite, plausible.map({ $0.contains(v) }) ?? true else { return nil }
                return (d.day, v)
            }
            func show(_ v: Double) -> String { decimals == 0 ? "\(Int(v.rounded()))" : v.formatted(.number.precision(.fractionLength(decimals)).locale(AppLanguage.activeLocale)) }
            guard !points.isEmpty else { return Row(label: label, value: nil, range: nil, change: nil, days: 0) }
            let values = points.map(\.v)
            let mean = values.reduce(0, +) / Double(values.count)
            let range = values.count >= 2 ? "\(show(values.min()!))–\(show(values.max()!))" : nil
            let first = points.filter { $0.day < mid }.map(\.v), second = points.filter { $0.day >= mid }.map(\.v)
            let a = first.isEmpty ? nil : first.reduce(0, +) / Double(first.count)
            let b = second.isEmpty ? nil : second.reduce(0, +) / Double(second.count)
            let change = a.flatMap { a in b.map { "\(show(a)) → \(show($0))" } }
            var direction = 0
            if let a, let b, a != 0, abs(b - a) / abs(a) >= 0.03 { direction = b > a ? 1 : -1 }
            return Row(label: label, value: "\(show(mean)) \(unit)", range: range, change: change, days: points.count,
                       points: values, direction: direction)
        }

        let sleep = [
            row(String(localized: "Time asleep"), String(localized: "h"), decimals: 1, plausible: 0.5...16) { $0.totalSleepMin.map { $0 / 60 } },
            row(String(localized: "Deep sleep"), String(localized: "min"), plausible: 0...600) { $0.deepMin },
            row(String(localized: "REM sleep"), String(localized: "min"), plausible: 0...600) { $0.remMin },
            row(String(localized: "Times woken"), String(localized: "report.per-night", defaultValue: "a night", comment: "Unit after a count, e.g. 7 a night"), plausible: 0...60) { $0.disturbances.map(Double.init) },
        ]
        let heart = [
            row(String(localized: "Resting heart rate"), String(localized: "bpm"), plausible: 25...140) { $0.restingHr.map(Double.init) },
            row(String(localized: "Heart rate variability (RMSSD)"), String(localized: "ms"), plausible: 3...300) { $0.avgHrv },
            row(String(localized: "Breathing rate in sleep"), String(localized: "breaths/min"), decimals: 1, plausible: 4...40) { $0.respRateBpm },
            // Only a reading in percent: a WHOOP strap's own oxygen figure is a raw ratio, not a percentage.
            row(String(localized: "Blood oxygen in sleep"), "%", decimals: 1, plausible: 70...100) { $0.spo2Pct },
        ]
        let inWindow = workouts.filter {
            let day = fmt.string(from: Date(timeIntervalSince1970: TimeInterval($0.startTs)))
            return day >= from && day <= today
        }
        let minutes = inWindow.reduce(0.0) { $0 + (($1.durationS ?? Double($1.endTs - $1.startTs)) / 60) }
        let activity = [
            row(String(localized: "Steps"), String(localized: "report.per-day", defaultValue: "a day", comment: "Unit after a count, e.g. 8,000 a day"), plausible: 1...100_000) { $0.steps.map(Double.init) },
            Row(label: String(localized: "Workouts recorded"), value: inWindow.isEmpty ? nil : String(localized: "\(inWindow.count) (\(Int(minutes.rounded())) min in all)"),
                range: nil, change: nil, days: Set(inWindow.map { fmt.string(from: Date(timeIntervalSince1970: TimeInterval($0.startTs))) }).count),
        ]
        let nights = window.filter { ($0.totalSleepMin ?? 0) > 30 }.count
        return DoctorReport(from: from, to: today, periodDays: periodDays, sleep: sleep, heart: heart, activity: activity,
                            nightsCovered: nights)
    }
}
