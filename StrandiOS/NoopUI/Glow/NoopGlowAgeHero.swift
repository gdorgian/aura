import SwiftUI

/// Trends' header in Glow: body age in dots over a ruler of the ten years either side of the wearer's own age, lit from
/// their own age, which stands taller, to the body's.
struct NoopGlowAgeHero: View {
    let age: Double?
    /// This week's figure while Body Age calibrates: grey, with nothing lit.
    let provisional: Double?
    let own: Double
    /// "3.2 years younger", or what is still missing.
    let standing: String
    let weekChange: Double?
    /// The color of the distance, as on Aura's orb.
    let color: Color
    let spoken: String

    private var known: Bool { own > 0 }
    private func part(_ years: Double) -> Double { (years - own + 10) / 20 }
    private func label(_ years: Double) -> String { Int(years.rounded()).formatted() }

    var body: some View {
        VStack(spacing: NoopSpace.l) {
            VStack(spacing: NoopSpace.s) {
                Text("Body age").font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                NoopDotFigure(text: (age ?? provisional).map { AgesFormat.plain($0) } ?? "—", pitch: 8)
                    .foregroundStyle(age == nil ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                Text(verbatim: standing).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(age == nil ? NoopHTMLColor.inkSoft : NoopHTMLColor.ink)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if age != nil, let weekChange, abs(weekChange) >= 0.05 {
                    HStack(spacing: 4) {
                        Image(systemName: weekChange < 0 ? "arrow.down" : "arrow.up").font(.system(size: 10, weight: .bold))
                        Text("\(abs(weekChange).formatted(.number.precision(.fractionLength(1)))) this week").monospacedDigit()
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                }
            }
            if known {
                VStack(spacing: NoopSpace.xs) {
                    NoopGlowRuler(value: age.map(part), from: 0.5, color: color, aim: 0.499...0.501)
                    NoopGlowRulerEnds(start: label(own - 10), middle: label(own), end: label(own + 10))
                }
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .background { NoopGlowSurface(topic: .neutral, strong: true) }
        .environment(\.noopOutline, false).environment(\.noopNeon, nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
    }
}
