import SwiftUI
import Charts
import StrandAnalytics
import StrandImport
import WhoopStore

/// The session page's Power section: average, weighted average and peak power, critical power from the
/// last 90 days, and the time spent at each power. Power comes from Apple Health (an Apple Watch on a run,
/// a power meter on a ride), so a session without one shows nothing here. The math is ``PowerAnalysis``.
struct NoopSessionPower: View {
    let row: WorkoutRow

    @State private var summary: PowerAnalysis.Summary?
    @State private var bands: [PowerAnalysis.Band] = []
    @State private var critical: PowerAnalysis.CriticalPower?

    /// Under a minute of power is too little to describe.
    private static let minimumSeconds = 60
    private static let bandWidth = 25
    private static let tint = NoopHTMLColor.warm

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let summary {
                NoopSessionHeading(title: "Power")
                summaryCard(summary)
                if bands.count >= 2 { distributionCard.transition(.opacity) }
            }
        }
        .task(id: "\(row.startTs)|\(row.sport)") { await load() }
    }

    private func load() async {
        func readings(_ xs: [TCXExporter.SensorSample]) -> [PowerAnalysis.Reading] {
            xs.map { PowerAnalysis.Reading(ts: $0.ts, watts: Double($0.value)) }
        }
        let session = readings(await SessionExport.power(row))
        guard let s = PowerAnalysis.summary(session), s.seconds >= Self.minimumSeconds else { return }
        noopWithAnimation(NoopMotion.fade) {
            summary = s
            bands = PowerAnalysis.distribution(session, width: Self.bandWidth)
        }
        let past = readings(await SessionExport.power(row, lookbackDays: 90))
        let fit = PowerAnalysis.criticalPower(PowerAnalysis.bestEfforts(past))
        noopWithAnimation(NoopMotion.fade) { critical = fit }
    }

    private func summaryCard(_ s: PowerAnalysis.Summary) -> some View {
        NoopSessionCard {
            VStack(alignment: .leading, spacing: 14) {
                NoopSessionCardTitle(symbol: "bolt.fill", title: "Power")
                // One row while the three fit on a line each; stacked at the largest text sizes.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) { figures(s) }
                    VStack(alignment: .leading, spacing: 12) { figures(s) }
                }
                if let critical {
                    Divider().overlay(NoopHTMLColor.border)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("Critical power").font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                                .foregroundStyle(NoopHTMLColor.ink)
                            if critical.isEstimate {
                                Text("estimate").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                                    .foregroundStyle(Self.tint)
                                    .padding(.horizontal, 7).frame(minHeight: 18)
                                    .background(Self.tint.opacity(0.13), in: Capsule())
                            }
                            Spacer()
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text("\(Int(critical.watts.rounded()))")
                                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
                                    .foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
                                Text("W").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                            }
                        }
                        Text(criticalLine(critical))
                            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    private func criticalLine(_ c: PowerAnalysis.CriticalPower) -> String {
        let base = "The power you could hold for a long time, from your best 3 to 20 minute efforts in the last 90 days."
        return c.isEstimate ? base + String(localized: " A hard effort of 10 minutes or more makes it firmer.") : base
    }

    private var distributionCard: some View {
        let width = Self.bandWidth
        return NoopSessionCard {
            VStack(alignment: .leading, spacing: 14) {
                NoopSessionCardTitle(symbol: "chart.bar.fill", title: "Time at power")
                Chart {
                    ForEach(bands, id: \.low) { band in
                        // The axis is continuous watts, so each bar spans its band, less a hairline gap.
                        RectangleMark(xStart: .value("From", Double(band.low) + 1.5),
                                      xEnd: .value("To", Double(band.low + width) - 1.5),
                                      yStart: .value("Minutes", 0.0),
                                      yEnd: .value("Minutes", Double(band.seconds) / 60))
                            .foregroundStyle(Self.tint.opacity(band.seconds > 0 ? 0.85 : 0))
                            .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                    }
                    if let critical {
                        RuleMark(x: .value("Critical power", critical.watts))
                            .foregroundStyle(NoopHTMLColor.ink.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .annotation(position: .trailing, alignment: .top, spacing: 4) {
                                Text("CP").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                                    .foregroundStyle(NoopHTMLColor.copy)
                            }
                    }
                }
                .chartXScale(domain: Double(bands.first?.low ?? 0)...Double((bands.last?.low ?? 0) + width))
                .chartXAxis {
                    // Three labels: at the largest text sizes, more run into each other.
                    AxisMarks(values: .automatic(desiredCount: 3)) { value in
                        AxisValueLabel {
                            if let w = value.as(Double.self) { Text("\(Int(w)) W") }
                        }
                        .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(NoopHTMLColor.border)
                        AxisValueLabel {
                            if let m = value.as(Double.self) { Text("\(Int(m.rounded())) min") }
                        }
                        .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                    }
                }
                .frame(height: 150)
                // Axis labels share a 150 pt plot; past this size they run into each other. The card's
                // own text keeps scaling.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .noopChartVoice(String(localized: "Time at power")) {
                    let watts: (Double) -> String = { String(localized: "\(Int($0)) to \(Int($0) + width) watts") }
                    var voice = NoopChartVoice(title: String(localized: "Time at power"),
                                               points: bands.map { (x: Double($0.low), y: Double($0.seconds) / 60) },
                                               value: { NoopFitnessFormat.duration($0 * 60) }, place: watts)
                    voice.axis = String(localized: "Power")
                    voice.saysLatest = false
                    voice.saysTrend = false
                    if let most = bands.max(by: { $0.seconds < $1.seconds }) {
                        voice.notes.append(String(localized: "Most time at \(watts(Double(most.low)))"))
                    }
                    if let critical { voice.notes.append(String(localized: "Critical power \(Int(critical.watts.rounded())) watts")) }
                    return voice
                }
            }
        }
    }

    @ViewBuilder private func figures(_ s: PowerAnalysis.Summary) -> some View {
        figure("Avg", s.average)
        figure("Weighted", s.weightedAverage)
        figure("Max", s.max)
    }

    private func figure(_ label: String, _ watts: Double?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .lineLimit(1).fixedSize()
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(watts.map { "\(Int($0.rounded()))" } ?? "—")
                    .font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit()
                if watts != nil {
                    Text("W").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
            .fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
