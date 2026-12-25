import SwiftUI
import WhoopStore
import StrandDesign

// MARK: - The Nutrition page's header, in four looks
//
// Every look answers the same question, "how much more can I eat today?", with the same number in the
// middle. One animated value (kcal eaten) drives both the drawing and the number, so the figure counts
// down exactly as the ring fills: they can never be out of step.
//
// Ring: one arc with a luminous head; past the goal a second lap in amber.
// Dial: sixty ticks on a 300° dial lighting one by one, the leading tick glowing.
// Macros: protein, carbs and fat as three nested rings, each drawn a beat after the last.
// Tide: a glass that fills; the surface sloshes when food goes in, then settles and stops drawing.
// Plate: a place setting. A raised plate with a knurled rim and a lit dial, a fork and a knife beside it.
// Aura: stardust. Sparkles gather along the ring to the share eaten; new ones fly in when food is added.
//
// Reduce Motion and Low Power: no sweeps and no waves, the figures simply cross-fade to their values.

enum NoopNutritionHeaderStyle: String, CaseIterable, Identifiable {
    case ring, dial, macros, tide, plate, aura

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ring: String(localized: "Ring")
        case .dial: String(localized: "Dial")
        case .macros: "Macros"
        case .tide: String(localized: "Tide")
        case .plate: String(localized: "Plate")
        case .aura: "Aura"
        }
    }

    /// One line for the Add sheet.
    var detail: String {
        switch self {
        case .ring: String(localized: "An arc with a glowing head that fills to your goal")
        case .dial: String(localized: "Sixty ticks that light one by one")
        case .macros: String(localized: "Protein, carbs and fat as three nested rings")
        case .tide: String(localized: "A glass that fills, and sloshes when food goes in")
        case .plate: String(localized: "A place setting with a lit dial on the plate")
        case .aura: String(localized: "Stardust that gathers along the ring")
        }
    }

    var symbol: String {
        switch self {
        case .ring: "circle.circle"
        case .dial: "gauge.with.dots.needle.50percent"
        case .macros: "smallcircle.circle"
        case .tide: "drop.halffull"
        case .plate: "fork.knife"
        case .aura: "sparkles"
        }
    }
}

struct NoopNutritionHeader: View {
    let style: NoopNutritionHeaderStyle
    let eaten: Double
    let goal: Double
    /// Protein, carbs, fat: eaten and goal.
    let macros: [(nutrient: Nutrient, eaten: Double, goal: Double)]
    let drawn: Bool
    /// A past day: the figure is what was eaten, since nothing is "left" of a day that is over.
    var past = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Bumped when food is added after the first draw: the ring's head pulses, the tide sloshes.
    @State private var feed = 0
    /// False for a moment after the look changes, so the new look draws itself in from nothing.
    @State private var settled = true

    static let size: CGFloat = 224

    private var shown: Double { drawn && settled ? eaten : 0 }
    private var still: Bool { reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled }
    private var fill: Animation { still ? .easeOut(duration: 0.25) : .spring(duration: 1.0, bounce: 0.06) }

    var body: some View {
        ZStack {
            visual
                .id(style)
                .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.94)),
                                        removal: .opacity.combined(with: .scale(scale: 1.04))))
            NoopNutritionCenter(eaten: shown, goal: goal, compact: style == .macros, onLiquid: style == .tide,
                                bold: style == .plate, past: past)
        }
        .frame(width: Self.size, height: Self.size)
        // The cutlery sits outside the plate, so that look takes the card's width.
        .frame(maxWidth: style == .plate ? Self.size + 132 : Self.size)
        .animation(fill, value: shown)
        .onChange(of: eaten) { old, new in
            if new > old + 0.5, drawn { feed += 1 }
        }
        .onChange(of: style) { _, _ in
            guard !still else { return }
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { settled = false }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(180))
                settled = true
            }
        }
        .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: feed)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var visual: some View {
        switch style {
        case .ring: NoopNutritionRing(eaten: shown, goal: goal, pulse: feed, still: still)
        case .dial: NoopNutritionDial(eaten: shown, goal: goal)
        case .macros: NoopNutritionMacroRings(macros: macros, drawn: drawn, still: still)
        case .tide: NoopNutritionTide(eaten: shown, goal: goal, slosh: feed, still: still)
        case .plate: NoopNutritionPlate(eaten: shown, goal: goal, drawn: drawn && settled, still: still)
        case .aura: NoopNutritionAura(eaten: shown, goal: goal, burst: feed, still: still)
        }
    }
}

