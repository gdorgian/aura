#if os(iOS)
import SwiftUI
import StrandFitness

/// Fitness › Strength: how the big lifts compare, from the last 90 days. One headline (the lift to bring up, or
/// "in balance"), the lifts as multiples of body weight, and the lifetime total lifted.
struct NoopStrengthBalanceCard: View {
    let reading: StrengthBalance.Reading
    let lifetimeKg: Double

    private var headline: (text: String, ok: Bool) {
        let off = reading.ratios.filter { !$0.isUsual }
        if let worst = off.max(by: { distance($0) < distance($1) }), let lag = worst.lagging {
            return (String(localized: "Bring up your \(lag.title.noopLocalized.lowercased())"), false)
        }
        return reading.ratios.isEmpty ? (String(localized: "Log two big lifts to compare them"), true)
            : (String(localized: "Your big lifts are in balance"), true)
    }

    private func distance(_ r: StrengthBalance.Ratio) -> Double {
        r.value < r.usual.lowerBound ? r.usual.lowerBound - r.value : r.value - r.usual.upperBound
    }

    var body: some View {
        let h = headline
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: 6) {
                Image(systemName: "scalemass.fill").font(.system(size: 11, weight: .bold))
                Text("Strength balance").textCase(String.noopHasCaps ? .uppercase : nil)
                    .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1)
                Spacer()
                NoopChevron()
            }
            .foregroundStyle(NoopHTMLColor.blush)
            if reading.ratios.isEmpty {
                // Nothing to compare yet: quiet, like the other empty cards, with what would fill it.
                Text("No comparison yet").noopCardFont(.title(NoopType.title3)).foregroundStyle(.noopCardFaint)
                Text("Log two of bench, squat, deadlift, overhead press and row with a barbell.")
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(h.text).noopCardFont(.sans(NoopType.title3, weight: .semibold))
                    .foregroundStyle(h.ok ? NoopHTMLColor.green : NoopHTMLColor.warm)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !reading.perBodyweight.isEmpty {
                HStack(spacing: 8) {
                    ForEach(StrengthBalance.Lift.allCases.filter { reading.perBodyweight[$0] != nil }, id: \.self) { lift in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(reading.perBodyweight[lift] ?? 0, format: .number.precision(.fractionLength(1)))×")
                                .noopCardFont(.outfit(NoopType.title3)).monospacedDigit().foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                            Text(Self.short(lift)).noopCardFont(.sans(NoopType.eyebrow, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.copy).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Text("of your body weight, best estimated single").noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(.noopCardFaint)
            }
            if lifetimeKg > 0 {
                Divider().overlay(NoopHTMLColor.border)
                HStack {
                    Text("Lifted in all").noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    Spacer()
                    Text(NoopFitnessFormat.kg(lifetimeKg)).noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                        .monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fitnessCard()
        .accessibilityElement(children: .combine)
    }

    static func short(_ lift: StrengthBalance.Lift) -> String {
        switch lift {
        case .bench: String(localized: "lift.short.bench", defaultValue: "Bench", comment: "Short name of the bench press")
        case .squat: String(localized: "lift.short.squat", defaultValue: "Squat", comment: "Short name of the back squat")
        case .deadlift: String(localized: "lift.short.deadlift", defaultValue: "Deadlift", comment: "Short name of the deadlift")
        case .overheadPress: String(localized: "lift.short.press", defaultValue: "Press", comment: "Short name of the overhead press")
        case .row: String(localized: "lift.short.row", defaultValue: "Row", comment: "Short name of the barbell row")
        }
    }
}

/// The comparisons in full: each pair against its usual range, so the headline can be checked.
struct NoopStrengthBalanceSheet: View {
    let reading: StrengthBalance.Reading
    let lifetimeKg: Double
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                Text("Your best estimated single for each big lift over the last 90 days, compared the way coaches compare them. A lift below its usual share is the one to bring up.")
                    .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                if reading.ratios.isEmpty {
                    Text("Log at least two of bench, squat, deadlift, overhead press and barbell row, with a barbell, to compare them.")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .frame(maxWidth: .infinity, alignment: .leading).fitnessCard()
                }
                ForEach(reading.ratios, id: \.numerator) { ratio in row(ratio) }
                if !reading.best.isEmpty {
                    NoopFitnessPanel(label: "Best estimated singles") {
                        ForEach(StrengthBalance.Lift.allCases.filter { reading.best[$0] != nil }, id: \.self) { lift in
                            HStack {
                                Text(lift.title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                                Spacer()
                                Text(NoopFitnessFormat.kg(reading.best[lift] ?? 0)).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                                    .monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                            }
                            .frame(minHeight: 36)
                        }
                    }
                }
                Text("Usual ranges are coaching rules of thumb, not medical norms. Lifted in all counts every working set you have logged: \(NoopFitnessFormat.kg(lifetimeKg)).")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 28)
        }
        .noopSheetHeader { NoopSheetHeader(title: "Strength balance") { dismiss() } }
        .background(NoopCanvasFill())
    }

    private func row(_ ratio: StrengthBalance.Ratio) -> some View {
        let tint = ratio.isUsual ? NoopHTMLColor.green : NoopHTMLColor.warm
        let lo = 0.4, hi = 1.3
        func x(_ v: Double, _ w: CGFloat) -> CGFloat { CGFloat((min(hi, max(lo, v)) - lo) / (hi - lo)) * w }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(ratio.numerator.title.noopLocalized) to \(ratio.denominator.title.noopLocalized.lowercased())")
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                Text("\(Int((ratio.value * 100).rounded()))%").font(NoopHTMLFont.outfit(NoopType.title3)).monospacedDigit()
                    .foregroundStyle(tint)
            }
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.07)).frame(height: 8)
                    Capsule().fill(NoopHTMLColor.green.opacity(0.3))
                        .frame(width: max(4, x(ratio.usual.upperBound, w) - x(ratio.usual.lowerBound, w)), height: 8)
                        .offset(x: x(ratio.usual.lowerBound, w))
                    Circle().fill(tint).frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(NoopHTMLColor.canvas, lineWidth: 2))
                        .offset(x: x(ratio.value, w) - 7)
                }
            }
            .frame(height: 14)
            Text(ratio.isUsual ? String(localized: "Usual is \(Int(ratio.usual.lowerBound * 100))–\(Int(ratio.usual.upperBound * 100))%. In range.")
                 : String(localized: "Usual is \(Int(ratio.usual.lowerBound * 100))–\(Int(ratio.usual.upperBound * 100))%. Your \((ratio.lagging ?? ratio.numerator).title.noopLocalized.lowercased()) is behind."))
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fitnessCard()
    }
}
#endif
