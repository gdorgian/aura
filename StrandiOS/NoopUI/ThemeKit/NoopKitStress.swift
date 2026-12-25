import StrandAnalytics
import SwiftUI

// MARK: - Stress in dots

/// The level as a figure over the three stretches of its scale, 0 to 3.
struct NoopKitStress: View {
    let recipe: NoopThemeRecipe
    let level: Double?
    /// When it was read, or what it is.
    let line: String
    let comparison: String?
    private static let names = ["Low", "Medium", "High"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) { figure; verdict.fixedSize(); Spacer(minLength: 0); said.fixedSize() }
                VStack(alignment: .leading, spacing: 4) { HStack(alignment: .firstTextBaseline, spacing: 12) { figure; verdict }; said }
            }
            NoopKitStressScale(recipe: recipe, level: level).padding(.top, 8)
            HStack(spacing: 0) {
                ForEach(Self.names, id: \.self) {
                    Text(verbatim: $0.noopLocalized.noopCaps).noopCapsTracking(1.7).lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity)
                }
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(recipe.quiet).padding(.top, 5)
            if let comparison {
                NoopKitLine(recipe: recipe).padding(.vertical, 14)
                Text(comparison.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NoopKitSurface(recipe: recipe) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(level.map { String(localized: "Stress \($0.formatted(.number.precision(.fractionLength(1)))) of 3, \(NoopStressPalette.name($0))") }
                            ?? String(localized: "No stress score yet"))
        .accessibilityValue(Text(verbatim: [line, comparison?.noopLocalized].compactMap { $0 }.joined(separator: ", ")))
    }

    private var figure: some View {
        Text(verbatim: level.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—")
            .font(recipe.font(46)).foregroundStyle(level == nil ? recipe.quiet : NoopHTMLColor.ink).lineLimit(1)
    }
    @ViewBuilder private var verdict: some View {
        if let level { NoopKitVerdict(text: NoopStressPalette.name(level).noopLocalized, color: recipe.said(NoopStressPalette.color(level))) }
    }
    private var said: some View { Text(verbatim: line).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(recipe.quiet) }
}

/// Three stretches of dots with the one the level is in lit, and a solid mark at the level.
private struct NoopKitStressScale: View {
    let recipe: NoopThemeRecipe
    let level: Double?

    var body: some View {
        Canvas { context, size in
            let columns = NoopKitDots.count(size.width), top = (size.height - 2 * NoopKitDots.pitch - NoopKitDots.dot) / 2
            let colors = [NoopStressPalette.low, NoopStressPalette.medium, NoopStressPalette.high].map(recipe.said)
            func band(_ c: Int) -> Int { min(2, c * 3 / columns) }
            let now = level.map { $0 >= DaytimeStress.highBandFloor ? 2 : $0 >= 1 ? 1 : 0 }
            var dots = NoopKitDots()
            for c in 0..<columns where c == 0 || band(c) == band(c - 1) {
                for r in 0..<3 {
                    dots.add(CGFloat(c) * NoopKitDots.pitch, top + CGFloat(r) * NoopKitDots.pitch, NoopKitDots.dot,
                             now.map { band(c) == $0 ? colors[$0] : band(c) < $0 ? NoopKitDots.beside : NoopKitDots.missing } ?? NoopKitDots.missing)
                }
            }
            dots.fill(context)
            if let level, let now {
                let p = CGPoint(x: min(size.width - 6.3, max(6.3, size.width * CGFloat(level / 3))), y: size.height / 2)
                for (r, color) in [(8.3, Color(hex: recipe.card.fill)), (6.3, colors[now])] {
                    context.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
                }
            }
        }
        .frame(height: 18)
        .flipsForRightToLeftLayoutDirection(true)
    }
}

/// The scored hours as columns three dots wide on the scale of 0 to 3; one row for an hour left out, and under the
/// foot a row where the wearer slept or trained. Drawn behind the day's chart, which keeps its axis and its touch.
struct NoopKitStressHours: View, Equatable {
    struct Hour: Equatable {
        /// 0…1 along the chart.
        let from: Double, to: Double
        let level: Double?
        var color: Color
        var mark: Color? = nil
    }
    let hours: [Hour]
    /// The part of the height under the scale's 0.
    let foot: Double

    var body: some View {
        Canvas { context, size in
            let base = size.height * (1 - foot), rows = max(1, Int(base / NoopKitDots.pitch))
            var dots = NoopKitDots()
            for hour in hours {
                let x = size.width * hour.from + 1, columns = min(3, NoopKitDots.count(size.width * (hour.to - hour.from) - 1))
                dots.bar(x, foot: base, columns: columns, rows: hour.level.map { max(1, Int(($0 / 3 * Double(rows)).rounded())) } ?? 1, hour.color)
                if let mark = hour.mark {
                    for c in 0..<columns { dots.add(x + CGFloat(c) * NoopKitDots.pitch, base + 6, NoopKitDots.dot, mark) }
                }
            }
            dots.fill(context)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One day of the week strip: its scored time in rows, low at the foot.
struct NoopKitStressDay: View {
    let recipe: NoopThemeRecipe
    let bands: NoopStressBands?
    let on: Bool
    private static let columns = 6, rows = 13

    var body: some View {
        Canvas { context, size in
            var dots = NoopKitDots()
            let total = Double(bands?.scored ?? 0)
            for r in 0..<(total > 0 ? Self.rows : 1) {
                let at = (Double(r) + 0.5) / Double(Self.rows) * total
                let color = bands.map { at < Double($0.low) ? NoopStressPalette.low : at < Double($0.low + $0.medium) ? NoopStressPalette.medium : NoopStressPalette.high }
                for c in 0..<Self.columns {
                    dots.add(CGFloat(c) * NoopKitDots.pitch, size.height - NoopKitDots.dot - CGFloat(r) * NoopKitDots.pitch, NoopKitDots.dot,
                             total > 0 ? color.map(recipe.said) ?? NoopKitDots.missing : NoopKitDots.missing, on ? 1 : 0.55)
                }
            }
            dots.fill(context)
        }
        .frame(width: CGFloat(Self.columns - 1) * NoopKitDots.pitch + NoopKitDots.dot, height: 56)
        .accessibilityHidden(true)
    }
}
