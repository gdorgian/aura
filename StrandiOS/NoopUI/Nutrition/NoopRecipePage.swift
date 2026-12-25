import SwiftUI
import WhoopStore

// MARK: - A saved recipe (14 Nov 2026)
//
// Tapped in My foods: what one serving holds, how many it makes and what it weighs, and what goes in, with Edit
// and Log at the foot. Log asks how much (Add food opens on it); Edit opens the recipe sheet.

struct NoopRecipePage: View {
    let recipe: FoodItemRow
    var onEdit: () -> Void
    var onLog: () -> Void

    @Environment(\.dismiss) private var dismiss

    private var ingredients: [RecipeIngredient] { recipe.ingredients ?? [] }
    private var makes: Int { Recipe.makes(recipe) }

    var body: some View {
        let n = recipe.nutrients
        let kcal = n[.energy] ?? n.energyFromMacros
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                VStack(spacing: NoopSpace.s) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(kcal.rounded().formatted(.number.precision(.fractionLength(0))))
                            .font(NoopHTMLFont.outfit200(NoopType.title1 * 1.5)).tracking(-1.5).monospacedDigit()
                        Text("kcal").font(NoopHTMLFont.outfit(NoopType.body, weight: .light)).foregroundStyle(NoopHTMLColor.copy)
                    }
                    .foregroundStyle(NoopHTMLColor.ink)
                    NoopMacroBar(nutrients: n).frame(height: 10)
                    HStack(spacing: NoopSpace.m) {
                        ForEach([Nutrient.protein, .carbs, .fat], id: \.self) { m in
                            HStack(spacing: 5) {
                                Circle().fill(NoopMacroTone.color(m)).frame(width: 7, height: 7)
                                Text("\(Int((n[m] ?? 0).rounded())) g \(NoopMacroTone.name(m))")
                                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                            }
                        }
                    }
                    Text(makes == 1 ? String(localized: "The whole recipe") : String(localized: "One of \(makes) servings"))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                }
                .frame(maxWidth: .infinity)
                .padding(NoopSpace.cardPadding)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))

                VStack(spacing: 0) {
                    fact(String(localized: "Makes"), makes == 1 ? String(localized: "1 serving") : String(localized: "\(makes) servings"))
                    if let one = recipe.servings.first?.grams {
                        Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1).padding(.leading, NoopSpace.cardPadding)
                        fact(String(localized: "Total weight"), "\(Int((one * Double(makes)).rounded())) g"
                             + (Recipe.setWeight(recipe) != nil ? " · " + String(localized: "weighed") : ""))
                        if makes > 1 {
                            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1).padding(.leading, NoopSpace.cardPadding)
                            fact(String(localized: "One serving"), "\(Int(one.rounded())) g")
                        }
                    }
                }
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))

                VStack(alignment: .leading, spacing: NoopSpace.xs) {
                    Text("WHAT GOES IN · \(ingredients.count)").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                        .noopCapsTracking(1.2).foregroundStyle(NoopQuietInk())
                    VStack(spacing: 0) {
                        ForEach(Array(ingredients.enumerated()), id: \.element.id) { i, item in
                            if i > 0 { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1).padding(.leading, NoopSpace.cardPadding) }
                            HStack(spacing: NoopSpace.s) {
                                NoopFoodIcon(id: nil, name: item.name, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                                    Text([item.brand, item.amount].compactMap { $0 }.joined(separator: " · "))
                                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineLimit(1)
                                }
                                Spacer(minLength: NoopSpace.xs)
                                Text("\(Int((item.nutrients[.energy] ?? item.nutrients.energyFromMacros).rounded())) kcal")
                                    .font(NoopHTMLFont.sans(NoopType.footnote)).monospacedDigit().foregroundStyle(NoopHTMLColor.copy)
                            }
                            .padding(.horizontal, NoopSpace.cardPadding)
                            .frame(minHeight: 56)
                        }
                    }
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                    Text("Amounts are for the whole recipe.").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, 120)
        }
        .overlay(alignment: .bottom) {
            HStack(spacing: NoopSpace.s) {
                NoopActionButton(title: "Edit", systemImage: "pencil", variant: .secondary) { onEdit() }
                NoopActionButton(title: "Log", systemImage: "plus") { onLog() }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.xs)
            .padding(.bottom, NoopSpace.s)
            .background(NoopHTMLColor.canvas.opacity(0.94).ignoresSafeArea(edges: .bottom))
        }
        .noopSheetHeader { NoopSheetHeader(title: recipe.name, subtitle: "Recipe") { dismiss() } }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
            Spacer()
            Text(value).font(NoopHTMLFont.sans(NoopType.subhead)).monospacedDigit().foregroundStyle(NoopHTMLColor.copy)
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .frame(minHeight: 52)
    }
}
