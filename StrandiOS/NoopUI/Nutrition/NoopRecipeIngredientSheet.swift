import SwiftUI
import WhoopStore

// MARK: - One ingredient of a recipe (14 Nov 2026)
//
// The food's picture and name, its facts
// as three columns beside a calorie ring, the amount (tap to type it in any unit; − and + step it), then Remove,
// Customize (correct its numbers) and Save.

struct NoopRecipeIngredientSheet: View {
    let ingredient: RecipeIngredient
    /// The changed ingredient, or nil when it was removed.
    var onDone: (RecipeIngredient?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var count: Double = 1
    /// The unit the amount was typed in, when it is a weight or a volume ("50 g").
    @State private var unit: NoopAmountUnit?
    /// The whole amount's numbers as typed; empty follows the amount.
    @State private var typed: [Nutrient: String] = [:]
    @State private var customizing = false
    @State private var choosingAmount = false
    @FocusState private var focus: Nutrient?

    private static let edited: [Nutrient] = [.energy, .protein, .carbs, .fat]

    /// One of the ingredient's servings, with its weight when known: what the amount units are measured from.
    private var units: [NoopAmountUnit] {
        let per = ingredient.grams.map { $0 / max(ingredient.count ?? 1, 0.000001) }
        let label = ingredient.serving ?? (ingredient.count == nil ? ingredient.amount : String(localized: "1 serving"))
        return NoopAmountUnit.units(for: [FoodServing(label: label, grams: per)])
    }

    /// The ingredient at the chosen amount, with any typed numbers over it.
    private var current: RecipeIngredient {
        var out = Recipe.scaled(ingredient, to: count)
        if let unit, !unit.isServing { out.amount = "\(NoopAmountUnit.text(count / unit.perUnit)) \(unit.label)" }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        out.name = trimmed.isEmpty ? ingredient.name : trimmed
        for n in Self.edited {
            if let s = typed[n], let v = Double(s.replacingOccurrences(of: ",", with: ".")) { out.nutrients[n] = v }
        }
        return out
    }

    private var step: Double { count < 1 || (ingredient.count ?? 1) < 1 ? 0.25 : 0.5 }

    /// One press of − or +: 10 g or 10 ml in those units, half of a bigger unit, else half a serving.
    private var stepSize: Double {
        guard let unit else { return step }
        return (["g", "ml"].contains(unit.label) ? 10 : 0.5) * unit.perUnit
    }

    var body: some View {
        let n = current.nutrients
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                header
                facts(n)
                amountRow
                if customizing { numbers(n).transition(.opacity.combined(with: .move(edge: .top))) }
                HStack(spacing: NoopSpace.s) {
                    NoopActionButton(title: "Remove", variant: .destructive, size: .medium) { onDone(nil); dismiss() }
                    NoopActionButton(title: customizing ? "Done editing" : "Customize", variant: .secondary, size: .medium) {
                        withAnimation(NoopMotion.reveal) { customizing.toggle() }
                    }
                }
                NoopActionButton(title: "Save", enabled: count > 0) { onDone(current); dismiss() }
                    .noopPageAccent(NoopAccent.aqua)
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneToolbar($focus)
        .noopSheetHeader { NoopSheetHeader(title: "Edit ingredient", closeLabel: "Cancel") { dismiss() } }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
        .sheet(isPresented: $choosingAmount) {
            NoopAmountPanel(title: String(localized: "Amount"), units: units, start: count, startUnit: unit) { ref, u in
                withAnimation(NoopMotion.quick) {
                    typed = [:]
                    count = ref
                    unit = u.isServing ? nil : u
                }
            }
            .noopSheet([.height(NoopAmountPanel.height)])
        }
        .onAppear {
            count = ingredient.count ?? 1
        }
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: NoopSpace.s) {
            NoopFoodIcon(id: nil, name: current.name, size: 56)
            VStack(alignment: .leading, spacing: 2) {
                TextField("", text: $name, prompt: Text(ingredient.name).foregroundStyle(NoopHTMLColor.ink), axis: .vertical)
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1...2)
                    .accessibilityLabel("Ingredient name")
                Text([ingredient.brand, FoodTrust.of(source: ingredient.source).title].compactMap { $0 }.joined(separator: " · "))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    /// Fat, carbs and protein as columns with their share of the energy, beside a ring with the calories.
    private func facts(_ n: Nutrients) -> some View {
        let kcal = n[.energy] ?? n.energyFromMacros
        let parts: [(Nutrient, Double)] = [(.fat, 9), (.carbs, 4), (.protein, 4)]
        let energyFrom = parts.reduce(0) { $0 + (n[$1.0] ?? 0) * $1.1 }
        return HStack(spacing: NoopSpace.m) {
            ForEach(parts, id: \.0) { m, factor in
                VStack(alignment: .leading, spacing: 3) {
                    Text(NoopMacroTone.name(m)).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                        .foregroundStyle(NoopMacroTone.color(m))
                    Text("\(NoopAmountUnit.text(((n[m] ?? 0) * 10).rounded() / 10)) g")
                        .font(NoopHTMLFont.outfit(NoopType.body, weight: .medium)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink)
                        .contentTransition(.numericText(value: n[m] ?? 0))
                    Text(energyFrom > 0 ? "\(Int(((n[m] ?? 0) * factor / energyFrom * 100).rounded()))%" : "–")
                        .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit().foregroundStyle(NoopHTMLColor.copy)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ZStack {
                NoopMacroSplitRing(nutrients: n)
                VStack(spacing: 0) {
                    Text(kcal.rounded().formatted(.number.precision(.fractionLength(0))))
                        .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink)
                        .contentTransition(.numericText(value: kcal))
                    Text("kcal").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
            .frame(width: 88, height: 88)
        }
        .animation(NoopMotion.quick, value: kcal)
        .padding(NoopSpace.cardPadding)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private var amountRow: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Text("Amount").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            HStack(spacing: NoopSpace.xs) {
                Button { focus = nil; choosingAmount = true } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(current.amount).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                                .foregroundStyle(NoopHTMLColor.ink).lineLimit(1).monospacedDigit()
                            if let g = current.grams, unit?.label != "g" {
                                Text("\(Int(g.rounded())) g").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(NoopHTMLColor.chevronDim)
                    }
                    .padding(.horizontal, NoopSpace.cardPadding)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityHint("Type an amount in grams or servings")
                stepButton("minus", label: "Less") { typed = [:]; count = max(stepSize, count - stepSize) }
                stepButton("plus", label: "More") { typed = [:]; count = min(10_000, count + stepSize) }
            }
            .sensoryFeedback(.selection, trigger: count)
        }
    }

    private func stepButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .bold)).foregroundStyle(NoopHTMLColor.ink)
                .frame(width: 56, height: 56)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(label)
    }

    private func numbers(_ n: Nutrients) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            VStack(spacing: 0) {
                ForEach(Array(Self.edited.enumerated()), id: \.element) { i, nutrient in
                    if i > 0 { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1).padding(.leading, NoopSpace.cardPadding) }
                    HStack {
                        if Nutrient.macros.contains(nutrient) { Circle().fill(NoopMacroTone.color(nutrient)).frame(width: 8, height: 8) }
                        Text(NoopMacroTone.name(nutrient)).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                        Spacer()
                        TextField("", text: Binding(get: { typed[nutrient] ?? n[nutrient].map { NoopAmountUnit.text(($0 * 10).rounded() / 10) } ?? "" },
                                                    set: { typed[nutrient] = $0 }),
                                  prompt: Text("–").foregroundStyle(NoopQuietInk()))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).focused($focus, equals: nutrient)
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                            .frame(width: 90)
                        Text(nutrient == .energy ? "kcal" : "g").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                            .frame(width: 32, alignment: .leading)
                    }
                    .padding(.horizontal, NoopSpace.cardPadding)
                    .frame(minHeight: 52)
                }
            }
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            Text("For this amount. A number you change stays as you typed it.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
        }
    }
}

/// The calories as a ring split by where they come from: fat, carbs, protein, each in its own colour.
struct NoopMacroSplitRing: View {
    let nutrients: Nutrients
    var width: CGFloat = 7

    var body: some View {
        let factors: [(Nutrient, Double)] = [(.fat, 9), (.carbs, 4), (.protein, 4)]
        let parts: [(Nutrient, Double)] = factors.map { m, f in (m, (nutrients[m] ?? 0) * f) }
        let total = max(parts.reduce(0) { $0 + $1.1 }, 0.0001)
        var start = 0.0
        let arcs: [(Nutrient, Double, Double)] = parts.map { p in
            defer { start += p.1 / total }
            return (p.0, start, start + p.1 / total)
        }
        return ZStack {
            Circle().stroke(Color.white.opacity(0.07), lineWidth: width)
            ForEach(arcs, id: \.0) { m, from, to in
                if to - from > 0.004 {
                    Circle().trim(from: from + 0.006, to: max(from + 0.006, to - 0.006))
                        .stroke(NoopMacroTone.color(m), style: StrokeStyle(lineWidth: width, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
        }
        .padding(width / 2)
    }
}