// MARK: The number

/// "1,240 kcal left" counting with the drawing; "180 kcal over" once past the goal.
private struct NoopNutritionCenter: View, Animatable {
    var eaten: Double
    let goal: Double
    let compact: Bool
    /// Over the tide's liquid every line is light, so it reads on green as well as on the dark glass.
    let onLiquid: Bool
    /// The plate's own type: a heavy figure and a tinted word, nothing under it, as on a dial face.
    var bold = false
    var past = false

    var animatableData: Double {
        get { eaten }
        set { eaten = newValue }
    }

    var body: some View {
        let left = goal - eaten
        VStack(spacing: compact || bold ? 0 : 2) {
            Text(Int((past ? eaten : abs(left)).rounded()).formatted())
                .font(bold ? NoopHTMLFont.outfit(46, weight: .semibold) : NoopHTMLFont.outfit200(compact ? 36 : 54))
                .tracking(compact ? -1 : bold ? -1.2 : -2)
                .foregroundStyle(NoopHTMLColor.ink)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text((past ? String(localized: "kcal eaten") : left >= 0 ? String(localized: "kcal left") : String(localized: "kcal over")).noopLocalized)
                .font(NoopHTMLFont.sans(compact ? NoopType.caption : NoopType.footnote, weight: .semibold))
                .foregroundStyle(onLiquid ? NoopHTMLColor.ink.opacity(0.9) : left < 0 && !past ? NoopHTMLColor.warm
                                 : bold ? Color(hex: 0xB8A6F2) : NoopHTMLColor.copy)
            if !compact && !bold {
                Text(past ? String(localized: "of \(Int(goal).formatted()) goal") : String(localized: "\(Int(eaten.rounded()).formatted()) of \(Int(goal).formatted())"))
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: onLiquid ? .medium : .regular))
                    .foregroundStyle(onLiquid ? NoopHTMLColor.ink.opacity(0.75) : NoopHTMLColor.muted)
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: compact ? 108 : 160)
        .shadow(color: .black.opacity(onLiquid ? 0.45 : 0.35), radius: onLiquid ? 6 : 8, y: onLiquid ? 1 : 0)
    }
}

// MARK: Ring

/// An arc from twelve o'clock, any length, round-capped. Animates by its length.
struct NoopArc: Shape {
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = min(rect.width, rect.height) / 2
        p.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: r,
                 startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * max(0, fraction)), clockwise: false)
        return p
    }
}

private struct NoopNutritionRing: View, Animatable {
    var eaten: Double
    let goal: Double
    let pulse: Int
    let still: Bool

    var animatableData: Double {
        get { eaten }
        set { eaten = newValue }
    }

    private let width: CGFloat = 16
    private var p: Double { goal > 0 ? eaten / goal : 0 }

