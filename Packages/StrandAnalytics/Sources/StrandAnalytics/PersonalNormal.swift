import Foundation

/// Your own normal: the middle of the last 30 days' readings (mean ± one standard deviation). The measure
/// sheets draw it as the band behind a chart, and `NightOutliers` calls a night unusual when it falls outside
/// it, so the two can never disagree.
public struct PersonalNormal: Equatable, Sendable {
    public let low: Double
    public let high: Double
    public let mean: Double

    /// Days back a normal looks, up to and including the reading it judges.
    public static let days = 30

    public init?(_ values: [Double]) {
        guard values.count >= 5 else { return nil }
        let m = values.reduce(0, +) / Double(values.count)
        let sd = (values.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(values.count - 1)).squareRoot()
        mean = m
        low = m - sd
        high = m + sd
    }

    public enum Status: Sendable { case below, within, above }
    public func status(_ v: Double) -> Status { v < low ? .below : v > high ? .above : .within }

    /// The normal as of each reading: the readings after `days` days before it, up to and including its date.
    /// `dates` run oldest first, one value per date.
    public static func rolling(dates: [Date], values: [Double], calendar: Calendar = .current) -> [PersonalNormal?] {
        var start = 0
        return dates.indices.map { i in
            let cutoff = calendar.date(byAdding: .day, value: -days, to: dates[i]) ?? dates[i]
            while start < i, dates[start] <= cutoff { start += 1 }
            var end = i
            while end + 1 < dates.count, dates[end + 1] <= dates[i] { end += 1 }
            return PersonalNormal(Array(values[start...end]))
        }
    }
}
