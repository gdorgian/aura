#if os(iOS)
import SwiftUI
import Charts
import UIKit
import StrandAnalytics
import WhoopStore

struct NoopInstrumentCompareScreen: View {
    var navigation: NoopNavigation
    @Binding var range: NoopInstrumentRange
    let data: NoopInstrumentData
    @Environment(\.noopAccent) private var accent
    @Environment(Repository.self) private var repo
    @State private var questions: [NoopInsightQuestion] = []
    /// The question whose answer is open, by habit.
    @State private var opened: String?
    /// With nothing found yet: the habit closest to a first sign and the days it still needs.
    @State private var waiting: String?

    private var model: NoopInstrumentComparisonModel {
        data.comparison(
            firstKey: navigation.instrumentCompareAKey,
            secondKey: navigation.instrumentCompareBKey,
            shift: navigation.instrumentCompareShift,
            range: range
        )
    }

    var body: some View {
        // A split window (the iPhone Duo open): cut once, where the two sides come out most even. One spacing for
        // the spread; the header's and the line's own gaps are made up with padding.
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: NoopSpace.l) {
                NoopInstrumentBackHeader(label: "Trends") {
                    navigation.back(or: .trends)
                }
                .padding(.bottom, -NoopSpace.l)

                VStack(alignment: .leading, spacing: 6) {
                    // The header above already names the page; this keeps only what the shift control does.
                    Text(data.isPrototype
                         ? "Two signals over the same days, each on its own scale. The shift control asks whether one of them arrives a day late."
                         : "Two signals over the same days, each on its own scale. The shift control compares readings on the same day and up to two days apart.")
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, 14 - NoopSpace.l)

                HStack(spacing: 8) {
                    NoopInstrumentCompareSlotButton(tag: "A", signal: model.first, color: NoopCompareColors.a) {
                        navigation.show(.instrumentSignalPickerA)
                    }
                    NoopInstrumentCompareSlotButton(tag: "B", signal: model.second, color: NoopCompareColors.b) {
                        navigation.show(.instrumentSignalPickerB)
                    }
                }
                // Both slots as tall as the taller one, when a long name takes a second line.
                .fixedSize(horizontal: false, vertical: true)

                NoopInstrumentRangeControl(
                    range: $range,
                    worn: model.worn,
                    availableDays: data.historyCount
                )

                movesCard

                comparisonChartCard
                comparisonFitCard
                comparisonShiftCard

                Text("Two lines that move together is not one causing the other. The fit is only drawn when it clears the bar, and it is left off when it does not.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .lineSpacing(3.9)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        }
    }

    /// Questions worth asking about your own days, from the insights engine's report (the same one Svea and the
    /// measure sheets read). A tap opens the answer in Aura's own numbers, so it works with Svea off; with her on,
    /// a question her data grants allow can go on to her.
    @ViewBuilder private var movesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("QUESTIONS WORTH ASKING").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.3)
                .foregroundStyle(NoopHTMLColor.copy)
            if questions.isEmpty {
                Text(waiting ?? String(localized: "Log habits like caffeine, a late meal or water, and once there are 10 days with and 10 without, this shows what lines up with your numbers."))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(questions) { q in questionRow(q) }
            if !questions.isEmpty {
                Text("From your own days. A link, not proof of cause.")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
            }
        }
        .modifier(NoopMetricSection(flat: true))
        .task(id: repo.refreshSeq) {
            let report = await repo.personalInsights()
            let grants = Set(SveaDataGrants.load().allowed.map(\.rawValue))
            questions = InsightQuestions.pick(report).map { NoopInsightQuestion($0, grants: grants) }
            waiting = report.progress.first.map(Self.waitingLine)
        }
    }

    private func questionRow(_ q: NoopInsightQuestion) -> some View {
        let open = opened == q.id
        let color = q.good ? NoopHTMLColor.green : NoopHTMLColor.blush
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                noopWithAnimation(NoopMotion.swap) { opened = open ? nil : q.id }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(q.question).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(NoopHTMLColor.chevronDim)
                        .rotationEffect(.degrees(open ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityValue(open ? Text("Open") : Text("Closed"))
            if open {
                HStack(alignment: .top, spacing: 12) {
                    Text(q.figure).font(NoopHTMLFont.outfit(NoopType.body, weight: .medium)).monospacedDigit().foregroundStyle(color)
                        .frame(width: 64, alignment: .leading)
                    Text(q.answer).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .transition(.opacity)
                if NoopAISwitches.companionOn, let ask = q.sveaQuestion {
                    NoopActionButton(title: "Ask Svea about this", systemImage: "bubble.left.and.text.bubble.right",
                                     variant: .secondary, size: .small) {
                        NotificationCenter.default.post(name: .noopAskSvea, object: ask,
                                                        userInfo: ["origin": String(localized: "Compare signals")])
                    }
                    .transition(.opacity)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.03)))
    }

    /// "Coffee needs 7 more days without for a first sign." Names the side that is short.
    static func waitingLine(_ p: InsightProgress) -> String {
        let name = p.input.noopLocalized
        switch (p.needWith, p.needWithout) {
        // One key for one day, as `WearDays` does: "1 more day", never "1 more days".
        case (0, let without):
            return without == 1 ? String(localized: "\(name) needs 1 more day without for a first sign.")
                : String(localized: "\(name) needs \(without) more days without for a first sign.")
        case (let with, 0):
            return with == 1 ? String(localized: "\(name) needs 1 more day with for a first sign.")
                : String(localized: "\(name) needs \(with) more days with for a first sign.")
        case (let with, let without):
            return with == 1 ? String(localized: "\(name) needs 1 more day with and \(without) without for a first sign.")
                : String(localized: "\(name) needs \(with) more days with and \(without) without for a first sign.")
        }
    }

    private var comparisonChartCard: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            if let headline = model.headline {
                Text(headline.noopLocalized)
                    .font(NoopHTMLFont.outfit(NoopType.body + 2, weight: .light))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            NoopCompareChart(model: model)
            HStack(spacing: 16) {
                comparisonLegend(color: NoopCompareColors.a, label: model.first.name, scale: "left scale")
                comparisonLegend(color: NoopCompareColors.b, label: model.secondLegend, scale: "right scale")
            }
            Text("Lines are 7-day averages; dots are single days. Press and drag to read any day.")
                .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
        }
        .modifier(NoopMetricSection(flat: true))
    }

    private func comparisonLegend(color: Color, label: String, scale: String) -> some View {
        HStack(spacing: 7) {
            Capsule().fill(color).frame(width: 16, height: 4)
            VStack(alignment: .leading, spacing: 0) {
                Text(label.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Text(scale.noopLocalized).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
            }
        }
    }

    private var comparisonFitCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(model.clears ? "The fit" : "No fit drawn")
                    .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                Text("\(model.fitCount) nights with both")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .monospacedDigit()
            }
            Text(model.fitCoefficient.noopLocalized)
                .font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium))
                .tracking(-0.6)
                .monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink)
            Text(String(localized: "Each signal uses its own value scale; line height compares patterns, not equal units.") + " " + model.fitRead)
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .modifier(NoopMetricSection(flat: true))
    }

    private var comparisonShiftCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Shift by a day")
                    .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                Text(model.bestLabel.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
            }

            HStack(spacing: 5) {
                ForEach(model.shifts) { option in
                    Button {
                        noopWithAnimation(NoopMotion.swap) {
                            navigation.instrumentCompareShift = option.lag
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Text(option.label.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(option.selected ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Text(option.coefficient.noopLocalized)
                                .font(NoopHTMLFont.outfit(NoopType.body))
                                .monospacedDigit()
                                .foregroundStyle(option.selected ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(option.selected ? accent.fill.opacity(0.20) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).stroke(option.selected ? accent.fill.opacity(0.45) : Color.white.opacity(0.06), lineWidth: 0.5))
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                }
            }

            Text(model.shiftRead.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .modifier(NoopMetricSection(flat: true))
    }
}

struct NoopInstrumentCompareSlotButton: View {
    let tag: String
    let signal: NoopInstrumentSignal
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(tag.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(Color(hex: 0x0B0E1A))
                    .frame(width: 22, height: 22)
                    .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(signal.name.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        // Two lines for a long name, which one line cut ("Сдвиг времени отхо…", Duo review 17 Dec 2026).
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                    Text((signal.behavior ? "days a week" : signal.unit).noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, NoopSpace.xs)
            .frame(maxWidth: .infinity, minHeight: 60, maxHeight: .infinity)
            .noopPageCard(NoopRadius.card)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

/// The two signals' own colours: lavender and aqua, distinct from the page's accent and from each other.
enum NoopCompareColors {
    static let a = Color(hex: 0x9AA7E0)
    static let b = Color(hex: 0x3CD7C9)
}

/// Two signals on the shared chart: each as a 7-day average line over faint daily dots, A on its own scale
/// at the left and B mapped onto the same height with its own scale at the right, scrub reading both.
struct NoopCompareChart: View {
    let model: NoopInstrumentComparisonModel
    @State private var reveal: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Point: Identifiable {
        let date: Date, series: String, value: Double, shown: Double
        var id: String { series + date.description }
    }

    /// Trailing 7-day mean, nil with fewer than 3 readings in the window.
    private static func rolling(_ values: [Double?]) -> [Double?] {
        values.indices.map { i in
            let w = values[max(0, i - 6)...i].compactMap { $0 }
            return w.count >= 3 ? w.reduce(0, +) / Double(w.count) : nil
        }
    }

    private func spoken(_ signal: NoopInstrumentSignal, _ values: [Double?]) -> some View {
        Rectangle().noopChartVoice(signal.name) {
            NoopChartVoice(title: signal.name, dated: zip(model.days, values).compactMap { d, v in v.map { (d, $0) } }) {
                model.format(signal, $0)
            }
        }
    }

    var body: some View {
        let days = model.days
        let a = model.firstValues, b = model.secondValues
        let aVals = a.compactMap { $0 }, bVals = b.compactMap { $0 }
        if days.count == a.count, days.count == b.count, aVals.count >= 2, bVals.count >= 2,
           let aLo0 = aVals.min(), let aHi0 = aVals.max(), let bLo = bVals.min(), let bHi = bVals.max() {
            let pad = max((aHi0 - aLo0) * 0.12, 1e-6)
            let aLo = aLo0 - pad, aHi = aHi0 + pad
            let bSpan = max(bHi - bLo, 1e-6)
            // B mapped into A's range so both share the plot; its own labels sit on the right.
            let toA = { (v: Double) in aLo0 + (v - bLo) / bSpan * (aHi0 - aLo0 == 0 ? 1 : aHi0 - aLo0) }
            let fromA = { (v: Double) in bLo + (v - aLo0) / (aHi0 - aLo0 == 0 ? 1 : aHi0 - aLo0) * bSpan }
            let ra = Self.rolling(a), rb = Self.rolling(b)
            let ticks = NoopChartAxis.yValues(aLo...aHi, count: 3)
            NoopChartZoomReader { zoom in Chart {
                ForEach(days.indices, id: \.self) { i in
                    if let v = a[i] {
                        PointMark(x: .value("Day", days[i]), y: .value("A", v))
                            .symbolSize(14).foregroundStyle(NoopCompareColors.a.opacity(0.28))
                    }
                    if let v = b[i] {
                        PointMark(x: .value("Day", days[i]), y: .value("B", toA(v)))
                            .symbolSize(14).foregroundStyle(NoopCompareColors.b.opacity(0.28))
                    }
                }
                ForEach(days.indices, id: \.self) { i in
                    if let v = ra[i] {
                        AreaMark(x: .value("Day", days[i]), yStart: .value("Base", aLo), yEnd: .value("A", v), series: .value("S", "A area"))
                            .foregroundStyle(LinearGradient(colors: [NoopCompareColors.a.opacity(0.22), NoopCompareColors.a.opacity(0)],
                                                            startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Day", days[i]), y: .value("A", v), series: .value("S", "A"))
                            .foregroundStyle(NoopCompareColors.a)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.monotone)
                    }
                    if let v = rb[i] {
                        LineMark(x: .value("Day", days[i]), y: .value("B", toA(v)), series: .value("S", "B"))
                            .foregroundStyle(NoopCompareColors.b)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.monotone)
                    }
                }
            }
            .chartYScale(domain: aLo...aHi)
            .chartYAxis {
                AxisMarks(position: .leading, values: ticks) { v in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.05))
                    AxisValueLabel { if let d = v.as(Double.self) { Text(model.format(model.first, d)) } }
                        .font(NoopHTMLFont.sans(NoopType.eyebrow))
                        .foregroundStyle(zoom > 1.001 ? Color.clear : NoopCompareColors.a.opacity(0.85))
                }
                AxisMarks(position: .trailing, values: ticks) { v in
                    AxisValueLabel { if let d = v.as(Double.self) { Text(model.format(model.second, fromA(d))) } }
                        .font(NoopHTMLFont.sans(NoopType.eyebrow))
                        .foregroundStyle(zoom > 1.001 ? Color.clear : NoopCompareColors.b.opacity(0.85))
                }
            }
            .chartOverlay { proxy in
                NoopPinnedYAxisLabels(proxy: proxy, values: ticks, tint: NoopCompareColors.a.opacity(0.85), leading: true) {
                    model.format(model.first, $0)
                }
                NoopPinnedYAxisLabels(proxy: proxy, values: ticks, tint: NoopCompareColors.b.opacity(0.85)) {
                    model.format(model.second, fromA($0))
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                        .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                }
            }
            .frame(height: 240)
            .mask(alignment: .leading) { GeometryReader { g in Rectangle().frame(width: g.size.width * reveal) } }
            .noopChart(x: Date.self, snap: days, zoom: false) { date in
                guard let i = days.indices.min(by: { abs(days[$0].timeIntervalSince(date)) < abs(days[$1].timeIntervalSince(date)) }) else { return nil }
                let av = a[i].map { model.format(model.first, $0) } ?? "\u{2014}"
                let bv = b[i].map { model.format(model.second, $0) } ?? "\u{2014}"
                return NoopChartReadout(value: a[i] == nil && b[i] == nil ? String(localized: "No data") : "\(av) \u{00B7} \(bv)",
                                        detail: "\(days[i].formatted(.dateTime.day().month(.abbreviated))) \u{00B7} \(model.first.name) \u{00B7} \(model.second.name)",
                                        y: a[i], tint: NoopCompareColors.a)
            }
            }
            .noopChartZoom()
            .onAppear {
                if reduceMotion { reveal = 1 } else { withAnimation(.easeOut(duration: 1.0).delay(0.15)) { reveal = 1 } }
            }
            // Two signals on two scales: each is an element with its own audio graph, left and right.
            .accessibilityElement(children: .ignore)
            .accessibilityChildren {
                HStack(spacing: 0) {
                    spoken(model.first, a)
                    spoken(model.second, b)
                }
            }
        } else {
            Text("The two lines appear here once both have at least two readings in this period.")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .frame(maxWidth: .infinity, minHeight: 160)
        }
    }
}

enum NoopInstrumentSignalSlot {
    case first
    case second
}

struct NoopInstrumentSignalPickerSheet: View {
    var navigation: NoopNavigation
    let slot: NoopInstrumentSignalSlot
    @Environment(\.noopWindow) private var window

    @AppStorage("noop.schedule.kind") private var scheduleKind = "mostly-nights"
    private var data: NoopInstrumentData {
        NoopInstrumentData.prototype.adjustedForSchedule(
            isNightWorker: NoopScheduleInference.isNightWorker(kind: scheduleKind)
        )
    }
    private var selectedKey: String {
        slot == .first ? navigation.instrumentCompareAKey : navigation.instrumentCompareBKey
    }

    var body: some View {
        GeometryReader { proxy in
            // On a wide window the sheet keeps a reading width: after the fold where the window splits.
            let column = window.readingColumn(in: proxy)
            let viewportWidth = column.width
            ZStack(alignment: .bottom) {
                NoopBackdropBlur(style: .regular, intensity: 0.18)
                Color(hex: 0x040605, alpha: 0.66)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: navigation.dismissOverlay)

                VStack(spacing: 0) {
                    VStack(spacing: 11) {
                        NoopSheetGrabber()

                        HStack(alignment: .bottom, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(slot == .first ? "First signal" : "Second signal")
                                    .font(NoopHTMLFont.sheetTitle)
                                    .tracking(-0.525)
                                    .foregroundStyle(NoopHTMLColor.ink)
                                Text("Any signal Aura keeps, including the things you log")
                                    .font(NoopHTMLFont.sans(11.5))
                                    .foregroundStyle(NoopQuietInk())
                            }
                            Spacer(minLength: 0)
                            Button(action: navigation.dismissOverlay) {
                                NoopCanonicalGlyph(name: .x, size: 14, color: NoopHTMLColor.inkSoft)
                                    .frame(width: 32, height: 32)
                                    .background(Color.white.opacity(0.07), in: Circle())
                            }
                            .buttonStyle(NoopHTMLPressStyle())
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 10)

                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(data.signals.enumerated()), id: \.element.id) { index, signal in
                                if index > 0 {
                                    Divider().overlay(Color.white.opacity(0.055)).frame(height: 0.5)
                                }
                                Button {
                                    if slot == .first {
                                        navigation.instrumentCompareAKey = signal.key
                                    } else {
                                        navigation.instrumentCompareBKey = signal.key
                                    }
                                    navigation.dismissOverlay()
                                } label: {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(signal.name.noopLocalized)
                                                .font(NoopHTMLFont.sans(13.5, weight: signal.key == selectedKey ? .semibold : .regular))
                                                .foregroundStyle(signal.key == selectedKey ? Color(hex: 0xC6CEE8) : NoopHTMLColor.ink)
                                            Text(signal.group == .logged ? "what you log" : "\(signal.group.rawValue.lowercased()) · \(signal.unit.noopLocalized)")
                                                .font(NoopHTMLFont.sans(10.5))
                                                .foregroundStyle(NoopQuietInk())
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                        if signal.key == selectedKey {
                                            Circle()
                                                .fill(NoopHTMLColor.night)
                                                .frame(width: 9, height: 9)
                                                .shadow(color: NoopHTMLColor.night.opacity(0.6), radius: 5)
                                        } else {
                                            Circle()
                                                .stroke(Color.white.opacity(0.16), lineWidth: 1.2)
                                                .frame(width: 9, height: 9)
                                        }
                                    }
                                    .frame(minHeight: 54)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(NoopHTMLPressStyle())
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.bottom, 28)
                    }
                    .scrollIndicators(.hidden)
                }
                .frame(width: viewportWidth)
                .frame(maxHeight: proxy.size.height * 0.76)
                .background(NoopThemeFill(), in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28))
                .overlay(alignment: .top) {
                    UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28)
                        .stroke(NoopHTMLColor.borderStrong, lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.6), radius: 22, y: -14)
                .noopDragToDismiss(navigation.dismissOverlay)
                .offset(x: column.shift)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// One question with its answer, worded once when the report loads.
struct NoopInsightQuestion: Identifiable, Equatable {
    let id: String
    let question: String
    /// "−12 min": the change, in the outcome's unit.
    let figure: String
    let answer: String
    let good: Bool
    /// The question for Svea, only when her data grants cover the habit and the outcome.
    let sveaQuestion: String?

    @MainActor init(_ subject: InsightQuestions.Subject, grants: Set<String>) {
        let input = subject.input.noopLocalized
        switch subject {
        case .finding(let f):
            let outcome = Self.outcomePhrase(f.outcome)
            id = f.input
            question = String(localized: "\(input): how does it affect \(outcome)?", comment: "A habit, then: my Charge")
            figure = (f.delta < 0 ? "−" : "+") + PersonalInsight.format(abs(f.delta), unit: f.unit)
            answer = f.outcome.noopLocalized + " · " + NoopMetricSheet.patternLine(f)
            good = f.isGood
            sveaQuestion = Set(f.tags).isSubset(of: grants) ? question : nil
        case .slope(let s):
            let outcome = Self.outcomePhrase(s.outcome)
            let size = PersonalInsight.format(abs(s.change), unit: s.unit)
            let change = s.change < 0 ? String(localized: "\(size) lower") : String(localized: "\(size) higher")
            id = s.input
            switch s.kind {
            case .dose:
                let amount = s.step == s.step.rounded() ? "\(Int(s.step))" : "\(s.step)"
                let step = s.stepUnit.isEmpty ? amount : amount + " " + s.stepUnit.noopLocalized
                question = String(localized: "\(input): does more of it affect \(outcome)?", comment: "A habit, then: my Charge")
                answer = String(localized: "\(s.outcome.noopLocalized) · \(change) the next morning for each \(step) more · over \(s.days) days")
            case .timing:
                question = String(localized: "\(input): does its time before bed affect \(outcome)?", comment: "A habit, then: my Charge")
                answer = String(localized: "\(s.outcome.noopLocalized) · \(change) the next morning for each hour earlier before bed · over \(s.days) days")
            }
            figure = (s.change < 0 ? "−" : "+") + PersonalInsight.format(abs(s.change), unit: s.unit)
            good = s.isGood
            sveaQuestion = Set(s.tags).isSubset(of: grants) ? question : nil
        }
    }

    /// "my Charge" for an outcome the insights engine names (`PersonalInsightsStore.Outcome`).
    private static func outcomePhrase(_ outcome: String) -> String {
        switch PersonalInsightsStore.Outcome(rawValue: outcome) {
        case .charge: String(localized: "my Charge")
        case .hrv: String(localized: "my HRV")
        case .restingPulse: String(localized: "my resting pulse")
        case .deep: String(localized: "my deep sleep")
        case .rem: String(localized: "my REM sleep")
        case .total: String(localized: "how long I sleep")
        case nil: outcome.noopLocalized
        }
    }
}
#endif
