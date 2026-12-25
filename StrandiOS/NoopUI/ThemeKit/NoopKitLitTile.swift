import SwiftUI

// MARK: - A tile lit in its measure's colour

extension NoopThemeRecipe {
    /// The recipe on a card about food, or about the body's weight and make-up, where those have a colour of their own.
    func about(food: Bool = false, weight: Bool = false) -> NoopThemeRecipe {
        guard food && tones.food != nil || weight && tones.weight != nil else { return self }
        var own = self
        if food, let color = tones.food { own.tones.move = color; own.tones.energy = color }
        if weight, let color = tones.weight { own.tones.body = color; own.tones.neutral = color }
        return own
    }
    /// A card on a page, by its section.
    func about(section id: String) -> NoopThemeRecipe {
        about(food: ["tile-food", "food", "meals", "tile-mealplan", "meal-plan", "tile-fasting", "fasting"].contains(id),
              weight: ["tile-weight", "weight", "body-composition"].contains(id))
    }
}

/// The card in its topic's colour: a wash from the top left corner that is nearly gone at the foot, and an edge in it.
struct NoopKitLitSurface: View {
    let recipe: NoopThemeRecipe
    let color: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(24, recipe.card.corner), style: .continuous)
        shape.fill(Color(hex: recipe.card.fill))
            .overlay(shape.fill(LinearGradient(colors: [color.opacity(0.12), color.opacity(0.042)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(shape.strokeBorder(color.opacity(0.34), lineWidth: 1.15))
    }
}

/// A measure: what it is, its figure, where it stands, and its last months as a line across the foot from edge to edge.
struct NoopKitMeasureTile<Word: View, Mark: View>: View {
    let recipe: NoopThemeRecipe
    let title: String
    let symbol: String
    let figure: String
    let topic: NoopGlowTopic
    let word: Word
    /// The week's average day by day, oldest first; none until there are two.
    let line: [Double]
    @ViewBuilder var mark: Mark

    var body: some View {
        let color = recipe.tone(topic)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    NoopKitTitle(recipe: recipe, text: title, topic: topic, symbol: symbol, small: true)
                    Spacer(minLength: 0)
                    mark
                }
                .frame(minHeight: 20)
                NoopOutlineFigure(text: figure, size: 30, unitColor: recipe.quiet).foregroundStyle(figure == "—" ? recipe.quiet : recipe.figure(topic))
                word.font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .padding([.horizontal, .top], NoopSpace.m)
            Spacer(minLength: NoopSpace.xxs)
            Canvas { g, size in NoopKitFootLine.draw(g, size, line, color) }
                .frame(height: 58)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: min(24, recipe.card.corner), style: .continuous))
        .background { NoopKitLitSurface(recipe: recipe, color: color) }
        .contentShape(Rectangle())
    }
}

enum NoopKitFootLine {
    static func draw(_ g: GraphicsContext, _ size: CGSize, _ values: [Double], _ color: Color) {
        guard values.count > 1, let low = values.min(), let high = values.max() else { return }
        let span = high - low, tall = size.height - 24
        // Two points of the screen are enough apart for a smooth line.
        let step = max(1, values.count / 45), kept = stride(from: (values.count - 1) % step, to: values.count, by: step).map { values[$0] }
        let points = kept.enumerated().map { i, v in
            CGPoint(x: size.width * CGFloat(i) / CGFloat(max(1, kept.count - 1)), y: 6 + tall * (span > 0 ? 1 - (v - low) / span : 0.5))
        }
        let line = curve(points)
        var under = line
        under.addLine(to: CGPoint(x: size.width, y: size.height))
        under.addLine(to: CGPoint(x: 0, y: size.height))
        under.closeSubpath()
        g.fill(under, with: .linearGradient(Gradient(colors: [color.opacity(0.2), color.opacity(0.02)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        g.stroke(line, with: .color(color.opacity(0.22)), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
        g.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }

    /// A smooth line through points.
    static func curve(_ p: [CGPoint]) -> Path {
        Path { path in
            guard let first = p.first else { return }
            path.move(to: first)
            for i in p.indices.dropFirst() {
                let a = p[max(0, i - 2)], b = p[i - 1], c = p[i], d = p[min(p.count - 1, i + 1)]
                path.addCurve(to: c, control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6),
                              control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6))
            }
        }
    }
}
