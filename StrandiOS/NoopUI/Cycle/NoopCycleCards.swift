import SwiftUI
import StrandAnalytics

/// Body in your cycle: each phase's skin temperature, resting heart rate and HRV against your average over the same
/// cycles, today's phase lit. The differences are drawn in the phase's colour, never as good or bad: a warmer luteal
/// night is the cycle working.
struct NoopCycleBodyCard: View {
    let phases: [CycleTracking.PhaseBody]
    let current: CycleTracking.Phase?
    /// Your own luteal rise, which Charge no longer counts against you.
    let lutealShift: Double?
    let hormonal: Bool

    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""

    private var hasAny: Bool { phases.contains { $0.temp != nil || $0.rhr != nil || $0.hrv != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Body in your cycle").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text("Each phase against your average")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
            }
            if hasAny {
                HStack(spacing: 0) {
                    Text(verbatim: "").frame(maxWidth: .infinity, alignment: .leading)
                    header("Skin temp")
                    header("Resting HR")
                    header("HRV")
                }
                ForEach(phases, id: \.phase) { row in
                    HStack(spacing: 0) {
                        HStack(spacing: NoopSpace.xs) {
                            Circle().fill(NoopCycleText.color(row.phase)).frame(width: 8, height: 8)
                            Text(NoopCycleText.phaseShort(row.phase))
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: row.phase == current ? .semibold : .regular))
                                .foregroundStyle(row.phase == current ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        cell(row.temp.map { temperature($0.delta) }, row.phase)
                        cell(row.rhr.map { signed($0.delta, decimals: 0) + " " + String(localized: "bpm") }, row.phase)
                        cell(row.hrv.map { signed($0.delta * 100, decimals: 0) + " %" }, row.phase)
                    }
                    .padding(.vertical, 6)
                    .background(row.phase == current ? NoopCycleText.color(row.phase).opacity(0.10) : .clear,
                                in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                    .accessibilityElement(children: .combine)
                }
                if let lutealShift, !hormonal {
                    Text(String(localized: "Your skin runs about \(temperature(lutealShift)) warmer in the luteal phase. Charge counts only warmth above that, so a normal luteal night isn't read as strain."))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Shows once Aura has your nights across a logged cycle: wear your device to bed and log each period.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
    }

    private func header(_ title: String) -> some View {
        Text(title.noopLocalized)
            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopQuietInk())
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(width: 78, alignment: .trailing)
    }

    private func cell(_ text: String?, _ phase: CycleTracking.Phase) -> some View {
        Text(text ?? "—")
            .font(NoopHTMLFont.outfit(NoopType.footnote)).monospacedDigit()
            .foregroundStyle(text == nil ? NoopHTMLColor.faint : NoopHTMLColor.ink)
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(width: 78, alignment: .trailing)
    }

    private func temperature(_ celsius: Double) -> String {
        let unit = UnitPrefs.resolveTemperature(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: temperatureRaw)
        let value = unit == .fahrenheit ? UnitFormatter.celsiusDeltaToFahrenheit(celsius) : celsius
        return signed(value, decimals: 1) + (unit == .fahrenheit ? " °F" : " °C")
    }

    private func signed(_ value: Double, decimals: Int) -> String {
        let shown = value.formatted(.number.precision(.fractionLength(decimals)).locale(AppLanguage.activeLocale))
        let zero = (0.0).formatted(.number.precision(.fractionLength(decimals)).locale(AppLanguage.activeLocale))
        if shown == zero || shown == "-" + zero { return "±" + zero }
        return value > 0 ? "+" + shown : shown.replacingOccurrences(of: "-", with: "−")
    }
}

/// Your last six cycles: a bar per cycle with its period at the start, then the averages and how much they vary.
struct NoopCycleHistoryCard: View {
    let summary: CycleTracking.Summary

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text("Your last cycles").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            if summary.cycles.isEmpty {
                Text("Your cycles show here once you log a period.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            } else {
                HStack(spacing: NoopSpace.s) {
                    stat("Cycle length", summary.averageCycle.map { days($0) } ?? "—")
                    stat("Period length", summary.averagePeriod.map { days($0) } ?? "—")
                    stat("Varies by", summary.spread.map { String(localized: "\($0) days") } ?? "—")
                }
                if let regular = summary.regular {
                    Text(regular ? String(localized: "Regular: your cycles stay within \(CycleTracking.irregularSpread) days of each other.")
                                 : String(localized: "Irregular: your cycles differ by more than \(CycleTracking.irregularSpread) days, so forecasts pause."))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("How regular your cycles are shows after three.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                }
                let longest = Double(max(35, summary.cycles.compactMap(\.length).max() ?? 0))
                VStack(spacing: NoopSpace.xs) {
                    ForEach(summary.cycles, id: \.start) { cycle in bar(cycle, longest: longest) }
                }
            }
        }
        .padding(NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(NoopHTMLFont.outfit(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func days(_ value: Double) -> String {
        String(localized: "\(Int(value.rounded())) days")
    }

    private func bar(_ cycle: CycleTracking.Cycle, longest: Double) -> some View {
        let start = NoopCycleText.date(cycle.start)
        return HStack(spacing: NoopSpace.s) {
            Text(start.map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? cycle.start)
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .frame(width: 58, alignment: .leading)
            GeometryReader { proxy in
                let w = proxy.size.width
                let length = Double(cycle.length ?? max(1, (start.map { Calendar.current.dateComponents([.day], from: $0, to: Date()).day ?? 0 } ?? 0) + 1))
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(cycle.length == nil ? 0.05 : 0.10))
                        .frame(width: w * min(1, length / longest))
                    Capsule().fill(NoopCycleText.color(.menstrual))
                        .frame(width: w * min(1, Double(cycle.periodLength ?? 1) / longest))
                }
            }
            .frame(height: 10)
            Text(cycle.length.map { String(localized: "\($0) days") } ?? String(localized: "Now"))
                .font(NoopHTMLFont.outfit(NoopType.caption)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                .frame(width: 58, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