    var body: some View {
        let first = min(1, p), lap = max(0, min(1, p - 1))
        let tone = NoopCalorieTone.of(p)
        GeometryReader { geo in
            let r = (geo.size.width - width) / 2
            ZStack {
                // Track, with a notch at each quarter.
                Circle().stroke(Color.white.opacity(0.06), lineWidth: width).padding(width / 2)
                ForEach(1..<4) { q in
                    Capsule().fill(Color.white.opacity(0.12)).frame(width: 2, height: 6)
                        .offset(y: -r).rotationEffect(.degrees(Double(q) * 90))
                }
                // The day so far: deep at the start, bright at the head.
                NoopArc(fraction: first)
                    .stroke(AngularGradient(colors: [Color(hex: tone.deep), Color(hex: tone.bright)],
                                            center: .center, startAngle: .degrees(-90),
                                            endAngle: .degrees(-90 + 360 * max(0.001, first))),
                            style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .padding(width / 2)
                // Past the goal: a second lap in amber over the first, lifted by its shadow.
                if lap > 0 {
                    NoopArc(fraction: lap)
                        .stroke(AngularGradient(colors: [Color(hex: 0xB86A1A), NoopHTMLColor.warm],
                                                center: .center, startAngle: .degrees(-90),
                                                endAngle: .degrees(-90 + 360 * max(0.001, lap))),
                                style: StrokeStyle(lineWidth: width, lineCap: .round))
                        .padding(width / 2)
                }
                // The head: a bead of light where the day stands.
                if p > 0.015 {
                    let angle = Angle.degrees(-90 + 360 * (lap > 0 ? lap : first))
                    Circle()
                        .fill(lap > 0 ? NoopHTMLColor.warm : Color(hex: tone.light))
                        .frame(width: width - 4, height: width - 4)
                        .shadow(color: (lap > 0 ? NoopHTMLColor.warm : Color(hex: tone.bright)).opacity(0.9), radius: 7)
                        .shadow(color: .black.opacity(lap > 0 ? 0.5 : 0), radius: 3, x: 0, y: 1)
                        .phaseAnimator(still ? [1.0] : [1.0, 1.6, 1.0], trigger: pulse) { bead, scale in
                            bead.scaleEffect(scale)
                        } animation: { scale in scale > 1 ? .spring(duration: 0.18, bounce: 0) : .spring(duration: 0.5, bounce: 0.3) }
                        .offset(x: cos(angle.radians) * r, y: sin(angle.radians) * r)
                }
            }
        }
    }
}

// MARK: Dial

/// Sixty ticks over 300°, open at the bottom. Lit ticks are longer and bright; the leading one glows and
/// fills in part, so the dial moves continuously rather than in steps.
private struct NoopNutritionDial: View, Animatable {
    var eaten: Double
    let goal: Double

    var animatableData: Double {
        get { eaten }
        set { eaten = newValue }
    }

    static let ticks = 60
    static let sweep = 300.0

