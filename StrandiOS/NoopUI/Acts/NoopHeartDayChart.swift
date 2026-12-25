#if os(iOS)
import Charts
import SwiftUI

/// The Heart sheet's chart of the day (5 Nov 2026): the session page's heart-rate card (its card, title
/// and Avg / Min / Max row) over a Swift Charts line with the shared chart touch, so it reads, zooms and
/// pans like every other chart in Aura. The day is read at a fine step, so a pinch shows real detail.
/// The dashed line is the wearer's own resting pulse.
struct NoopHeartDayChart: View {
    /// The day's points from the day record, drawn until the finer read lands.
    let dayPoints: [NoopDayRecord.HeartBucket]
    let start: Date?
    let end: Date
    let resting: Double?
    /// A day gone by: nothing more will be recorded on it.
    var past = false

    @Environment(Repository.self) private var repo
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopKit) private var kit
    @State private var fine: [(time: Date, bpm: Double)] = []
    @Environment(\.noopNeon) private var neon
    @Environment(\.noopGlows) private var glows
    /// The chart's small words, one step lighter on a Neon card, as `noopCardFaint`.
    private var faint: Color { neon == nil && !glows ? NoopHTMLColor.faint : NoopHTMLColor.copy }
    private var small: Font { neon == nil ? NoopHTMLFont.sans(NoopType.eyebrow) : NoopNeonType.words(NoopType.eyebrow) }

    private var points: [(time: Date, bpm: Double)] {
        !fine.isEmpty ? fine : dayPoints.map { (Date(timeIntervalSince1970: TimeInterval($0.ts)), $0.bpm) }
    }

    var body: some View {
        let points = points
        VStack(alignment: .leading, spacing: 14) {
            if neon == nil {
                NoopSessionCardTitle(symbol: "heart.fill", title: "Heart rate")
            } else {
                NoopNeonTitle(text: String(localized: "Heart rate"), end: .none).foregroundStyle(.white)
            }
            if points.isEmpty {
                Text(past ? "No heart rate was recorded this day."
                          : "No heart rate recorded yet today. The line fills in as it arrives.")
                    .noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                figures(points.map(\.bpm))
                chart(points)
                if let resting {
                    Text("Dashes are your own resting line, \(Int(resting.rounded())) bpm")
                        .noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
                }
            }
        }
        // The session card's padding and frame on the shared clear glass (the sheet's backdrop shows through).
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(radius: NoopRadius.panel, inset: 18))
        .task(id: "\(start?.timeIntervalSince1970 ?? 0):\(dayPoints.count)") { await load() }
    }

    private func figures(_ values: [Double]) -> some View {
        let average = values.reduce(0, +) / Double(max(1, values.count))
        // In a row while the three fit; at large text sizes one under another, as on the session page.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                figure("Avg", average); figure("Min", values.min() ?? 0); figure("Max", values.max() ?? 0)
            }
            VStack(alignment: .leading, spacing: 12) {
                figure("Avg", average); figure("Min", values.min() ?? 0); figure("Max", values.max() ?? 0)
            }
        }
    }

    private func figure(_ label: String, _ bpm: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.noopLocalized).noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(Int(bpm.rounded()))").noopCardFont(outline ? .sans(NoopType.title2, weight: .bold) : .outfit(NoopType.title2, weight: .medium))
                    .foregroundStyle(outline ? kit?.figure(.heart) ?? NoopGlowTopic.heart.bright : NoopHTMLColor.ink).monospacedDigit()
                Text("bpm").noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chart(_ points: [(time: Date, bpm: Double)]) -> some View {
        let values = points.map(\.bpm) + (resting.map { [$0] } ?? [])
        let lo = max(30, (values.min() ?? 50) - 6), hi = (values.max() ?? 100) + 6
        let opens = start ?? points.first!.time
        let closes = max(end, points.last!.time, opens.addingTimeInterval(60))
        // A sliver either side, so the dot at either end is not cut in half by the plot's edge.
        let margin = closes.timeIntervalSince(opens) * 0.015
        let first = opens.addingTimeInterval(-margin), last = closes.addingTimeInterval(margin)
        let dates = points.map(\.time)
        let tint = neon != nil ? Color(hex: 0xFFC4D2) : outline || glows ? NoopGlowTopic.heart.bright(kit) : NoopHTMLColor.blue
        return NoopChartZoomReader { zoom in
            Chart {
                if let resting {
                    RuleMark(y: .value("Resting", resting))
                        .foregroundStyle(Color.white.opacity(neon == nil ? 0.28 : 0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
                if points.count > 1 {
                    // A strap off for twenty minutes or more reads as a gap, not a line across it.
                    NoopGapAwareLine(points: points.map { (date: $0.time, value: $0.bpm) }, tint: tint, floor: lo,
                                     minimumGap: NoopChartGaps.threshold(dates, minimum: 1200))
                }
                if let p = points.last {
                    PointMark(x: .value("Time", p.time), y: .value("bpm", p.bpm))
                        .symbol { Circle().fill(.white).frame(width: 7, height: 7).shadow(color: tint, radius: 5) }
                }
            }
            .chartYScale(domain: lo...hi)
            .chartXScale(domain: first...last)
            .chartPlotStyle { $0.clipped() }
            .chartYAxis {
                AxisMarks(position: .trailing, values: NoopChartAxis.yValues(lo...hi, count: 3)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 4])).foregroundStyle(Color.white.opacity(0.08))
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text("\(Int(v))").font(small)
                                .foregroundStyle(zoom > 1.001 ? Color.clear : faint)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                NoopPinnedYAxisLabels(proxy: proxy, values: NoopChartAxis.yValues(lo...hi, count: 3)) { "\(Int($0))" }
            }
            .chartXAxis {
                // The first and last labels hang inward from the plot's edges, as on the session chart.
                AxisMarks(values: Self.axisDates(opens, closes, count: NoopChartAxis.ticks(3, zoom))) { value in
                    AxisValueLabel(anchor: value.index == 0 ? .topLeading
                                   : value.index == value.count - 1 ? .topTrailing : .top,
                                   collisionResolution: .disabled) {
                        if let d = value.as(Date.self) { Text(AppClock.hourMinuteFormatter().string(from: d)) }
                    }
                    .font(small).foregroundStyle(faint)
                }
            }
            .noopChart(x: Date.self, snap: dates, zoom: false, gap: 1200) { x in
                points.first { $0.time == x }.map { p in
                    NoopChartReadout(value: "\(Int(p.bpm.rounded())) bpm",
                                     detail: AppClock.hourMinuteFormatter().string(from: p.time), y: p.bpm, tint: tint)
                }
            }
        }
        // The zoom wraps the reader, so the time axis sees the zoom and adds labels as the chart widens.
        .noopChartZoom()
        .noopChartVoice(String(localized: "Heart rate")) {
            // The resting line is a sentence of its own under the chart.
            NoopChartVoice(title: String(localized: "Heart rate"), dated: points.map { ($0.time, $0.bpm) }) {
                String(localized: "\(Int($0.rounded())) bpm")
            }
        }
        .padding(.top, 30)
        .frame(height: 220)
    }

    static func axisDates(_ first: Date, _ last: Date, count: Int) -> [Date] {
        let span = last.timeIntervalSince(first)
        guard span > 0, count > 1 else { return [first] }
        return (0..<count).map { first.addingTimeInterval(span * Double($0) / Double(count - 1)) }
    }

    private func load() async {
        guard let start else { fine = []; return }
        let from = Int(start.timeIntervalSince1970), to = Int(end.timeIntervalSince1970)
        guard to > from else { return }
        let result = await repo.timelineSeries(metric: .hr, from: from, to: to, targetPoints: 360)
        guard !Task.isCancelled else { return }
        fine = result.points.map { ($0.date, $0.value) }
        #if DEBUG
        // `--noop-sample-heart` (with `--noop-sample-heart-count N`, default a reading every 3 min) fills a
        // day with no heart rate, so the chart can be checked on demo data, which has none.
        let args = CommandLine.arguments
        if fine.isEmpty, dayPoints.isEmpty, args.contains("--noop-sample-heart") {
            let count = args.firstIndex(of: "--noop-sample-heart-count").flatMap { args.indices.contains($0 + 1) ? Int(args[$0 + 1]) : nil }
                ?? max(1, (to - from) / 180)
            let step = count > 1 ? Double(to - from) / Double(count - 1) : 0
            fine = (0..<count).map { i in
                let t = Double(i) / Double(max(1, count - 1))
                return (Date(timeIntervalSince1970: Double(from) + step * Double(i)),
                        66 + 9 * sin(t * 9) + (t > 0.55 && t < 0.62 ? 58 : 0))
            }
        }
        #endif
    }
}
#endif
