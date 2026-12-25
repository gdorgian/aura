import Foundation

/// You now against you at the same time of an earlier year: four weeks ending on the anchor day, and the
/// same four weeks `monthsBack` earlier.
///
/// A daily baseline moves with the person, so it can never show a slow drift. This can. It is honest about
/// devices: a change is only called when one device measured both periods. Across two devices the averages
/// are still shown, without a verdict, because a switch of sensor moves these numbers on its own.
///
/// Pure and database-free.
public enum PastSelfComparison {

    public struct Metric: Equatable, Sendable, Identifiable {
        public let id: String
        /// Nil when neither direction is better (weight).
        public let higherIsBetter: Bool?
        /// Smaller changes read as steady.
        public let steadyWithin: Double
        /// The change that takes the marker to the end of its track.
        public let fullScale: Double
        /// Fewest days in EACH period before it is averaged.
        public let minDays: Int
        /// Readings under this are partial days, not low ones (a phone's scraps of sleep), and are left out.
        public let leastReading: Double

        public init(id: String, higherIsBetter: Bool?, steadyWithin: Double, fullScale: Double, minDays: Int = 7,
                    leastReading: Double = 0) {
            self.id = id
            self.higherIsBetter = higherIsBetter
            self.steadyWithin = steadyWithin
            self.fullScale = fullScale
            self.minDays = minDays
            self.leastReading = leastReading
        }
    }

    public struct Sample: Equatable, Sendable {
        public let day: String
        public let value: Double
        public let device: String

        public init(day: String, value: Double, device: String) {
            self.day = day
            self.value = value
            self.device = device
        }
    }

    public enum Call: Equatable, Sendable {
        case better, worse, steady
        /// It moved, and neither direction is better.
        case changed
        /// Two devices measured the two periods.
        case differentDevices
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public let metric: Metric
        public let then: Double
        public let now: Double
        public let thenDevice: String
        public let nowDevice: String
        public let call: Call
        public var id: String { metric.id }
        public var change: Double { now - then }
        /// -1...1 along the marker's track.
        public var travel: Double { max(-1, min(1, change / metric.fullScale)) }
    }

    public enum Headline: Equatable, Sendable {
        case better, worse, mixed, same, roughGuide, nothingYet
    }

    public struct Result: Equatable, Sendable {
        public let rows: [Row]
        public let headline: Headline
    }

    public static let windowDays = 28

    /// The comparison for one period. A metric short of days in either period is left out.
    public static func compare(_ series: [(metric: Metric, samples: [Sample])],
                               anchorDay: String,
                               monthsBack: Int) -> Result {
        guard let nowRange = range(endingOn: anchorDay, monthsBack: 0),
              let thenRange = range(endingOn: anchorDay, monthsBack: monthsBack) else {
            return Result(rows: [], headline: .nothingYet)
        }
        var rows: [Row] = []
        for (metric, all) in series {
            let samples = all.filter { $0.value >= metric.leastReading }
            let now = samples.filter { nowRange.contains($0.day) && $0.value.isFinite }
            let then = samples.filter { thenRange.contains($0.day) && $0.value.isFinite }
            // A device that measured both periods gives the only change worth calling, so it comes first.
            let usable = { (rows: [Sample], device: String) in
                Set(rows.filter { $0.device == device }.map(\.day)).count >= metric.minDays
            }
            let shared = Set(now.map(\.device)).intersection(then.map(\.device))
                .filter { usable(now, $0) && usable(then, $0) }
                .max { a, b in
                    (now.filter { $0.device == a }.count + then.filter { $0.device == a }.count, b)
                        < (now.filter { $0.device == b }.count + then.filter { $0.device == b }.count, a)
                }
            let nowDevice = shared ?? mainDevice(now)
            let thenDevice = shared ?? mainDevice(then)
            guard let nowDevice, let thenDevice,
                  let nowMean = mean(now.filter { $0.device == nowDevice }, minDays: metric.minDays),
                  let thenMean = mean(then.filter { $0.device == thenDevice }, minDays: metric.minDays) else { continue }
            let call = call(metric: metric, then: thenMean, now: nowMean, sameDevice: nowDevice == thenDevice)
            rows.append(Row(metric: metric, then: thenMean, now: nowMean,
                            thenDevice: thenDevice, nowDevice: nowDevice, call: call))
        }
        return Result(rows: rows, headline: headline(rows))
    }

    /// True when the history reaches back to that period for at least one metric.
    public static func hasHistory(_ series: [(metric: Metric, samples: [Sample])],
                                  anchorDay: String, monthsBack: Int) -> Bool {
        !compare(series, anchorDay: anchorDay, monthsBack: monthsBack).rows.isEmpty
    }

    private static func call(metric: Metric, then: Double, now: Double, sameDevice: Bool) -> Call {
        guard sameDevice else { return .differentDevices }
        let change = now - then
        guard abs(change) >= metric.steadyWithin else { return .steady }
        guard let higherIsBetter = metric.higherIsBetter else { return .changed }
        return (change > 0) == higherIsBetter ? .better : .worse
    }

    private static func headline(_ rows: [Row]) -> Headline {
        guard !rows.isEmpty else { return .nothingYet }
        let better = rows.filter { $0.call == .better }.count
        let worse = rows.filter { $0.call == .worse }.count
        if better == 0 && worse == 0 {
            return rows.allSatisfy { $0.call == .differentDevices } ? .roughGuide : .same
        }
        if better > worse { return .better }
        if worse > better { return .worse }
        return .mixed
    }

    private static func mean(_ samples: [Sample], minDays: Int) -> Double? {
        guard !samples.isEmpty, Set(samples.map(\.day)).count >= minDays else { return nil }
        return samples.reduce(0) { $0 + $1.value } / Double(samples.count)
    }

    private static func mainDevice(_ samples: [Sample]) -> String? {
        var counts: [String: Int] = [:]
        for sample in samples { counts[sample.device, default: 0] += 1 }
        return counts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    /// `yyyy-MM-dd` keys sort as dates, so a closed string range is a date range.
    private static func range(endingOn day: String, monthsBack: Int) -> ClosedRange<String>? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let format = DateFormatter()
        format.calendar = calendar
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = calendar.timeZone
        format.dateFormat = "yyyy-MM-dd"
        guard let anchor = format.date(from: day),
              let end = calendar.date(byAdding: .month, value: -monthsBack, to: anchor),
              let start = calendar.date(byAdding: .day, value: -(windowDays - 1), to: end) else { return nil }
        return format.string(from: start)...format.string(from: end)
    }
}