    var body: some View {
        let p = goal > 0 ? eaten / goal : 0
        let lit = min(1, p) * Double(Self.ticks)
        // Past the goal a second pass lights in amber from the start, as the ring's second lap does.
        let overLit = max(0, min(1, p - 1)) * Double(Self.ticks)
        let over = p > 1
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = min(size.width, size.height) / 2 - 4
            for i in 0..<Self.ticks {
                let t = Double(i) / Double(Self.ticks - 1)
                let a = Angle.degrees(90 + (360 - Self.sweep) / 2 + Self.sweep * t).radians
                let amount = max(0, min(1, lit - Double(i)))
                let len = 10 + 8 * amount
                let from = CGPoint(x: c.x + cos(a) * (outer - len), y: c.y + sin(a) * (outer - len))
                let to = CGPoint(x: c.x + cos(a) * outer, y: c.y + sin(a) * outer)
                var line = Path()
                line.move(to: from)
                line.addLine(to: to)
                let base = Color.white.opacity(0.10)
                ctx.stroke(line, with: .color(base), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                if amount > 0 {
                    ctx.stroke(line, with: .color(NoopTone.blend(NoopCalorieTone.of(goal > 0 ? eaten / goal : 0).mid, NoopCalorieTone.of(goal > 0 ? eaten / goal : 0).light, t).opacity(amount)),
                               style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
                }
                let second = max(0, min(1, overLit - Double(i)))
                if second > 0 {
                    ctx.stroke(line, with: .color(NoopHTMLColor.warm.opacity(second)), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
                }
            }
            // The leading tick's glow.
            if lit > 0.05 {
                let front = over ? overLit : lit
                let t = min(1, max(0, (front - 0.5) / Double(Self.ticks - 1)))
                let a = Angle.degrees(90 + (360 - Self.sweep) / 2 + Self.sweep * t).radians
                let r = outer - 9
                let dot = CGRect(x: c.x + cos(a) * r - 9, y: c.y + sin(a) * r - 9, width: 18, height: 18)
                ctx.addFilter(.blur(radius: 8))
                ctx.fill(Path(ellipseIn: dot), with: .color((over ? NoopHTMLColor.warm : Color(hex: NoopCalorieTone.of(goal > 0 ? eaten / goal : 0).bright)).opacity(0.75)))
            }
        }
        .overlay(alignment: .bottom) {
            // The dial's two ends: nothing eaten, and the goal.
            HStack {
                Text("0")
                Spacer()
                Text(Int(goal).formatted())
            }
            .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
            .foregroundStyle(NoopQuietInk())
            .monospacedDigit()
            .padding(.horizontal, 34)
            .padding(.bottom, 2)
            .accessibilityHidden(true)   // The centre says the goal.
        }
    }
}

// MARK: Macros

/// Protein outside, carbs, fat inside: Apple's activity-ring grammar, each ring a beat after the last.
private struct NoopNutritionMacroRings: View {
    let macros: [(nutrient: Nutrient, eaten: Double, goal: Double)]
    let drawn: Bool
    let still: Bool

    private let width: CGFloat = 15
    private let gap: CGFloat = 3

    var body: some View {
        ZStack {
            ForEach(Array(macros.enumerated()), id: \.offset) { i, m in
                let inset = CGFloat(i) * (width + gap)
                let p = drawn && m.goal > 0 ? m.eaten / m.goal : 0
                NoopMacroRing(fraction: p, tint: NoopMacroTone.color(m.nutrient), width: width)
                    .padding(inset)
                    .animation(still ? .easeOut(duration: 0.25) : .spring(duration: 1.0, bounce: 0.08).delay(Double(i) * 0.09),
                               value: p)
            }
        }
    }
}

private struct NoopMacroRing: View, Animatable {
    var fraction: Double
    let tint: Color
    let width: CGFloat

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View {
        let first = min(1, fraction), lap = max(0, min(1, fraction - 1))
        ZStack {
            Circle().stroke(tint.opacity(0.16), lineWidth: width).padding(width / 2)
            NoopArc(fraction: first)
                .stroke(tint, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .padding(width / 2)
            if lap > 0 {
                // The overlap reads as a second lap: a shadow under its head, like the activity rings.
                NoopArc(fraction: lap)
                    .stroke(tint.opacity(0.92), style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .brightness(0.08)
                    .shadow(color: .black.opacity(0.45), radius: 3)
                    .padding(width / 2)
            }
        }
    }
}

// MARK: Tide

/// A glass that fills to the day's share of the goal. Two waves, back and front; when food goes in the
/// surface sloshes and calms over a few seconds, then the drawing stops until the next change.
private struct NoopNutritionTide: View, Animatable {
    var eaten: Double
    let goal: Double
    let slosh: Int
    let still: Bool

    var animatableData: Double {
        get { eaten }
        set { eaten = newValue }
    }

    @State private var stirredAt = Date()
    @State private var calm = false

    private static let calmAfter = 4.5

    var body: some View {
        let p = goal > 0 ? eaten / goal : 0
        // True to the share eaten; full stops just under the brim, so the surface stays in view.
        let level = min(0.94, p)
        let over = p > 1
        NoopAnimatedTimeline(minimumInterval: 1 / 60, paused: still || calm, hero: true) { context in
            let t = context.date.timeIntervalSince(stirredAt)
            let energy = still || calm ? 0 : exp(-t / 1.3)
            Canvas { ctx, size in
                let w = size.width, h = size.height
                let surface = h * (1 - level)
                let amp = 3 + 9 * energy
                let phase = still || calm ? 0 : t * 2.2
                func wave(_ shift: Double, _ amp: Double, _ k: Double) -> Path {
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: h))
                    stride(from: 0, through: w, by: 3).forEach { x in
                        let y = surface + sin(x / w * .pi * k + phase + shift) * amp
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                    path.addLine(to: CGPoint(x: w, y: h))
                    path.closeSubpath()
                    return path
                }
                let tone = NoopCalorieTone.of(goal > 0 ? eaten / goal : 0)
                let deep = over ? Color(hex: 0x8A4A12) : Color(hex: tone.deep)
                let bright = over ? NoopHTMLColor.warm : Color(hex: tone.bright)
                ctx.fill(wave(1.7, amp * 0.8, 2.6), with: .color(bright.opacity(0.28)))
                ctx.fill(wave(0, amp, 2.0),
                         with: .linearGradient(Gradient(colors: [bright.opacity(0.95), deep]),
                                               startPoint: CGPoint(x: 0, y: surface), endPoint: CGPoint(x: 0, y: h)))
                // A few bubbles while it moves.
                if energy > 0.15 {
                    for i in 0..<5 {
                        let x = w * (0.22 + 0.14 * Double(i))
                        let rise = (t * (26 + Double(i) * 7)).truncatingRemainder(dividingBy: max(1, h - surface))
                        let y = h - 8 - rise
                        guard y > surface + 6 else { continue }
                        let s = 2.0 + Double(i % 3)
                        ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: s, height: s)),
                                 with: .color(.white.opacity(0.35 * energy)))
                    }
                }
            }
        }
        .clipShape(Circle())
        .background(Circle().fill(Color.white.opacity(0.035)))
        .overlay(
            // The glass: a rim, and a highlight where the light falls.
            ZStack {
                Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1.5)
                Circle()
                    .trim(from: 0.58, to: 0.72)
                    .stroke(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .padding(9)
            }
        )
        .onChange(of: slosh) { _, _ in stir() }
        .onAppear { stir() }
    }

