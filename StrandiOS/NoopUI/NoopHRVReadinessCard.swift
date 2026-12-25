#if os(iOS)
import SwiftUI
import Charts
import WhoopStore
import StrandAnalytics

// NoopHRVReadinessCard — the Plews/Altini readiness reading on the HRV sheet.
//
// HRVReadiness compares a 7-night HRV average with your own normal band (±0.5 SD of ln RMSSD over 60
// nights). The card leads with the conclusion and the advice, draws the last 28 nights of that
// average over the band (HRV4Training), and colours only what sits outside it (Apple Vitals). Read-only:
// it feeds no score or gate.

/// The readiness of the latest night, with the 28 nights before it for the trend.
struct NoopHRVReadiness: Equatable {
    struct Night: Equatable, Identifiable {
        let date: Date
        /// That night's own reading, ms.
        let value: Double
        let baseline: Double
        let low: Double
        let high: Double
        var id: Date { date }
    }

    /// Valid nights counted so far, for the learning state.
    let validNights: Int
    /// Nil while there are fewer than `HRVReadiness.minNights` valid nights.
    let latest: HRVReadinessResult?
    /// Oldest first; empty while learning.
    let nights: [Night]

    static let trendNights = 28

    /// Nil when there is no HRV at all, so the card stays away.
    @MainActor static func build(days: [DailyMetric]) -> NoopHRVReadiness? {
        let cfg = Baselines.hrvCfg
        let rows: [(date: Date, value: Double)] = days
            .compactMap { d in
                guard let v = d.avgHrv, cfg.minVal <= v, v <= cfg.maxVal,
                      let date = NoopMetricSheet.dayDate(d.day) else { return nil }
                return (date, v)
            }
            .sorted { $0.date < $1.date }
        guard !rows.isEmpty else { return nil }
        let values = rows.map(\.value)
        // The engine reads at most the long window plus the CV trend; more history changes nothing.
        let reach = HRVReadiness.longWindow + HRVReadiness.cvTrendWindow
        var nights: [Night] = []
        let first = max(HRVReadiness.minNights, rows.count - trendNights + 1)
        for end in stride(from: first, through: rows.count, by: 1) {
            let slice = values[max(0, end - reach)..<end].map(Optional.some)
            guard let r = HRVReadiness.evaluate(avgHrv: slice) else { continue }
            nights.append(Night(date: rows[end - 1].date, value: values[end - 1],
                                baseline: r.baseline7Ms, low: r.normalLowMs, high: r.normalHighMs))
        }
        let latest = HRVReadiness.evaluate(avgHrv: values.suffix(reach).map(Optional.some))
        return NoopHRVReadiness(validNights: rows.count, latest: latest, nights: nights)
    }
}

struct NoopHRVReadinessCard: View {
    let readiness: NoopHRVReadiness

