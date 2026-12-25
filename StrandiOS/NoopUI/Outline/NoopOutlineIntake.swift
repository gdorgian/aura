import SwiftUI

// MARK: - Outline on Nutrition, Water and Fasting

/// Nutrition's header: the day's calories as one thick flat ring, filling as food is logged.
struct NoopOutlineCalories: View {
    let eaten: Double
    let goal: Double
    let drawn: Bool
    /// A past day: the figure is what was eaten, since nothing is left of a day that is over.
    let past: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = drawn ? eaten : 0
        NoopOutlineCaloriesRing(eaten: shown, goal: goal, past: past, target: eaten)
            .frame(width: 232, height: 232)
            // Larger words would run into the dial.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(maxWidth: .infinity)
            .animation(reduceMotion ? .easeOut(duration: 0.25) : .spring(duration: 1, bounce: 0.06), value: shown)
            .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: eaten) { old, new in drawn && new > old + 0.5 }
            .accessibilityElement(children: .combine)
    }
}

/// Past the goal a second, amber lap runs over the first.
private struct NoopOutlineCaloriesRing: View, Animatable {
    var eaten: Double
    let goal: Double
    let past: Bool
    /// The figure `eaten` is on its way to.
    let target: Double
    @Environment(\.noopKit) private var kit

    var animatableData: Double {
        get { eaten }
        set { eaten = newValue }
    }

    var body: some View {
        let share = goal > 0 ? eaten / goal : 0, lap = min(1, max(0, share - 1)), left = goal - eaten
        let own = kit?.intake.map { Color(hex: $0.food) }, color = own ?? Color(hex: NoopCalorieTone.of(share).bright)
        ZStack {
            if let kit, kit.ring.style == .threads {
                // Drawn for where the day stands, not for each step of the figure's way there.
                NoopThreadRing(life: min(1, max(0, (goal > 0 ? target / goal : 0))), color: color, seed: NoopThreadSeed.other).padding(36)
            } else {
            Canvas { context, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2), width = kit?.dialWidth(size.width) ?? size.width * 0.095, r = (size.width - width) / 2
                let round = StrokeStyle(lineWidth: width, lineCap: .round)
                func arc(_ from: Double, _ to: Double) -> Path {
                    var p = Path()
                    p.addArc(center: c, radius: r, startAngle: .degrees(-90 + 360 * from), endAngle: .degrees(-90 + 360 * to), clockwise: false)
                    return p
                }
                if kit == nil { NoopOutlineDial.light(context, c, r - width / 2, lap > 0 ? NoopHTMLColor.warm : color) }
                context.stroke(arc(0, 1), with: .color(NoopOutlineDial.track(kit)), lineWidth: width)
                func lapse(_ to: Double, _ tone: Color) {
                    guard to > 0.002 else { return }
                    context.stroke(arc(0, to), with: .color(kit.map { Color(hex: $0.card.fill) } ?? NoopOutlineDial.seam), style: round)
                    context.stroke(arc(0, to), with: noopArcShading(kit == nil ? tone.opacity(0.5) : tone, tone, center: c, fill: to, radius: r, lineWidth: width), style: round)
                    // Near a full round the shading wraps under the tip: its last stretch is drawn once more.
                    if to > 0.9 { context.stroke(arc(to - 0.04, to), with: .color(tone), style: round) }
                }
                lapse(min(1, max(0, share)), color)
                lapse(lap, NoopHTMLColor.warm)
            }
            .accessibilityHidden(true)
            }
            VStack(spacing: 2) {
                Text(verbatim: Int((past ? eaten : abs(left)).rounded()).formatted())
                    .font(kit?.font(50) ?? NoopHTMLFont.sans(50, weight: .bold)).monospacedDigit()
                    .foregroundStyle(left < 0 && !past ? NoopHTMLColor.warm : own == nil ? color : NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(past ? String(localized: "kcal eaten") : left >= 0 ? String(localized: "kcal left") : String(localized: "kcal over"))
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                Text(past ? String(localized: "of \(Int(goal).formatted()) goal") : String(localized: "\(Int(eaten.rounded()).formatted()) of \(Int(goal).formatted())"))
                    .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit().foregroundStyle(NoopHTMLColor.copy)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: 150)
        }
    }
}

extension NoopOutlineDial {
    /// The Water page's dial: what was drunk against the hours of the day. The striped stretch is what the day is behind
    /// by, up to now; the drinks stand outside the ring.
    static func water(_ context: GraphicsContext, _ size: CGSize, reach: Double, now: Double, met: Bool, drinks: [(x: Double, color: Color)],
                      kit: NoopThemeRecipe? = nil) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2), r: CGFloat = 143, width = min(18, kit?.dialWidth(2 * r) ?? 13)
        track(context, c, r, width: width, sweep: 270, kit: kit)
        if now > reach + 0.01 {
            let from = degrees(reach, sweep: 270), length = degrees(now, sweep: 270) - from, count = max(1, Int(length / 2.4))
            var stripes = Path()
            for i in 0..<count {
                let a = (from + (Double(i) + 0.5) * length / Double(count)) * .pi / 180
                stripes.move(to: CGPoint(x: c.x + (r - width / 2) * sin(a), y: c.y - (r - width / 2) * cos(a)))
                stripes.addLine(to: CGPoint(x: c.x + (r + width / 2) * sin(a), y: c.y - (r + width / 2) * cos(a)))
            }
            context.stroke(stripes, with: .color(kit.map { Color(hex: $0.ring.range) } ?? NoopOutlineRing.aim), lineWidth: 3)
        }
        fill(context, c, r, width: width, sweep: 270, to: reach, met ? NoopHTMLColor.blueLight : NoopIntakeTone.water, kit: kit)
        for drink in drinks {
            let p = point(c, 162, drink.x, sweep: 270)
            context.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(drink.color))
        }
        for (color, line) in [(seam, CGFloat(7)), (NoopHTMLColor.ink, 3)] {
            var n = Path()
            n.move(to: point(c, 134, now, sweep: 270)); n.addLine(to: point(c, 154, now, sweep: 270))
            context.stroke(n, with: .color(color), style: StrokeStyle(lineWidth: line, lineCap: .round))
        }
    }

    /// The Fasting sheet's dial: the fast as a share of its goal.
    static func fasting(_ context: GraphicsContext, _ size: CGSize, progress: Double, _ color: Color, kit: NoopThemeRecipe? = nil) {
        // 22 pt in from the edge, as the ticks of the other themes: room for the clocks at the arc's ends.
        let c = CGPoint(x: size.width / 2, y: size.height / 2), width = kit?.dialWidth(size.width) ?? 20, r = min(size.width, size.height) / 2 - 22 - width / 2
        track(context, c, r, width: width, sweep: 270, kit: kit)
        fill(context, c, r, width: width, sweep: 270, to: progress, color, kit: kit)
    }
}
