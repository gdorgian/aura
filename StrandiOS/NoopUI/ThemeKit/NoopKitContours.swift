import StrandAnalytics
import SwiftUI

// MARK: - Body age inside contour lines

/// Trends' header as a map of a height: body age on its top, green where the body is younger than the wearer or as old,
/// yellow where it is older. Under it, on a card of its own, the pace of aging.
struct NoopKitContourAges<Links: View>: View {
    let recipe: NoopThemeRecipe
    let hero: NoopTrendsHero
    let pace: AgingPace.Result?
    /// The line about freshness and the door to every age, as the other themes have them.
    @ViewBuilder var links: Links

    private var older: Bool { hero.bodyAge.map { hero.chronoAge > 0 && $0 > hero.chronoAge } ?? false }

    var body: some View {
        VStack(spacing: NoopSpace.cardGap) {
            VStack(spacing: 0) {
                NoopKitTitle(recipe: recipe, text: String(localized: "Body age"), topic: .neutral).frame(maxWidth: .infinity, alignment: .leading)
                ZStack {
                    Canvas { g, size in NoopKitContours.draw(g, size, hero.bodyAge == nil ? .none : older ? .older : .younger) }
                        .accessibilityHidden(true)
                    words.offset(y: -12).padding(.horizontal, 74)
                }
                .frame(height: 364)
            }
            .padding(NoopSpace.m)
            .frame(maxWidth: .infinity)
            .background { NoopKitSurface(recipe: recipe) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(hero.spoken)
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                aging
                links
            }
            .padding(NoopSpace.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { NoopKitSurface(recipe: recipe) }
        }
    }

    private var words: some View {
        VStack(spacing: 6) {
            Text(verbatim: (hero.bodyAge ?? hero.provisionalAge).map { AgesFormat.plain($0) } ?? "—")
                .font(hero.bodyAge ?? hero.provisionalAge == nil ? .system(size: 62, weight: .medium) : recipe.font(78)).monospacedDigit()
                .foregroundStyle(hero.bodyAge == nil ? recipe.quiet : recipe.letters)
                .shadow(color: Color(hex: older ? 0x1E1608 : 0x08201B).opacity(0.6), radius: 7)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(hero.deltaLine.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.8)
            if hero.bodyAge != nil, let change = hero.weekChange, abs(change) >= 0.05 {
                HStack(spacing: 4) {
                    Image(systemName: change < 0 ? "arrow.down" : "arrow.up").font(.system(size: 11, weight: .bold))
                    Text("\(abs(change).formatted(.number.precision(.fractionLength(1)))) this week").monospacedDigit()
                }
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                .foregroundStyle(Color(hex: change < 0 ? 0x8DF7C6 : 0xF9DE9C))
            }
        }
    }

    private var tone: Color {
        switch pace?.direction {
        case .slower: Color(hex: recipe.scores.high)
        case .faster: Color(hex: recipe.scores.medium)
        default: recipe.letters
        }
    }

    private var aging: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopKitTitle(recipe: recipe, text: String(localized: "Pace of aging"), topic: .neutral)
            Text(verbatim: pace.map { $0.pace.formatted(.number.precision(.fractionLength(1))) + "\u{00D7}" } ?? "—")
                .font(pace == nil ? .system(size: 23, weight: .medium) : recipe.headline).monospacedDigit().foregroundStyle(pace == nil ? recipe.quiet : recipe.letters)
            Text(hero.paceWords.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Canvas { g, size in NoopKitContours.pace(g, size, pace?.pace, tone: tone, track: Color(hex: recipe.ring.track), mark: recipe.letters) }
                .frame(height: 26)
            HStack {
                Text(verbatim: "\u{2212}1.0\u{00D7}").frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: "1.0\u{00D7}")
                Text(verbatim: "3.0\u{00D7}").frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit().foregroundStyle(NoopHTMLColor.inkSoft)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pace.map { String(localized: "Pace of aging \($0.pace.formatted(.number.precision(.fractionLength(1)))) times real time") }
                            ?? String(localized: "Pace of aging not available yet"))
        .accessibilityValue(Text(verbatim: hero.paceWords.noopLocalized))
    }
}

enum NoopKitContours {
    enum Side { case younger, older, none }

