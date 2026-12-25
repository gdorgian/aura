import StrandAnalytics
import SwiftUI

// MARK: - Nutrition in dots
//
// Food, water, caffeine and supplements are plain amounts, so they are white; a score keeps its band.

/// One figure of the page's first row: the number, how far along it is, and its name.
struct NoopKitPin: View {
    let recipe: NoopThemeRecipe
    let value: String
    let word: String
    let label: String
    let fill: Double
    var color = Color.white
    /// Smaller where it stands in a row on the Timeline.
    var small = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: value).font(recipe.font(small ? 22 : 30)).foregroundStyle(NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.6)
            NoopKitDotAmount(fill: fill, color: color, rows: small ? 3 : 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: label.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.ink)
                if !word.isEmpty { Text(verbatim: word.noopLocalized).font(NoopHTMLFont.sans(13)).foregroundStyle(recipe.quiet) }
            }
            .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label.noopLocalized))
        .accessibilityValue(Text(verbatim: "\(value) \(word.noopLocalized)"))
    }
}

/// Nutrition's header: what is left of the day's calories over one long line of dots.
struct NoopKitCalories: View {
    let recipe: NoopThemeRecipe
    let eaten: Double
    let goal: Double
    /// A past day: the figure is what was eaten, since nothing is left of a day that is over.
    let past: Bool

    var body: some View {
        let left = goal - eaten, color = left < 0 && !past ? NoopHTMLColor.warm : Color.white
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: Int((past ? eaten : abs(left)).rounded()).formatted()).font(recipe.font(46)).foregroundStyle(color)
                    .contentTransition(.numericText(value: eaten))
                Text(past ? String(localized: "kcal eaten") : left >= 0 ? String(localized: "kcal left") : String(localized: "kcal over"))
                    .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                Spacer(minLength: 0)
                Text(past ? String(localized: "of \(Int(goal).formatted()) goal") : String(localized: "\(Int(eaten.rounded()).formatted()) of \(Int(goal).formatted())"))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(recipe.quiet)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            NoopKitDotAmount(fill: goal > 0 ? eaten / goal : 0, color: color, rows: 4)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A tick in a white disc, or an open ring.
struct NoopKitTick: View {
    let on: Bool
    var body: some View {
        ZStack {
            if on {
                Circle().fill(.white)
                Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(.black)
            } else {
                Circle().strokeBorder(NoopHTMLColor.copy, lineWidth: 1.5)
            }
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }
}

/// What is left of the day's caffeine from waking to bed: bright up to now, grey ahead.
struct NoopKitCaffeine: View {
    let level: (Double) -> Double
    let start: Double, now: Double, bed: Double

    var body: some View {
        GeometryReader { proxy in
            let count = max(1, Int(proxy.size.width / NoopKitDots.pitch))
            let values = (0..<count).map { level(start + (Double($0) + 0.5) * (bed - start) / Double(count)) }, top = max(1, values.max() ?? 1)
            NoopKitDotColumns(columns: values.enumerated().map { i, mg in
                let hour = start + (Double(i) + 0.5) * (bed - start) / Double(count)
                return NoopKitDotBar(part: mg / top, color: mg < 0.5 ? NoopKitDots.missing : hour > now ? NoopKitDots.aim : .white)
            })
        }
        .accessibilityHidden(true)
    }
}