    private func stir() {
        guard !still else { return }
        stirredAt = Date()
        calm = false
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.calmAfter))
            if Date().timeIntervalSince(stirredAt) >= Self.calmAfter - 0.05 { calm = true }
        }
    }
}

// MARK: Plate

/// A place setting: the plate raised off the table, its rim knurled, a lit dial open at the bottom with
/// "0" and the goal at its ends; a fork on the left and a knife on the right that slide in to set the table.
private struct NoopNutritionPlate: View, Animatable {
    var eaten: Double
    let goal: Double
    let drawn: Bool
    let still: Bool

    var animatableData: Double {
        get { eaten }
        set { eaten = newValue }
    }

    static let ticks = 54
    static let sweep = 280.0

    var body: some View {
        let p = goal > 0 ? eaten / goal : 0
        let lit = min(1, p) * Double(Self.ticks)
        let overLit = max(0, min(1, p - 1)) * Double(Self.ticks)
        HStack(spacing: 18) {
            NoopFork()
                .fill(LinearGradient(colors: [Color(hex: 0x6E737A), Color(hex: 0x4E5359)], startPoint: .top, endPoint: .bottom))
                .frame(width: 24, height: 168)
                .shadow(color: .black.opacity(0.5), radius: 3, y: 2)
                .offset(x: drawn || still ? 0 : -18)
                .opacity(drawn || still ? 1 : 0)
                .animation(still ? .easeOut(duration: 0.2) : .spring(duration: 0.7, bounce: 0.12).delay(0.08), value: drawn)
            ZStack {
                // The setting under the plate: a darker disc on the table.
                Circle()
                    .fill(Color.black.opacity(0.28))
                    .padding(-16)
                    .blur(radius: 1)
                // The plate: lit from above, a soft shadow on the table, a raised rim around a shallow well.
                Circle()
                    .fill(RadialGradient(colors: [Color(hex: 0x3A3F45), Color(hex: 0x2A2E33)], center: .init(x: 0.45, y: 0.32),
                                         startRadius: 4, endRadius: NoopNutritionHeader.size * 0.62))
                    .shadow(color: .black.opacity(0.6), radius: 16, y: 9)
                Circle()
                    .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.16), Color.black.opacity(0.35)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    let rim = min(size.width, size.height) / 2
                    // Knurling around the rim, catching the light at the top and falling into shade below.
                    for i in 0..<160 {
                        let a = Double(i) / 160 * 2 * .pi
                        let light = 0.06 + 0.08 * max(0, -sin(a))
                        var l = Path()
                        l.move(to: CGPoint(x: c.x + cos(a) * (rim - 10), y: c.y + sin(a) * (rim - 10)))
                        l.addLine(to: CGPoint(x: c.x + cos(a) * (rim - 3), y: c.y + sin(a) * (rim - 3)))
                        ctx.stroke(l, with: .color(.white.opacity(light)), lineWidth: 1)
                    }
                    // The well's edge, and the well a shade darker than the rim.
                    let well = rim - 16
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - well, y: c.y - well, width: well * 2, height: well * 2)),
                             with: .radialGradient(Gradient(colors: [Color(hex: 0x353A40), Color(hex: 0x2B2F34)]),
                                                   center: CGPoint(x: c.x, y: c.y - well * 0.3), startRadius: 0, endRadius: well * 1.2))
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - well, y: c.y - well, width: well * 2, height: well * 2)),
                               with: .color(.black.opacity(0.35)), lineWidth: 2)
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - well + 1, y: c.y - well + 1, width: well * 2 - 2, height: well * 2 - 2)),
                               with: .color(.white.opacity(0.05)), lineWidth: 1)
                    // The dial in the well.
                    let outer = well - 8
                    for i in 0..<Self.ticks {
                        let t = Double(i) / Double(Self.ticks - 1)
                        let a = Angle.degrees(90 + (360 - Self.sweep) / 2 + Self.sweep * t).radians
                        var l = Path()
                        l.move(to: CGPoint(x: c.x + cos(a) * (outer - 11), y: c.y + sin(a) * (outer - 11)))
                        l.addLine(to: CGPoint(x: c.x + cos(a) * outer, y: c.y + sin(a) * outer))
                        ctx.stroke(l, with: .color(.white.opacity(0.09)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                        let on = max(0, min(1, lit - Double(i)))
                        if on > 0 {
                            // Rose at the start, through lavender, to blue at the goal.
                            let tone = t < 0.5 ? NoopTone.blend(0xD98AC0, 0xA48CF0, t * 2) : NoopTone.blend(0xA48CF0, 0x7FA8F5, (t - 0.5) * 2)
                            ctx.stroke(l, with: .color(tone.opacity(on)), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                        }
                        let again = max(0, min(1, overLit - Double(i)))
                        if again > 0 {
                            ctx.stroke(l, with: .color(NoopHTMLColor.warm.opacity(again)), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                        }
                    }
                }
            }
            .frame(width: NoopNutritionHeader.size, height: NoopNutritionHeader.size)
            .overlay(alignment: .bottom) {
                HStack {
                    Text("0")
                    Spacer()
                    Text(Int(goal).formatted())
                }
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                .foregroundStyle(NoopQuietInk())
                .monospacedDigit()
                .padding(.horizontal, 76)
                .padding(.bottom, 46)
            }
            .scaleEffect(drawn || still ? 1 : 0.96)
            .animation(still ? .easeOut(duration: 0.2) : .spring(duration: 0.6, bounce: 0.1), value: drawn)
            NoopKnife()
                .fill(LinearGradient(colors: [Color(hex: 0x6E737A), Color(hex: 0x4E5359)], startPoint: .top, endPoint: .bottom))
                .frame(width: 18, height: 168)
                .shadow(color: .black.opacity(0.5), radius: 3, y: 2)
                .offset(x: drawn || still ? 0 : 18)
                .opacity(drawn || still ? 1 : 0)
                .animation(still ? .easeOut(duration: 0.2) : .spring(duration: 0.7, bounce: 0.12).delay(0.14), value: drawn)
        }
    }
}