    /// Middle of the hill, its slope and its foot, then the strong lines and the fine ones, then two peaks.
    private static func colors(_ side: Side) -> (hill: [UInt32], strong: UInt32, fine: UInt32, peak: UInt32) {
        switch side {
        case .younger: ([0x12372F, 0x1D6049, 0x1E5B48, 0x1F4A41], 0x7DF3BD, 0x57C993, 0xE9FFF4)
        case .older: ([0x382B12, 0x6E5320, 0x67501F, 0x4F4122], 0xF8DE9A, 0xD9B45A, 0xFFF8E6)
        case .none: ([0x1F2C34, 0x2D3D47, 0x2B3B45, 0x26343D], 0x93A2AC, 0x6A7A85, 0xE8ECEE)
        }
    }

    static func draw(_ g: GraphicsContext, _ size: CGSize, _ side: Side) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2), look = colors(side)
        // The outermost line reaches 1.17 of its radius.
        let k = min(size.width / 2 / 184, size.height / 2 / 190, 1)
        func line(_ step: Double, _ r: Double) -> Path {
            Path { p in
                for i in 0..<180 {
                    let a = Double(i) / 180 * 2 * .pi
                    let swell = 1 + 0.075 * sin(2 * a + 0.7 + step * 0.1) + 0.06 * sin(3 * a - 0.9 + step * 0.17) + 0.028 * sin(5 * a + 1.3 - step * 0.22)
                    let at = CGPoint(x: c.x + r * k * swell * cos(a), y: c.y + r * k * swell * 1.03 * sin(a))
                    if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
                }
                p.closeSubpath()
            }
        }
        func tone(_ i: Int) -> Color { Color(hex: look.hill[i]) }
        let wide = 174 * k
        g.fill(Path(ellipseIn: CGRect(x: c.x - wide, y: c.y - wide, width: 2 * wide, height: 2 * wide)), with: .radialGradient(Gradient(stops: [
            .init(color: tone(0), location: 0), .init(color: tone(1), location: 0.42), .init(color: tone(2).opacity(0.66), location: 0.68), .init(color: tone(3).opacity(0), location: 1),
        ]), center: c, startRadius: 0, endRadius: wide))
        for (i, r) in [100.0, 106, 112, 118, 124, 131, 138, 146, 154, 162, 170].enumerated() {
            let strong = i % 4 == 0
            g.stroke(line(Double(i), r), with: .color(Color(hex: strong ? look.strong : look.fine).opacity(0.9 - Double(i) * 0.072)), lineWidth: strong ? 1.5 : 1)
        }
        guard side != .none else { return }
        for (x, y, r, strength) in [(-88.0, 108.0, 2.6, 1.0), (92, -64, 2.2, 0.8)] {
            g.fill(Path(ellipseIn: CGRect(x: c.x + x * k - r, y: c.y + y * k - r, width: 2 * r, height: 2 * r)), with: .color(Color(hex: look.peak).opacity(strength)))
        }
    }

    /// −1× to 3×: real time is the line in the middle, and the bar runs from it to the reading.
    static func pace(_ g: GraphicsContext, _ size: CGSize, _ pace: Double?, tone: Color, track: Color, mark: Color) {
        let y = size.height / 2
        func x(_ v: Double) -> CGFloat { 7 + (size.width - 14) * CGFloat(min(1, max(0, (v + 1) / 4))) }
        func bar(_ rect: CGRect, _ color: Color) { g.fill(Path(roundedRect: rect, cornerRadius: min(rect.width, rect.height) / 2), with: .color(color)) }
        bar(CGRect(x: 0, y: y - 3, width: size.width, height: 6), track)
        if let pace { bar(CGRect(x: min(x(pace), x(1)), y: y - 3, width: abs(x(pace) - x(1)), height: 6), tone) }
        bar(CGRect(x: x(1) - 1, y: y - 10, width: 2, height: 20), .white.opacity(0.85))
        if let pace { g.kitNow(CGPoint(x: x(pace), y: y), tone, 7, mark) }
    }
}

extension GraphicsContext {
    /// The latest reading: a pale disc in a ring of its colour, with a little of that colour round it.
    func kitNow(_ at: CGPoint, _ color: Color, _ r: CGFloat, _ middle: Color) {
        for (radius, shade) in [(r + 3.5, color.opacity(0.22)), (r, color), (r * 0.56, middle)] {
            fill(Path(ellipseIn: CGRect(x: at.x - radius, y: at.y - radius, width: 2 * radius, height: 2 * radius)), with: .color(shade))
        }
    }
}
