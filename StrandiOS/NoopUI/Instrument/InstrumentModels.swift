#if os(iOS)
import SwiftUI
import UIKit
import StrandAnalytics
import WhoopStore

enum NoopInstrumentRange: String, CaseIterable, Identifiable {
    case overview = "overview"
    case thirty = "30"
    case ninety = "90"
    case halfYear = "180"
    case year = "365"
    case all = "All"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .overview: "Trends period"
        case .thirty: "30D"
        case .ninety: "3M"
        case .halfYear: "6M"
        case .year: "1Y"
        case .all: "All"
        }
    }
    var requestedDayCount: Int? {
        switch self {
        case .thirty: 30
        case .ninety: 90
        case .halfYear: 180
        case .year: 365
        case .all, .overview: nil
        }
    }

    func dayCount(total: Int) -> Int {
        min(requestedDayCount ?? total, total)
    }

    func isAvailable(total: Int) -> Bool {
        guard let requestedDayCount else { return true }
        return requestedDayCount <= total
    }
}

enum NoopInstrumentGroup: String, CaseIterable, Identifiable {
    case night = "Night"
    case day = "Day"
    case effort = "Strain"
    case body = "Body"
    case logged = "Logged"

    var id: String { rawValue }
    var heading: String { self == .logged ? "What you log" : rawValue }
}

struct NoopInstrumentSignal: Identifiable {
    let key: String
    let name: String
    let group: NoopInstrumentGroup
    let unit: String
    let decimals: Int
    let better: Int
    let threshold: Double
    var hours = false
    var big = false
    var behavior = false

    var id: String { key }
}

struct NoopInstrumentSnapshot: Identifiable {
    let signal: NoopInstrumentSignal
    let value: String
    let unit: String
    let delta: String
    let points: [CGPoint?]

    var id: String { signal.key }
}

struct NoopInstrumentAssessment: Equatable {
    let day: String
    let value: Double
    let label: String
    let outside: Bool
    let personalRange: ClosedRange<Double>?
    var rangeCaption = "Personal range"
}

struct NoopInstrumentShiftOption: Identifiable {
    let lag: Int
    let label: String
    let coefficient: String
    let selected: Bool
    var id: Int { lag }
}

struct NoopInstrumentComparisonModel {
    let first: NoopInstrumentSignal
    let second: NoopInstrumentSignal
    let worn: Int
    let axis: [String]
    let secondLegend: String
    let fitCount: Int
    let fitCoefficient: String
    let clears: Bool
    let fitRead: String
    let shifts: [NoopInstrumentShiftOption]
    let bestLabel: String
    let shiftRead: String
    /// The window's days, A's values and B's values read `shift` days later, aligned by day.
    var days: [Date] = []
    var firstValues: [Double?] = []
    var secondValues: [Double?] = []
    /// One sentence in plain words from the paired days, nil with too few of them.
    var headline: String?
    var format: (NoopInstrumentSignal, Double) -> String = { _, v in String(format: "%.0f", v) }
}

struct NoopInstrumentCorrelation {
    let coefficient: Double
    let count: Int
    let lag: Int
}

#endif