/// A dinner fork: four tines, a shoulder, a slim handle.
private struct NoopFork: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let w = r.width, h = r.height
        let tine = w * 0.12, gap = (w - 4 * tine) / 3
        for i in 0..<4 {
            let x = r.minX + CGFloat(i) * (tine + gap)
            p.addRoundedRect(in: CGRect(x: x, y: r.minY, width: tine, height: h * 0.25), cornerSize: CGSize(width: tine / 2, height: tine / 2))
        }
        // The shoulder joining the tines, narrowing into the neck.
        p.move(to: CGPoint(x: r.minX, y: r.minY + h * 0.22))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + h * 0.22))
        p.addQuadCurve(to: CGPoint(x: r.midX + w * 0.12, y: r.minY + h * 0.38), control: CGPoint(x: r.maxX, y: r.minY + h * 0.33))
        p.addLine(to: CGPoint(x: r.midX - w * 0.12, y: r.minY + h * 0.38))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + h * 0.22), control: CGPoint(x: r.minX, y: r.minY + h * 0.33))
        p.closeSubpath()
        // Handle.
        p.addRoundedRect(in: CGRect(x: r.midX - w * 0.17, y: r.minY + h * 0.36, width: w * 0.34, height: h * 0.64),
                         cornerSize: CGSize(width: w * 0.17, height: w * 0.17))
        return p
    }
}

