import SwiftUI
import WhoopStore

// MARK: - The week, the day's full label, saving a meal

/// Seven days of energy against the goal: a bar a day, the goal as a dotted line, today in full colour.
struct NoopNutritionWeekCard: View {
    let days: [(day: String, kcal: Double)]
    let goal: Double
    let today: String
    let drawn: Bool

    private var top: Double { max(goal * 1.25, days.map(\.kcal).max() ?? 0, 1) }
    private var logged: [(day: String, kcal: Double)] { days.filter { $0.kcal > 0 } }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(alignment: .firstTextBaseline) {
                NoopSectionLabel("This week")
                Spacer()
                if !logged.isEmpty {
                    Text("Average \(Int((logged.reduce(0) { $0 + $1.kcal } / Double(logged.count)).rounded()).formatted()) kcal")
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .monospacedDigit()
                    // The average is of the days with food on them only: say how many (11 Nov 2026).
                    if logged.count < days.count {
                        Text("· \(logged.count) of \(days.count) days")
                            .noopCardFont(.sans(NoopType.caption))
                            .foregroundStyle(.noopCardFaint)
                            .monospacedDigit()
                    }
                }
            }
            GeometryReader { geo in
                let h = geo.size.height
                ZStack(alignment: .bottomLeading) {
                    // The goal, dotted, across the week.
                    Path { p in
                        let y = h - h * goal / top
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: geo.size.width, y: y))
                    }
                    .stroke(NoopHTMLColor.inkSoft.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    HStack(alignment: .bottom, spacing: 8) {
                        ForEach(Array(days.enumerated()), id: \.element.day) { i, d in
                            RoundedRectangle(cornerRadius: NoopRadius.control / 2, style: .continuous)
                                .fill(tint(d))
                                .frame(height: max(4, h * (drawn ? d.kcal / top : 0)))
                                .frame(maxWidth: .infinity)
                                .noopAnimation(NoopMotion.glide.delay(Double(i) * 0.04), value: drawn)
                        }
                    }
                }
            }
            .frame(height: 96)
            HStack(spacing: 8) {
                ForEach(days, id: \.day) { d in
                    Text(Self.weekday(d.day))
                        .noopCardFont(.sans(NoopType.caption, weight: d.day == today ? .semibold : .regular))
                        .foregroundStyle(NoopCardInk(d.day == today ? NoopHTMLColor.ink : NoopHTMLColor.muted))
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(NoopSpace.cardPadding)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(days.map { String(localized: "\(Self.weekday($0.day)) \(Int($0.kcal)) kilocalories") }.joined(separator: ", "))
    }

    /// The calorie looks' rule: aqua while filling, green inside the goal (90–105 %),
    /// amber past it. Today is full strength; other days are quieter. A day with nothing logged is a stub.
    private func tint(_ d: (day: String, kcal: Double)) -> Color {
        guard d.kcal > 0, goal > 0 else { return Color.white.opacity(0.06) }
        let f = d.kcal / goal
        let base = f > 1.05 ? NoopHTMLColor.warm : f >= 0.9 ? NoopHTMLColor.green : NoopHTMLColor.aqua
        return d.day == today ? base : base.opacity(0.45)
    }

    static func weekday(_ key: String) -> String {
        guard let d = NoopCycleDay.date(key) else { return "" }
        return NoopWeekdayText.initial(of: d)
    }
}

/// Everything logged today, as a nutrition-facts label: the core first, then fats, minerals, vitamins.
struct NoopNutritionFactsSheet: View {
    let total: Nutrients
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                ForEach(Nutrient.Group.allCases, id: \.self) { group in
                    let rows = Nutrient.allCases.filter { $0.group == group && total[$0] != nil }
                    if !rows.isEmpty {
                        VStack(alignment: .leading, spacing: NoopSpace.xs) {
                            NoopSectionLabel(title(group))
                            VStack(spacing: 0) {
                                ForEach(rows, id: \.self) { n in
                                    HStack {
                                        Text(label(n).noopLocalized)
                                            .font(NoopHTMLFont.sans(NoopType.footnote))
                                            .foregroundStyle(NoopHTMLColor.ink)
                                        Spacer()
                                        Text("\(value(total[n] ?? 0)) \(NoopMacroTone.unit(n))")
                                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                            .foregroundStyle(NoopHTMLColor.inkSoft)
                                            .monospacedDigit()
                                    }
                                    .padding(.horizontal, NoopSpace.cardPadding)
                                    .frame(minHeight: 40)
                                }
                            }
                            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                        }
                    }
                }
                if total.isEmpty {
                    Text("Nothing logged today yet.".noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                Text("Totals count only what each food's label or source gave. A nutrient a food didn't list is left out, not counted as zero.".noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: "Today's nutrition facts") { dismiss() } }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
    }

    private func title(_ g: Nutrient.Group) -> String { Self.title(g) }

    static func title(_ g: Nutrient.Group) -> String {
        switch g { case .core: String(localized: "Core"); case .fats: String(localized: "Fats"); case .minerals: String(localized: "Minerals"); case .vitamins: String(localized: "Vitamins"); case .other: String(localized: "Other") }
    }

    private func value(_ v: Double) -> String {
        v < 10 ? v.formatted(.number.precision(.fractionLength(0...1))) : Int(v.rounded()).formatted()
    }

    private func label(_ n: Nutrient) -> String { Self.label(n) }

    /// Plain names for the ones `NoopMacroTone` leaves as raw keys. Shared with the food form's full list.
    static func label(_ n: Nutrient) -> String {
        switch n {
        case .transFat: String(localized: "Trans fat")
        case .monoFat: String(localized: "Monounsaturated fat")
        case .polyFat: String(localized: "Polyunsaturated fat")
        case .cholesterol: String(localized: "Cholesterol")
        case .potassium: "Potassium"
        case .calcium: String(localized: "Calcium")
        case .iron: String(localized: "Iron")
        case .magnesium: "Magnesium"
        case .zinc: String(localized: "Zinc")
        case .phosphorus: String(localized: "Phosphorus")
        case .vitaminA: "Vitamin A"
        case .vitaminC: "Vitamin C"
        case .vitaminD: "Vitamin D"
        case .vitaminE: "Vitamin E"
        case .vitaminK: "Vitamin K"
        case .vitaminB6: "Vitamin B6"
        case .vitaminB12: "Vitamin B12"
        case .folate: String(localized: "Folate")
        case .thiamin: "Thiamin (B1)"
        case .riboflavin: "Riboflavin (B2)"
        case .niacin: "Niacin (B3)"
        case .pantothenicAcid: String(localized: "Pantothenic acid (B5)")
        case .biotin: String(localized: "Biotin")
        case .water: "Water"
        default: NoopMacroTone.name(n).noopCapitalizedFirst
        }
    }
}

extension Repository {
    /// Several foods as one: a meal in the library, logged later with one tap. Nutrients are summed; its one
    /// serving is the whole meal.
    func saveMeal(name: String, foods: [FoodLogRow]) async -> FoodItemRow? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !foods.isEmpty else { return nil }
        // The same recipe the recipe builder makes, its foods kept as ingredients so it can be opened and changed.
        let item = Recipe.item(id: "food-meal-" + UUID().uuidString, name: trimmed, ingredients: foods.map(Recipe.ingredient),
                               makes: 1, createdAt: Int(Date().timeIntervalSince1970))
        await saveFoodItem(item)
        return item
    }
}