    @Environment(\.noopAccent) private var accent
    @State private var picked: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel("Readiness · 7-night trend")
            if let latest = readiness.latest {
                ready(latest)
            } else {
                learning
            }
            NoopMethodNote(text: "An estimate from your nightly HRV, not medical advice.", method: .hrvReadiness)
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }

    // MARK: Ready

    private func ready(_ r: HRVReadinessResult) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.headline(r.tier))
                    .font(NoopHTMLFont.outfit(NoopType.title3)).tracking(-0.4)
                    .foregroundStyle(Self.tone(r.tier))
                Text(Self.advice(r.tier))
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            if r.overreachingWatch {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(NoopHTMLColor.amber).frame(width: 7, height: 7)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                    Text("Your variability is getting flatter while it runs low, a common sign of training hard without enough rest.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Overreaching watch. Your variability is getting flatter while it runs low, a common sign of training hard without enough rest.")
            }
            // The first scored night has no trend to draw yet.
            if readiness.nights.count > 1 {
                trend(r)
                    .frame(height: 132)
                    .padding(.top, NoopSpace.xxs)
            }
            readout(r)
        }
    }

    /// The day under the finger when it lies between nights too far apart to read one for the other.
    private var gap: Date? {
        guard let picked else { return nil }
        let dates = readiness.nights.map(\.date)
        return NoopChartGaps.inGap(picked, among: dates, limit: NoopChartGaps.threshold(dates), reach: 43_200) ? picked : nil
    }

    private var shownNight: NoopHRVReadiness.Night? {
        guard let picked, gap == nil else { return nil }
        return readiness.nights.min { abs($0.date.timeIntervalSince(picked)) < abs($1.date.timeIntervalSince(picked)) }
    }

    /// The footer: the latest night, or the one under your finger.
    private func readout(_ r: HRVReadinessResult) -> some View {
        let night = shownNight
        let baseline = night?.baseline ?? r.baseline7Ms
        let low = night?.low ?? r.normalLowMs, high = night?.high ?? r.normalHighMs
        let lead = night.map { $0.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + " · " } ?? ""
        let line = gap.map { Text(verbatim: "\($0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) · \(String(localized: "No data"))") }
        return (line ?? Text("\(lead)\(Self.ms(baseline)) ms over 7 nights · your normal \(Self.ms(low))–\(Self.ms(high)) ms"))
            .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit()
            .foregroundStyle(night == nil ? NoopHTMLColor.copy : NoopHTMLColor.ink)
            .fixedSize(horizontal: false, vertical: true)
            // A new night rolls the figures; scrubbing (tens of times a visit) does not animate.
            .contentTransition(.numericText())
            .animation(NoopMotion.swap, value: readiness)
    }

    private func trend(_ r: HRVReadinessResult) -> some View {
        let nights = readiness.nights
        let last = nights.last
        let shown = shownNight
        let vs = nights.flatMap { [$0.low, $0.high, $0.baseline] }
        let lo = vs.min() ?? 0, hi = vs.max() ?? 1
        let pad = max((hi - lo) * 0.3, 2)
        return Chart {
            ForEach(nights) { n in
                AreaMark(x: .value("Night", n.date), yStart: .value("Low", n.low), yEnd: .value("High", n.high))
                    .foregroundStyle(accent.fill.opacity(0.12))
                    .interpolationMethod(.monotone)
            }
            ForEach(nights) { n in
                LineMark(x: .value("Night", n.date), y: .value("7-night", n.baseline))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            // Nights whose average left the band take its tone, so the line reads like the chart above.
            ForEach(nights.filter { Self.tier($0) != .normal }) { n in
                PointMark(x: .value("Night", n.date), y: .value("7-night", n.baseline))
                    .foregroundStyle(Self.tone(Self.tier(n)))
                    .symbolSize(14)
            }
            if let shown {
                RuleMark(x: .value("Picked", shown.date))
                    .foregroundStyle(NoopHTMLColor.inkSoft.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Night", shown.date), y: .value("7-night", shown.baseline))
                    .foregroundStyle(Self.tone(Self.tier(shown)))
                    .symbolSize(70)
            } else if let gap {
                RuleMark(x: .value("Picked", gap))
                    .foregroundStyle(NoopHTMLColor.inkSoft.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            } else if let last {
                PointMark(x: .value("Night", last.date), y: .value("7-night", last.baseline))
                    .foregroundStyle(Self.tone(r.tier).opacity(0.28))
                    .symbolSize(220)
                PointMark(x: .value("Night", last.date), y: .value("7-night", last.baseline))
                    .foregroundStyle(Self.tone(r.tier))
                    .symbolSize(60)
            }
        }
        .chartYScale(domain: max(0, lo - pad)...(hi + pad))
        // Room for today's halo before the axis labels.
        .chartXScale(range: .plotDimension(startPadding: 2, endPadding: 10))
        .chartXSelection(value: $picked)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                AxisValueLabel().font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
            }
        }
        .sensoryFeedback(.selection, trigger: shown?.date) { _, _ in MainActor.assumeIsolated { NoopHaptics.tickDue() } }
        .noopChartVoice(String(localized: "Seven-night HRV")) {
            let value: (Double) -> String = { String(localized: "\(Self.ms($0)) ms") }
            return NoopChartVoice(title: String(localized: "Seven-night HRV"), dated: nights.map { ($0.date, $0.baseline) },
                                  usual: NoopChartVoice.usualRange(value(r.normalLowMs), value(r.normalHighMs)), value: value)
        }
    }

    // MARK: Learning

    private var learning: some View {
        let need = HRVReadiness.minNights
        let have = min(readiness.validNights, need)
        let left = need - have
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Learning your normal")
                    .font(NoopHTMLFont.outfit(NoopType.title3)).tracking(-0.4)
                    .foregroundStyle(NoopHTMLColor.ink)
                Text("It takes two weeks of nights to know what normal is for you. Until then, there is no reading.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 4) {
                ForEach(0..<need, id: \.self) { i in
                    Capsule().fill(i < have ? accent.fill : NoopHTMLColor.border)
                        .frame(height: 6)
                }
            }
            .accessibilityHidden(true)
            Text(left == 1 ? String(localized: "\(have) of \(need) nights · ready after tonight") : String(localized: "\(have) of \(need) nights · ready in \(left) nights"))
                .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.copy)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Words and tones

    static func tier(_ n: NoopHRVReadiness.Night) -> ReadinessTier {
        n.baseline > n.high ? .primed : n.baseline >= n.low ? .normal : .suppressed
    }

    static func headline(_ t: ReadinessTier) -> String {
        switch t {
        case .primed: "Above your normal"
        case .normal: "Within your normal"
        case .suppressed: "Below your normal"
        }
    }

    static func advice(_ t: ReadinessTier) -> String {
        switch t {
        case .primed: "Your body is absorbing training well. A good day to go hard."
        case .normal: "Nothing out of the ordinary. Train as planned."
        case .suppressed: "Your body is still recovering. Keep it easy until this comes back up."
        }
    }

    /// Only what sits outside the band takes a colour.
    static func tone(_ t: ReadinessTier) -> Color {
        switch t {
        case .primed: NoopHTMLColor.green
        case .normal: NoopHTMLColor.ink
        case .suppressed: NoopHTMLColor.warm
        }
    }

    static func ms(_ v: Double) -> String { String(Int(v.rounded())) }
}
#endif
