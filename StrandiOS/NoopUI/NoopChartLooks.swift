#if os(iOS)
import Charts
import SwiftUI

/// How a trend is drawn, chosen in Settings › Trends and scores: one measure over days or weeks, as a line (the
/// default) or as bars. Charts of one day, of two measures and of a forecast stay lines.
enum NoopTrendStyle {
    static let key = UnitPrefs.trendChartStyleKey
    static let bars = "bar"

    /// Where a bar stands: on zero when the scale holds it, otherwise on the scale's floor.
    static func base(_ domain: ClosedRange<Double>) -> Double { min(max(0, domain.lowerBound), domain.upperBound) }

    /// A bar's width for readings this far apart on a plot of about `plot` points.
    static func barWidth(_ dates: [Date], span: TimeInterval? = nil, plot: CGFloat = 310) -> CGFloat {
        guard dates.count > 1, let first = dates.first, let last = dates.last else { return 14 }
        let steps = zip(dates, dates.dropFirst()).map { $1.timeIntervalSince($0) }.sorted()
        let step = max(steps[steps.count / 2], 1), whole = max(span ?? last.timeIntervalSince(first), step)
        return min(14, max(1.5, plot * CGFloat(step / whole) * 0.62))
    }

    /// One bar of a drawn (Canvas) trend, standing on `base`, up or down.
    static func bar(x: CGFloat, y: CGFloat, base: CGFloat, width: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x - width / 2, y: min(y, base), width: width, height: max(1, abs(base - y))),
             cornerRadius: min(3, width / 2), style: .continuous)
    }
}

/// The bars that stand in for `NoopGapAwareLine` on a trend. A day without a reading is an empty place.
struct NoopTrendBars: ChartContent {
    let points: [(date: Date, value: Double)]
    let domain: ClosedRange<Double>
    /// The whole axis when it is longer than the readings.
    var span: TimeInterval? = nil
    let color: (Double) -> Color

    var body: some ChartContent {
        let base = NoopTrendStyle.base(domain)
        let width = NoopTrendStyle.barWidth(points.map(\.date), span: span)
        ForEach(points.indices, id: \.self) { i in
            BarMark(x: .value("Date", points[i].date), yStart: .value("Floor", base), yEnd: .value("Value", points[i].value),
                    width: .fixed(width))
                .foregroundStyle(color(points[i].value))
                .cornerRadius(min(3, width / 2))
        }
    }
}

/// How the night's stages are drawn, chosen in Settings › Sleep: stepped (the default), each stage in its own row,
/// or one ribbon. Small one-line strips and the dial have one shape each.
enum NoopSleepChart: String, CaseIterable {
    case stepped, rows, ribbon

    static let key = "noop.sleep.chart"
    static var current: NoopSleepChart { UserDefaults.standard.string(forKey: key).flatMap(NoopSleepChart.init) ?? .stepped }

    var title: String {
        switch self {
        case .stepped: "Stepped"
        case .rows: "Rows"
        case .ribbon: "Ribbon"
        }
    }

    /// The full-width track behind each stage's row.
    static func tracks(_ context: GraphicsContext, _ size: CGSize, thick: CGFloat) {
        let lane = size.height / 4
        for i in 0..<4 {
            let rect = CGRect(x: 0, y: lane * (CGFloat(i) + 0.5) - thick / 2, width: size.width, height: thick)
            context.fill(Path(roundedRect: rect, cornerRadius: 4, style: .continuous), with: .color(.white.opacity(0.05)))
        }
    }

    /// The ribbon's band, across the middle of the chart.
    static func band(_ size: CGSize) -> CGRect {
        CGRect(x: 0, y: size.height * 0.24, width: size.width, height: size.height * 0.52)
    }
}
#endif