/// A table knife: a blade with a curved spine, a bolster, a handle.
private struct NoopKnife: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let w = r.width, h = r.height
        // Blade: a straight spine on the left, the edge swelling out and curving round to a rounded tip.
        p.move(to: CGPoint(x: r.minX + w * 0.12, y: r.minY + h * 0.47))
        p.addLine(to: CGPoint(x: r.minX + w * 0.12, y: r.minY + h * 0.05))
        p.addQuadCurve(to: CGPoint(x: r.maxX - w * 0.02, y: r.minY + h * 0.12), control: CGPoint(x: r.midX + w * 0.2, y: r.minY - h * 0.01))
        p.addQuadCurve(to: CGPoint(x: r.maxX - w * 0.14, y: r.minY + h * 0.47), control: CGPoint(x: r.maxX + w * 0.05, y: r.minY + h * 0.3))
        p.closeSubpath()
        // Bolster and handle.
        p.addRoundedRect(in: CGRect(x: r.minX + w * 0.08, y: r.minY + h * 0.465, width: w * 0.84, height: h * 0.03),
                         cornerSize: CGSize(width: 1.5, height: 1.5))
        p.addRoundedRect(in: CGRect(x: r.minX + w * 0.18, y: r.minY + h * 0.5, width: w * 0.64, height: h * 0.5),
                         cornerSize: CGSize(width: w * 0.32, height: w * 0.32))
        return p
    }
}

// MARK: Aura

/// Stardust. Sparkles gather along the ring up to the share eaten, each twinkling on its own beat; the rest
/// of the ring is faint dust drifting round. A four-point star marks where the day stands, an aura glows
/// behind the number. When food goes in, the new sparkles fly in from outside and settle into place; after
/// a few seconds the dust slows to a gentle twinkle drawn twelve times a second.
private struct NoopNutritionAura: View, Animatable {
    var eaten: Double
    let goal: Double
    let burst: Int
    let still: Bool

    var animatableData: Double {
        get { eaten }
        set { eaten = newValue }
    }

    @State private var burstAt = Date.distantPast
    @State private var from = 0.0
    @State private var busy = true

    private static let count = 220
    private static let busyFor = 3.5

    /// A fixed, seeded scatter so every sparkle keeps its own place, size and beat between frames.
    private static let seeds: [(jitter: Double, size: Double, beat: Double, phase: Double, out: Double)] = (0..<count).map { i in
        func h(_ k: Int) -> Double {
            var x = UInt64(i &* 2_654_435_761 &+ k &* 40_503)
            x ^= x >> 13; x = x &* 0x5bd1e995; x ^= x >> 15
            return Double(x % 10_000) / 10_000
        }
        return (h(1) - 0.5, 1.2 + h(2) * 2.4, 0.6 + h(3) * 1.8, h(4) * 2 * .pi, h(5))
    }

