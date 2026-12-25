import Foundation
import StrandAnalytics
import StrandFitness

/// `--noop-strap-demo <zero|week|long|off|locked|unlocked|syncing|charging|normal|low>`, in every build (the test phone runs Release, as
/// `--noop-sky`): the states of the strap's row on You and of Strap controls with sample values, held in memory, so they can be pictured without the
/// wearer's data or a strap. zero: no streak, connected. week: a 5-day streak with a missed day before it. long: 12
/// days, between 7 and 14, best 31. off: the strap disconnected and its battery not known. locked: connected, the
/// strap saying its history is locked, with the week streak. unlocked: the
/// same strap handing history over with its certificate run out. syncing: a backlog
/// coming in, 42% read (Today too). charging: on the pack at 57% and rising. normal: 76%,
/// off the pack. low: 14%. Nothing is written to the store or settings, and the page's buttons send nothing to the
/// strap. Without the argument, nothing of it runs.
enum NoopStrapDemo: String {
    case zero, week, long, off, locked, unlocked, syncing, charging, normal, low

    nonisolated static let current: NoopStrapDemo? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--noop-strap-demo"), i + 1 < args.count else { return nil }
        return NoopStrapDemo(rawValue: args[i + 1])
    }()

    var battery: Int? {
        switch self {
        case .off: nil
        case .charging: 57
        case .low: 14
        default: 76
        }
    }
    var charging: Bool { self == .charging }
    static let strapName = "WHOOP 5.0 / MG"
    static let onWrist = WearStreak.label(seconds: 29 * 3_600)
    static let lastSyncedAgo: TimeInterval = 4 * 60
    @MainActor static let catchUp = HistoryCatchUpStore.Shown(percent: 42, minutesLeft: 5,
                                                              reached: Date().addingTimeInterval(-3 * 86_400))
    static let lastCharged: String = {
        let date = Date().addingTimeInterval(-2 * 86_400)
        let when = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        let percent = 100
        return String(localized: "\(when), to \(percent)%")
    }()

    /// The sample battery week, a reading every 8 minutes along straight runs, ending at `battery`.
    var week: NoopStrapBatteryWeek { Self.weeks[self] ?? Self.weeks[.normal]! }

    private static let weeks: [NoopStrapDemo: NoopStrapBatteryWeek] = {
        let now = Int(Date().timeIntervalSince1970)
        /// Runs of (hours ago at the start, level there, hours ago at the end, level there).
        func week(_ runs: [(Double, Double, Double, Double)]) -> NoopStrapBatteryWeek {
            var levels: [(ts: Int, soc: Double)] = []
            for (fromH, fromSoc, toH, toSoc) in runs {
                let from = now - Int(fromH * 3_600), to = now - Int(toH * 3_600)
                for ts in stride(from: from, through: to, by: 480) {
                    let f = Double(ts - from) / Double(max(1, to - from))
                    levels.append((ts, (fromSoc + (toSoc - fromSoc) * f).rounded()))
                }
            }
            return NoopStrapBatteryWeek(levels: levels, ratedHours: BatteryEstimator.ratedLifeHoursWhoop5)
        }
        let normal = week([(168, 54, 74.5, 23), (74, 24, 72.5, 100), (72, 100, 0, 76)])
        return [.normal: normal,
                .charging: week([(168, 88, 156.5, 82), (156, 83, 155, 100), (154.5, 100, 0.95, 35), (0.92, 35, 0, 57)]),
                .low: week([(168, 100, 0, 14)])]
    }()

    /// The sample streak, made once by the real count from sample hours per day.
    var shown: WearDays.Shown {
        switch self {
        case .zero: Self.samples[.zero]!
        case .week: Self.samples[.week]!
        case .long: Self.samples[.long]!
        case .charging, .normal: Self.samples[.lit]!
        case .off, .locked, .unlocked, .syncing, .low: Self.samples[.week]!
        }
    }

    private enum Sample { case zero, week, long, lit }

    private static let samples: [Sample: WearDays.Shown] = {
        let cal = WearDays.calendar
        let now = Date()
        let today = cal.startOfDay(for: now)
        /// Worn (9 to 23 h) on the days `worn` back from today and nothing on the others; `soFar` hours today. With no run
        /// any heart rate today would start one, so the zero sample has none yet.
        func shown(worn: [ClosedRange<Int>], soFar: Double = 2) -> WearDays.Shown {
            var coverage: [Date: Double] = [today: soFar * 3_600]
            for back in worn.flatMap({ Array($0) }) {
                guard let day = cal.date(byAdding: .day, value: -back, to: today) else { continue }
                // 9 to 23 hours, so the week's flames fill unevenly.
                coverage[day] = Double(9 + (back * 5) % 15) * 3_600
            }
            let reading = WearDayStreak.reading(coverage: coverage, syncedThrough: now, today: now, calendar: cal)
            return WearDays.Shown(reading, coverage: coverage, today: today, calendar: cal)
        }
        return [.zero: shown(worn: [3...9], soFar: 0),
                .week: shown(worn: [1...5, 7...15]),
                .long: shown(worn: [1...12, 14...44]),
                // The long run with today already worn, so the flame burns in full.
                .lit: shown(worn: [1...12, 14...44], soFar: 5)]
    }()
}
