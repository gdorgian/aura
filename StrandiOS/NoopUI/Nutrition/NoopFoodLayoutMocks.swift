#if DEBUG
import SwiftUI
import WhoopStore

// MARK: - Found-food layouts to choose from (10 Nov 2026)
//
// `--noop-food-mock a|b|c` opens one, drawn like the Add food sheet, on one example: 100 g of Nutella on a day with
// 1,200 of 2,188 kcal eaten. The dial is live, so each layout can be felt reacting. Sample data only.

private struct MockDay {
    static let goal = 2188.0, before = 1200.0
    static let per100: [Nutrient: Double] = [.energy: 539, .protein: 6.3, .carbs: 57.5, .fat: 30.9, .addedSugar: 56]
    static let eaten: [Nutrient: Double] = [.protein: 80, .carbs: 132, .fat: 50, .addedSugar: 10]
    static let goals: [Nutrient: Double] = [.protein: 120, .carbs: 263, .fat: 73, .addedSugar: 36]
    static let image = URL(string: "https://images.openfoodfacts.org/images/products/301/762/042/2003/front_en.879.200.jpg")
}

struct NoopFoodLayoutMock: View {
    let option: String
    @State private var servings = 1.0
    @State private var poured = false

    private func amount(_ n: Nutrient) -> Double { (MockDay.per100[n] ?? 0) * servings }
    private var kcal: Double { amount(.energy) }
    private var left: Double { MockDay.goal - MockDay.before - kcal }
    private func over(_ n: Nutrient) -> Bool {
        n != .protein && (MockDay.eaten[n] ?? 0) + amount(n) > (MockDay.goals[n] ?? .infinity)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: NoopSpace.l) {
                    switch option {
                    case "b": optionB
                    case "c": optionC
                    default: optionA
                    }
                }
                .padding(.horizontal, NoopSpace.l)
                .padding(.top, NoopSpace.s)
            }
            .scrollBounceBehavior(.basedOnSize)
            addButton
        }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
    }

    // MARK: Shared

    private var header: some View {
        HStack {
            Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                .frame(width: 44, height: 44).background(Color.white.opacity(0.08), in: Circle())
            Spacer()
            VStack(spacing: 2) {
                Text("Add food").font(NoopHTMLFont.outfit(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text("Option \(option.uppercased()) · Snack").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.top, 62)
        .padding(.bottom, NoopSpace.s)
    }

    private var dial: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("How much").font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                Spacer()
                Text("\(Int((servings * 100).rounded())) g")
                    .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit().contentTransition(.numericText(value: servings))
            }
            NoopAmountDial(servings: $servings, step: 0.05, marks: [(0.15, "15 g · 1 spoon"), (1, "100 g")], maximum: 4)
        }
        .padding(NoopSpace.cardPadding)
        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private var addButton: some View {
        NoopActionButton(title: "Add to today", systemImage: "plus", enabled: !poured) {
            NoopHaptics.play(.save)
            noopWithAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { poured = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { noopWithAnimation(NoopMotion.reveal) { poured = false } }
        }
        .environment(\.noopAccent, NoopAccent.aqua)
        .padding(.horizontal, NoopSpace.l)
        .padding(.bottom, NoopSpace.l)
        .padding(.top, NoopSpace.s)
    }

    private func macroLine(compact: Bool) -> some View {
        HStack(spacing: compact ? 12 : 16) {
            ForEach(Nutrient.macros, id: \.self) { n in
                HStack(spacing: 5) {
                    Circle().fill(over(n) ? NoopHTMLColor.warm : NoopMacroTone.color(n)).frame(width: 7, height: 7)
                    Text("\(NoopFoodMacroUse.grams(amount(n))) g")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(over(n) ? NoopHTMLColor.warm : NoopHTMLColor.inkSoft)
                        .monospacedDigit()
                    if !compact {
                        Text(NoopMacroTone.name(n)).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.faint)
                    }
                }
            }
        }
    }

    private var leftWords: (number: String, unit: String, tint: Color) {
        left >= 0 ? (Int(left.rounded()).formatted(), "kcal left after", NoopHTMLColor.ink)
                  : (Int((-left).rounded()).formatted(), "kcal over after", NoopHTMLColor.warm)
    }

    // MARK: A · Answer first

    @ViewBuilder private var optionA: some View {
        HStack(spacing: NoopSpace.s) {
            NoopPackPicture(url: MockDay.image, fallbackSymbol: "fork.knife").scaleEffect(0.75).frame(width: 58, height: 58)
            VStack(alignment: .leading, spacing: 2) {
                Text("Nutella").font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text("Ferrero · \(Int(kcal.rounded())) kcal").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .monospacedDigit().contentTransition(.numericText(value: kcal))
            }
            Spacer()
        }
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text(left >= 0 ? "Leaves you" : "Takes you")
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(leftWords.number)
                    .font(NoopHTMLFont.outfit(NoopType.display * 0.75, weight: .light))
                    .foregroundStyle(leftWords.tint).monospacedDigit()
                    .contentTransition(.numericText(value: left))
                Text(left >= 0 ? "kcal" : "kcal over")
                    .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
            }
            dayBar
            macroLine(compact: false).padding(.top, 4)
        }
        .padding(NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        dial
    }

    /// The day on one bar: eaten so far, this food in aqua, what is left.
    private var dayBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let w = geo.size.width
                let total = max(MockDay.goal, MockDay.before + kcal)
                HStack(spacing: 2) {
                    Capsule().fill(Color.white.opacity(0.35)).frame(width: w * MockDay.before / total)
                    Capsule().fill(left >= 0 ? NoopHTMLColor.aqua : NoopHTMLColor.warm)
                        .frame(width: max(4, w * kcal / total))
                        .shadow(color: NoopHTMLColor.aqua.opacity(poured ? 0.9 : 0.4), radius: poured ? 10 : 4)
                    Capsule().fill(Color.white.opacity(0.07))
                }
            }
            .frame(height: 10)
            .noopAnimation(NoopMotion.glide, value: kcal)
            HStack {
                Text("Eaten \(Int(MockDay.before).formatted())")
                Spacer()
                Text("This \(Int(kcal.rounded()).formatted())").foregroundStyle(NoopHTMLColor.aqua)
                Spacer()
                Text("Goal \(Int(MockDay.goal).formatted())")
            }
            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.faint).monospacedDigit()
        }
    }

    // MARK: B · The ring is the hero

    @ViewBuilder private var optionB: some View {
        HStack(spacing: NoopSpace.s) {
            NoopPackPicture(url: MockDay.image, fallbackSymbol: "fork.knife").scaleEffect(0.7).frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 2) {
                Text("Nutella").font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text("Ferrero").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            }
            Spacer()
        }
        VStack(spacing: NoopSpace.m) {
            ZStack {
                let start = MockDay.before / MockDay.goal
                let end = min(1, (MockDay.before + kcal) / MockDay.goal)
                Circle().stroke(Color.white.opacity(0.07), lineWidth: 18)
                NoopArc(fraction: start).stroke(Color.white.opacity(0.32), style: StrokeStyle(lineWidth: 18, lineCap: .round))
                Circle().trim(from: start, to: max(start, end))
                    .stroke(left >= 0 ? NoopHTMLColor.aqua : NoopHTMLColor.warm, style: StrokeStyle(lineWidth: 18, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: NoopHTMLColor.aqua.opacity(poured ? 1 : 0.5), radius: poured ? 16 : 8)
                VStack(spacing: 2) {
                    Text(leftWords.number)
                        .font(NoopHTMLFont.outfit(NoopType.display * 0.6, weight: .light))
                        .foregroundStyle(leftWords.tint).monospacedDigit()
                        .contentTransition(.numericText(value: left))
                    Text(leftWords.unit).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
            .frame(width: 210, height: 210)
            .noopAnimation(NoopMotion.glide, value: kcal)
            HStack(spacing: 6) {
                Text("+\(Int(kcal.rounded()).formatted()) kcal").foregroundStyle(NoopHTMLColor.aqua)
                    .monospacedDigit().contentTransition(.numericText(value: kcal))
                Text("·").foregroundStyle(NoopHTMLColor.faint)
                Image("food-addedSugar").resizable().frame(width: 20, height: 20)
                Text("Added sugar −10").foregroundStyle(NoopHTMLColor.warm)
            }
            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
            macroLine(compact: true)
        }
        .padding(.vertical, NoopSpace.l)
        .frame(maxWidth: .infinity)
        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        dial
    }

    // MARK: C · The food is the hero

    @ViewBuilder private var optionC: some View {
        VStack(spacing: NoopSpace.s) {
            NoopPackPicture(url: MockDay.image, fallbackSymbol: "fork.knife").scaleEffect(1.9).frame(width: 150, height: 150)
            Text("Nutella").font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
            Text("Ferrero").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
        }
        .frame(maxWidth: .infinity)
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "sparkle").font(.system(size: 13, weight: .bold)).foregroundStyle(NoopHTMLColor.aqua).padding(.top, 2)
            Text(left >= 0 ? "Leaves you \(Int(left.rounded()).formatted()) kcal today, but goes past your added sugar limit."
                           : "Takes you \(Int((-left).rounded()).formatted()) kcal past today's goal. Half a jar-spoon fits.")
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.numericText(value: left))
        }
        .padding(NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopHTMLColor.aqua.opacity(0.08), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        dial
        HStack {
            Text("\(Int(kcal.rounded()).formatted()) kcal").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink).monospacedDigit().contentTransition(.numericText(value: kcal))
            Spacer()
            macroLine(compact: true)
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .frame(height: 52)
        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }
}
#endif
