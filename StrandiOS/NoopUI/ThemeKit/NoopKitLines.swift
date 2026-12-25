import SwiftUI

// MARK: - Readings as a line that ends in now

/// The last readings as a still line over a faint wash, with a white dot at the latest.
struct NoopKitEndLine: View {
    let values: [Double]
    let color: Color

    var body: some View {
        Canvas { context, size in
            let points = Self.points(values, in: size)
            guard let last = points.last else { return }
            if points.count > 1 {
                let line = Self.curve(points)
                var wash = line
                wash.addLine(to: CGPoint(x: last.x, y: size.height))
                wash.addLine(to: CGPoint(x: points[0].x, y: size.height))
                wash.closeSubpath()
                context.fill(wash, with: .linearGradient(Gradient(colors: [color.opacity(0.18), color.opacity(0)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
            context.fill(Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)), with: .color(.white))
        }
        .accessibilityHidden(true)
    }

    /// Low at the foot, high at the top; readings that are all the same run through the middle.
    static func points(_ values: [Double], in size: CGSize) -> [CGPoint] {
        guard let low = values.min(), let high = values.max() else { return [] }
        let room: CGFloat = 4, across = size.width - 2 * room, tall = size.height - 2 * room
        return values.enumerated().map { i, v in
            CGPoint(x: values.count == 1 ? size.width - room : room + across * CGFloat(i) / CGFloat(values.count - 1),
                    y: room + tall * (high > low ? 1 - (v - low) / (high - low) : 0.5))
        }
    }

    private static func curve(_ points: [CGPoint]) -> Path {
        Path { path in
            path.move(to: points[0])
            for (a, b) in zip(points, points.dropFirst()) {
                let middle = (a.x + b.x) / 2
                path.addCurve(to: b, control1: CGPoint(x: middle, y: a.y), control2: CGPoint(x: middle, y: b.y))
            }
        }
    }
}

/// A word in a tinted capsule: a verdict, or how far a reading moved.
struct NoopKitPill: View {
    let text: String
    let color: Color
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).accessibilityHidden(true) }
            Text(verbatim: text).font(NoopHTMLFont.sans(12.5, weight: .medium)).monospacedDigit()
        }
        .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.75)
        .padding(.horizontal, 9).frame(minHeight: 24)
        .background(color.opacity(0.18), in: Capsule())
    }
}

/// `Trends.lines`: one measure as a tile, with its figure, the line of its last readings and where it stands.
struct NoopKitLineTile: View {
    let recipe: NoopThemeRecipe
    let title: String
    let symbol: String
    let figure: String
    let topic: NoopGlowTopic
    let word: String
    let wordColor: Color
    let values: [Double]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NoopKitTitle(recipe: recipe, text: title, topic: topic, symbol: symbol)
            NoopOutlineFigure(text: figure, size: 28).foregroundStyle(values.isEmpty ? recipe.quiet : NoopHTMLColor.ink).padding(.top, NoopSpace.xs)
            NoopKitEndLine(values: values, color: recipe.tone(topic)).frame(height: 40).padding(.top, NoopSpace.xs)
            NoopKitPill(text: word, color: wordColor).padding(.top, NoopSpace.s)
        }
        .padding(15)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(NoopKitSurface(recipe: recipe))
        .contentShape(Rectangle())
    }
}