    var body: some View {
        let p = goal > 0 ? eaten / goal : 0
        NoopAnimatedTimeline(minimumInterval: busy ? 1 / 60 : 1 / 12, paused: still, hero: true) { context in
            let now = context.date.timeIntervalSinceReferenceDate
            let since = context.date.timeIntervalSince(burstAt)
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let ring = min(size.width, size.height) / 2 - 16
                let lit = min(1, p), over = max(0, min(1, p - 1))
                let tone = NoopCalorieTone.of(p)
                // The aura behind the number.
                let glow = 0.16 + 0.10 * lit
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - ring * 0.8, y: c.y - ring * 0.8, width: ring * 1.6, height: ring * 1.6)),
                         with: .radialGradient(Gradient(colors: [(over > 0 ? NoopHTMLColor.warm : Color(hex: tone.bright)).opacity(glow), .clear]),
                                               center: c, startRadius: 0, endRadius: ring * 0.8))
                var layer = ctx
                layer.blendMode = .plusLighter
                // A nebula along the lit arc: the same path, wide and blurred, under the sparkles.
                if lit > 0.01 {
                    var neb = layer
                    neb.addFilter(.blur(radius: 10))
                    var arc = Path()
                    arc.addArc(center: c, radius: ring, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * lit), clockwise: false)
                    neb.stroke(arc, with: .color((over > 0 ? NoopHTMLColor.warm : Color(hex: tone.bright)).opacity(0.22)),
                               style: StrokeStyle(lineWidth: 16, lineCap: .round))
                }
                for (i, s) in Self.seeds.enumerated() {
                    let place = Double(i) / Double(Self.count)
                    let on = place <= lit
                    let second = over > 0 && place <= over
                    let drift = still ? 0 : now * (on ? 0.012 : 0.05)
                    var angle = -Double.pi / 2 + place * 2 * .pi + (on ? 0 : drift)
                    var r = ring + s.jitter * (on ? 10 : 26)
                    // Sparkles lit since the last meal fly in from outside and settle.
                    if on, place > from, !still, since < 1.6 {
                        let k = 1 - pow(1 - min(1, since / 1.6), 3)
                        r += (1 - k) * (40 + 60 * s.out)
                        angle += (1 - k) * (s.jitter * 1.4)
                    }
                    let twinkle = still ? 1 : 0.55 + 0.45 * sin(now * s.beat * 2 + s.phase)
                    let tone: Color = second ? NoopHTMLColor.warm
                        : on ? NoopTone.blend(tone.bright, tone.pale, s.out) : Color.white
                    let alpha = on ? twinkle : 0.16 + 0.12 * twinkle
                    let d = on ? s.size * 1.15 : s.size * 0.75
                    let pt = CGPoint(x: c.x + cos(angle) * r, y: c.y + sin(angle) * r)
                    layer.fill(Path(ellipseIn: CGRect(x: pt.x - d / 2, y: pt.y - d / 2, width: d, height: d)), with: .color(tone.opacity(alpha)))
                }
                // The star where the day stands.
                if lit > 0.01 {
                    let a = -Double.pi / 2 + (over > 0 ? over : lit) * 2 * .pi
                    let pt = CGPoint(x: c.x + cos(a) * ring, y: c.y + sin(a) * ring)
                    let spin = still ? 0 : now * 0.6
                    let breathe = still ? 1 : 0.85 + 0.15 * sin(now * 2.4)
                    let starTone = over > 0 ? NoopHTMLColor.warm : Color(hex: tone.pale)
                    var halo = layer
                    halo.addFilter(.blur(radius: 7))
                    halo.fill(Path(ellipseIn: CGRect(x: pt.x - 10, y: pt.y - 10, width: 20, height: 20)), with: .color(starTone.opacity(0.8)))
                    layer.fill(Self.star(at: pt, radius: 9 * breathe, spin: spin), with: .color(.white))
                }
            }
        }
        // `from` still holds where the day stood before this meal: everything past it flies in.
        .onChange(of: burst) { _, _ in stir() }
        .onAppear { stir() }
    }

    private func stir() {
        guard !still else { return }
        burstAt = Date()
        busy = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.busyFor))
            if Date().timeIntervalSince(burstAt) >= Self.busyFor - 0.05 {
                busy = false
                from = goal > 0 ? min(1, eaten / goal) : 0
            }
        }
    }

    /// A four-point star: long points up, down and across, pinched in between.
    private static func star(at c: CGPoint, radius r: Double, spin: Double) -> Path {
        var p = Path()
        for k in 0..<8 {
            let a = spin + Double(k) * .pi / 4
            let rr = k % 2 == 0 ? r : r * 0.28
            let pt = CGPoint(x: c.x + cos(a) * rr, y: c.y + sin(a) * rr)
            k == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        p.closeSubpath()
        return p
    }
}

/// Two hex colours mixed in sRGB (Color.mix is iOS 18; the app supports 17).
enum NoopTone {
    static func blend(_ a: UInt32, _ b: UInt32, _ t: Double) -> Color {
        func c(_ v: UInt32, _ shift: UInt32) -> Double { Double((v >> shift) & 0xFF) / 255 }
        let t = max(0, min(1, t))
        return Color(red: c(a, 16) + (c(b, 16) - c(a, 16)) * t,
                     green: c(a, 8) + (c(b, 8) - c(a, 8)) * t,
                     blue: c(a, 0) + (c(b, 0) - c(a, 0)) * t)
    }
}

/// The calorie looks' colour (9 Nov 2026): Nutrition's aqua while the day fills, green once it is inside the
/// goal (90 to 105 %), the existing amber past it. Green means "done" everywhere in Aura, so it is earned here.
enum NoopCalorieTone {
    struct Family { let deep: UInt32; let mid: UInt32; let bright: UInt32; let light: UInt32; let pale: UInt32 }
    static let filling = Family(deep: 0x0D6B63, mid: 0x2BB5A9, bright: 0x3CD7C9, light: 0xA8F3EB, pale: 0xD2FBF6)
    static let met = Family(deep: 0x12784B, mid: 0x1FA866, bright: 0x2ECC80, light: 0x7DF2B8, pale: 0xC9FFE6)
    static func of(_ fraction: Double) -> Family { fraction >= 0.9 ? met : filling }
}

