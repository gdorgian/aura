import SwiftUI
import WhoopStore

// MARK: - Food quality, the card
//
// A 270° dial sweeps to the day's score while the number rolls up to it; one tap lands when it settles.
// Under it, what moved the score most: bars grow from a centre line, green to the right for groups eaten,
// red to the left for limits crossed, one after another. Locked until enough is logged, with how much is
// left. Reduce Motion: everything appears at its value, no sweep or roll.

struct NoopFoodScoreCard: View {
    let quality: FoodQuality
    var open: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0
    @State private var barsIn = false
    /// Flips when the sweep has landed, so the tap comes with the landing, not the start.
    @State private var landed = 0

    private var top: [FoodQuality.Contribution] {
        quality.contributions.filter { abs($0.points) >= 0.5 }.sorted { abs($0.points) > abs($1.points) }.prefix(4).map { $0 }
    }

    var body: some View {
        Button(action: open) {
            HStack(alignment: .center, spacing: NoopSpace.l) {
                dial.frame(width: 118, height: 118)
                VStack(alignment: .leading, spacing: NoopSpace.xs) {
                    NoopSectionLabel("Food quality")
                    if quality.score == nil {
                        Text(String(localized: "Log \(Int(quality.toUnlock.rounded()).formatted()) kcal more to see today's score"))
                            .noopCardFont(.sans(NoopType.footnote))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if top.isEmpty {
                        Text("Nothing has moved it yet. Vegetables, fruit, whole grains and fish lift it.".noopLocalized)
                            .noopCardFont(.sans(NoopType.footnote))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        ForEach(Array(top.enumerated()), id: \.element.id) { i, c in
                            contributionRow(c, index: i)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(NoopSpace.cardPadding)
            .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(quality.score.map { String(localized: "Food quality \($0), \(bandWord)") } ?? String(localized: "Food quality, locked"))
        .accessibilityHint("Shows how it is worked out")
        .sensoryFeedback(.impact(weight: .light), trigger: landed)
        .onAppear { settle() }
        .onChange(of: quality.score) { settle() }
    }

    private var bandWord: String {
        switch quality.band {
        case .low: String(localized: "low")
        case .fair: String(localized: "fair")
        case .optimal: String(localized: "optimal")
        case nil: ""
        }
    }

    private var bandTint: Color {
        switch quality.band {
        case .low: NoopHTMLColor.red
        case .fair: NoopHTMLColor.warm
        case .optimal: NoopHTMLColor.green
        case nil: NoopHTMLColor.muted
        }
    }

    private func settle() {
        let target = Double(quality.score ?? 0)
        if reduceMotion {
            shown = target
            barsIn = true
            return
        }
        shown = 0
        barsIn = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            withAnimation(.smooth(duration: 0.8)) { shown = target }
            withAnimation(.spring(duration: 0.6, bounce: 0.15).delay(0.35)) { barsIn = true }
            guard target > 0 else { return }
            try? await Task.sleep(for: .milliseconds(750))
            landed += 1
        }
    }

    // MARK: Dial

    private static let sweep = 0.75   // 270°

    private var dial: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: Self.sweep)
                .stroke(Color.white.opacity(0.07), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: Self.sweep * shown / 100)
                .stroke(AngularGradient(colors: [NoopHTMLColor.red, NoopHTMLColor.warm, NoopHTMLColor.green],
                                        center: .center, startAngle: .degrees(0), endAngle: .degrees(270)),
                        style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(135))
            VStack(spacing: 0) {
                if quality.score == nil {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.noopCardFaint)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                } else {
                    Text("\(Int(shown.rounded()))")
                        .noopCardFont(.outfit(NoopType.title1, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: shown))
                    Text(bandWord.capitalized)
                        .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(bandTint)
                }
            }
            .offset(y: 4)
        }
        .noopAnimation(NoopMotion.reveal, value: quality.score == nil)
    }

    // MARK: What moved it

    private func contributionRow(_ c: FoodQuality.Contribution, index: Int) -> some View {
        HStack(spacing: NoopSpace.xs) {
            Text(c.group.name.noopLocalized)
                .noopCardFont(.sans(NoopType.caption, weight: .medium))
                .foregroundStyle(NoopHTMLColor.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: 96, alignment: .leading)
            GeometryReader { geo in
                let half = geo.size.width / 2
                let len = half * min(1, abs(c.points) / 10) * (barsIn ? 1 : 0)
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1).offset(x: half)
                    Capsule().fill(c.points >= 0 ? NoopHTMLColor.green : NoopHTMLColor.red)
                        .frame(width: max(0, len), height: 6)
                        .offset(x: c.points >= 0 ? half : half - len)
                }
                .frame(maxHeight: .infinity)
                .animation(reduceMotion ? nil : .spring(duration: 0.55, bounce: 0.15).delay(Double(index) * 0.06), value: barsIn)
            }
            .frame(height: 14)
            Text((c.points >= 0 ? "+" : "−") + abs(c.points).formatted(.number.precision(.fractionLength(0))))
                .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(NoopNeonInk(c.points >= 0 ? NoopHTMLColor.green : NoopHTMLColor.red))
                .monospacedDigit()
                .frame(width: 28, alignment: .trailing)
        }
    }
}

// MARK: - How it works

struct NoopFoodScoreSheet: View {
    let quality: FoodQuality
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                NoopFoodScoreCard(quality: quality).allowsHitTesting(false).noopSheetEntrance(0)
                steps.noopSheetEntrance(1)
                groups("Eat more of", quality.contributions.filter { !$0.group.isLimit }).noopSheetEntrance(2)
                groups("Keep these down", quality.contributions.filter { $0.group.isLimit }).noopSheetEntrance(3)
                Text("Based on the Alternate Healthy Eating Index (Chiuve et al., 2012). Foods are grouped by their name; a food without a weight counts as one usual portion. Not medical advice; if eating is hard for you, talk to someone you trust or a professional.".noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: "Food quality", subtitle: "How today's score is worked out") { dismiss() } }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            step(1, "It unlocks once enough of the day is logged, so one snack can't decide it.")
            step(2, "Six groups earn up to +10 each as you eat them; five limits cost up to −10 once crossed.")
            step(3, "Eating close to your calorie goal adds up to +20.")
            step(4, "Above 67 is optimal, 34 to 67 fair, under 34 low. It starts again tomorrow.")
        }
        .padding(NoopSpace.cardPadding)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
            Text("\(n)")
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .bold))
                .foregroundStyle(NoopHTMLColor.canvas)
                .frame(width: 20, height: 20)
                .background(NoopHTMLColor.inkSoft, in: Circle())
            Text(text.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func groups(_ title: String, _ list: [FoodQuality.Contribution]) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel(title)
            VStack(spacing: 0) {
                ForEach(list) { c in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(c.group.name.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Spacer()
                            Text((c.points > 0 ? "+" : c.points < 0 ? "−" : "") + abs(c.points).formatted(.number.precision(.fractionLength(0))))
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(c.points > 0 ? NoopHTMLColor.green : c.points < 0 ? NoopHTMLColor.red : NoopHTMLColor.muted)
                                .monospacedDigit()
                        }
                        Text(c.group.rule.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                        if !c.foods.isEmpty {
                            Text("Today: " + c.foods.joined(separator: ", "))
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopQuietInk())
                                .lineLimit(2)
                        }
                    }
                    .padding(.vertical, NoopSpace.xs)
                    .padding(.horizontal, NoopSpace.cardPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        }
    }
}
