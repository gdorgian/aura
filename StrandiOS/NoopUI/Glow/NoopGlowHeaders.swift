import SwiftUI

// MARK: - Glow's headers
//
// Today and Recovery wear a round dial with the score as a ring of dots, Sleep a ring of ticks, Strain a ruler. All of
// them draw in once and then stand still. Everything they draw stays inside their frame, also while it draws in. They are
// Glow's on every page, so each turns Outline off for what it draws.

/// The dial: dots around it light up to the score in the score's own colour. On Today the day's 24 hours stand inside
/// them, with a lime hand at now.
struct NoopGlowDial: View {
    /// 0…100; nil when not measured.
    let recovery: Double?
    /// The hour of the day, 0..<24; nil draws no hours.
    var hour: Double? = nil
    var side: CGFloat = 264

    private var color: Color {
        recovery.map { NoopHeroFamily.glow.dayColor(.recovery, $0) } ?? NoopHTMLColor.faint
    }

    var body: some View {
        let topic = NoopGlowTopic.energy
        ZStack {
            Circle().fill(RadialGradient(stops: [.init(color: Color(hex: 0x120810), location: 0), .init(color: Color(hex: 0x1B0A15), location: 0.45),
                                                 .init(color: topic.hues.edge.opacity(recovery == nil ? 0.25 : 0.95), location: 1)],
                                         center: UnitPoint(x: 0.5, y: 0.56), startRadius: 0, endRadius: side * 0.62))
                .overlay(Circle().strokeBorder(LinearGradient(colors: [topic.bright.opacity(0.5), topic.bright.opacity(0.1)],
                                                              startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
            NoopSlotClock(continuous: false) { _, reveal in
                Canvas { context, size in draw(&context, size, reveal: reveal) }
            }
            if hour != nil { hours }
            VStack(spacing: NoopSpace.s) {
                Text("Recovery").font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: side * 0.46)
                NoopDotText(text: recovery.map { "\(Int($0.rounded()))" } ?? "—", pitch: 7)
                    .foregroundStyle(recovery == nil ? NoopHTMLColor.faint : NoopHTMLColor.ink)
                Text(verbatim: recovery == nil ? " " : "%").font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
            }
        }
        .frame(width: side, height: side)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Recovery"))
        .accessibilityValue(Text(recovery.map { String(localized: "\(Int($0.rounded())) percent") } ?? String(localized: "not scored yet")))
    }

    private static let dots = 60

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, reveal: Double) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2), outer = min(size.width, size.height) / 2 - 13
        let lit = (recovery ?? 0) / 100 * Double(Self.dots) * reveal
        for i in 0..<Self.dots {
            let a = Double(i) / Double(Self.dots) * 2 * .pi - .pi / 2
            let on = recovery != nil && Double(i) < lit.rounded()
            let r: CGFloat = on ? 3.4 : 1.8
            context.fill(Path(ellipseIn: CGRect(x: c.x + cos(a) * outer - r, y: c.y + sin(a) * outer - r, width: 2 * r, height: 2 * r)),
                         with: .color(on ? color : .white.opacity(0.34)))
        }
        guard let hour else { return }
        let rim = outer - 13
        for i in 0..<96 where i % 4 == 0 || i % 4 == 2 {
            let a = Double(i) / 96 * 2 * .pi - .pi / 2
            let whole = i % 4 == 0
            tick(&context, c, a, rim, whole ? 9 : 5, whole ? 1.4 : 1, .white.opacity(whole ? 0.5 : 0.26))
        }
        tick(&context, c, hour / 24 * reveal * 2 * .pi - .pi / 2, rim + 3, 17, 3, NoopGlowColor.now)
    }

    private func tick(_ context: inout GraphicsContext, _ c: CGPoint, _ a: Double, _ r: CGFloat, _ length: CGFloat, _ width: CGFloat, _ color: Color) {
        var p = Path()
        p.move(to: CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r))
        p.addLine(to: CGPoint(x: c.x + cos(a) * (r - length), y: c.y + sin(a) * (r - length)))
        context.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    private var hours: some View {
        ForEach([0, 6, 12, 18], id: \.self) { h in
            let a = Double(h) / 24 * 2 * .pi - .pi / 2
            Text(verbatim: "\(h)").font(NoopHTMLFont.sans(11, weight: .medium)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .offset(x: cos(a) * (side / 2 - 46), y: sin(a) * (side / 2 - 46))
        }
    }
}

/// Today's header in Glow: the dial, and strain and sleep as two tiles under it.
struct NoopGlowHeader: View {
    let values: NoopRingValues
    /// The hour now; nil on a past day, whose dial has no hand.
    var hour: Double?
    var sleepNeedMin: Double?
    var open: (NoopCircle) -> Void = { _ in }

    private var sleepFill: Double {
        if let m = values.sleepMinutes, let need = sleepNeedMin, need > 0 { return min(1, m / need) }
        return values.sleepFill
    }

    var body: some View {
        VStack(spacing: NoopSpace.m) {
            Button { open(.recovery) } label: { NoopGlowDial(recovery: values.recovery, hour: hour, side: 280) }
                .buttonStyle(NoopHTMLPressStyle())
                .noopCircleMenu(nil, recoveryFixed: true)
            if values.recovery == nil, let gap = values.recoveryGap { NoopRecoveryGapLine(gap: gap) }
            else if let drift = values.recoveryDrift { NoopRecoveryGapLine(text: drift) }
            HStack(spacing: NoopSpace.cardGap) {
                place(.strain)
                place(.sleep)
            }
            .buttonStyle(NoopHTMLPressStyle())
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .environment(\.noopOutline, false).environment(\.noopNeon, nil)
    }

    @ViewBuilder private func place(_ place: NoopRingMetric) -> some View {
        let circle = values.circles[place], text = values.text(circle)
        Button { open(circle) } label: {
            switch circle {
            case .strain:
                tile("Strain", text ?? "—", .move, fill: values.strainFill,
                     color: values.strain.map { NoopHeroFamily.glow.dayColor(.strain, $0) } ?? NoopHTMLColor.faint, aim: values.strainTarget)
            case .sleep:
                tile("Sleep", text ?? "—", .night, fill: sleepFill, color: NoopGlowTopic.night.bright, aim: nil)
            case let other:
                tile(LocalizedStringKey(other.title), text ?? "—", other == .energy ? .energy : other == .food ? .move : .breath,
                     fill: values.fill(other), color: values.tint(other) ?? NoopHTMLColor.faint, aim: nil)
            }
        }
        .accessibilityLabel(Text(verbatim: circle.name))
        .accessibilityValue(Text(verbatim: NoopOutlineHeader.spoken(circle, text, "", word: values.word(circle), target: nil)))
        .noopCircleMenu(place, recoveryFixed: true)
    }

    private func tile(_ title: LocalizedStringKey, _ figure: String, _ topic: NoopGlowTopic, fill: Double, color: Color,
                      aim: ClosedRange<Double>?) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text(title).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                .lineLimit(1).minimumScaleFactor(0.8)
            NoopDotFigure(text: figure, pitch: 3.6).foregroundStyle(figure == "—" ? NoopHTMLColor.faint : NoopHTMLColor.ink)
            NoopGlowDotLine(fill: fill, color: color, aim: aim)
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { NoopGlowSurface(topic: topic) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
    }
}

/// Sleep's header: a ring of ticks lit to the sleep score in its own colour, and when the night began, how long it
/// was and when it ended.
struct NoopGlowSleepHero: View {
    /// 0…1; nil on a day without a night.
    let score: Double?
    let fellAsleep: String?
    let slept: String?
    let woke: String?

    private static let ticks = 72
    private var color: Color { score.map { NoopHeroFamily.glow.dayColor(.sleep, $0 * 100) } ?? NoopHTMLColor.faint }

    var body: some View {
        VStack(spacing: NoopSpace.l) {
            ZStack {
                NoopSlotClock(continuous: false) { _, reveal in
                    Canvas { context, size in draw(&context, size, reveal: reveal) }
                }
                VStack(spacing: NoopSpace.s) {
                    Text("Sleep score").font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.7).frame(maxWidth: 120)
                    NoopDotText(text: score.map { "\(Int(($0 * 100).rounded()))" } ?? "—", pitch: 7)
                        .foregroundStyle(score == nil ? NoopHTMLColor.faint : NoopHTMLColor.ink)
                    Text(verbatim: " ").font(NoopHTMLFont.sans(NoopType.footnote)).accessibilityHidden(true)
                }
            }
            .frame(width: 236, height: 236)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Sleep score"))
            .accessibilityValue(Text(score.map { "\(Int(($0 * 100).rounded()))" } ?? String(localized: "no sleep recorded")))
            HStack(alignment: .top, spacing: NoopSpace.xs) {
                part("Fell asleep", fellAsleep)
                part("Asleep", slept)
                part("Woke up", woke)
            }
        }
        .padding(.horizontal, NoopSpace.m)
        .padding(.vertical, 22)
        .frame(maxWidth: .infinity)
        .background { NoopGlowSurface(topic: .night, strong: true) }
        .environment(\.noopOutline, false).environment(\.noopNeon, nil)
    }

    private func part(_ title: LocalizedStringKey, _ figure: String?) -> some View {
        VStack(spacing: NoopSpace.xs) {
            Text(title).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                .lineLimit(1).minimumScaleFactor(0.7)
            NoopDotFigure(text: figure ?? "—", pitch: 2.7, unit: NoopType.eyebrow)
                .foregroundStyle(figure == nil ? NoopHTMLColor.faint : NoopHTMLColor.ink)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, reveal: Double) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2), outer = min(size.width, size.height) / 2 - 2
        let lit = Int(((score ?? 0) * Double(Self.ticks) * reveal).rounded())
        for i in 0..<Self.ticks {
            let a = Double(i) / Double(Self.ticks) * 2 * .pi - .pi / 2
            var p = Path()
            p.move(to: CGPoint(x: c.x + cos(a) * outer, y: c.y + sin(a) * outer))
            p.addLine(to: CGPoint(x: c.x + cos(a) * (outer - 17), y: c.y + sin(a) * (outer - 17)))
            context.stroke(p, with: .color(i < lit ? color : NoopGlowColor.unlit), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        // A thin ring of dots inside the ticks.
        for i in 0..<90 {
            let a = Double(i) / 90 * 2 * .pi, r = outer - 30
            context.fill(Path(ellipseIn: CGRect(x: c.x + cos(a) * r - 0.7, y: c.y + sin(a) * r - 0.7, width: 1.4, height: 1.4)),
                         with: .color(.white.opacity(0.3)))
        }
    }
}

/// Strain's header: the figure over a ruler of the whole scale, with the day's aim standing taller and, today, a lime
/// mark at now.
struct NoopGlowStrainHero: View {
    let score: NoopHeroScore
    var isToday: Bool

    private static let ticks = 61
    private var color: Color { score.text == nil ? NoopHTMLColor.faint : NoopHeroFamily.glow.dayColor(.strain, score.fill * 100) }

    var body: some View {
        VStack(spacing: NoopSpace.l) {
            VStack(spacing: NoopSpace.s) {
                Text("Strain").font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                NoopDotText(text: score.text ?? "—", pitch: 8).foregroundStyle(score.text == nil ? NoopHTMLColor.faint : NoopHTMLColor.ink)
            }
            VStack(spacing: NoopSpace.xs) {
                NoopSlotClock(continuous: false) { _, reveal in
                    Canvas { context, size in draw(&context, size, reveal: reveal) }
                }
                .frame(height: 58)
                .flipsForRightToLeftLayoutDirection(true)
                HStack(alignment: .firstTextBaseline) {
                    if isToday, let text = score.text { Text("Now \(text)") }
                    Spacer(minLength: NoopSpace.xs)
                    if let aim = score.targetText { Text("Target \(aim)") }
                }
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .background { NoopGlowSurface(topic: .move, strong: true) }
        .environment(\.noopOutline, false).environment(\.noopNeon, nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Strain"))
        .accessibilityValue(Text([score.text ?? String(localized: "none yet"), score.targetText.map { String(localized: "Target \($0)") }]
            .compactMap { $0 }.joined(separator: ", ")))
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, reveal: Double) {
        let inset: CGFloat = 3, middle = size.height / 2
        func x(_ part: Double) -> CGFloat { inset + CGFloat(part) * (size.width - 2 * inset) }
        let reached = score.fill * reveal
        for i in 0..<Self.ticks {
            let at = Double(i) / Double(Self.ticks - 1)
            let inAim = score.target?.contains(at) ?? false
            let half: CGFloat = inAim ? 15 : 9
            var p = Path()
            p.move(to: CGPoint(x: x(at), y: middle - half)); p.addLine(to: CGPoint(x: x(at), y: middle + half))
            context.stroke(p, with: .color(score.text != nil && reached > 0 && at <= reached ? color : inAim ? .white.opacity(0.75) : NoopGlowColor.unlit),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        guard isToday, score.text != nil else { return }
        let now = CGRect(x: x(reached) - 2, y: 2, width: 4, height: size.height - 4)
        context.fill(Path(roundedRect: now, cornerRadius: 2), with: .color(NoopGlowColor.now))
    }
}

/// The colour behind a Glow page's title: still light from the top edge, gone where the first card starts.
struct NoopGlowBackdrop: View {
    let topic: NoopGlowTopic
    var height: CGFloat = 460

    var body: some View {
        let hues = topic.hues
        ZStack {
            RadialGradient(colors: [hues.edge.opacity(0.62), .clear], center: UnitPoint(x: 0.12, y: 0.16), startRadius: 0, endRadius: 280)
            RadialGradient(colors: [hues.lean.opacity(0.5), .clear], center: UnitPoint(x: 0.92, y: 0.04), startRadius: 0, endRadius: 300)
        }
        .mask(LinearGradient(colors: [.white, .white, .clear], startPoint: .top, endPoint: .bottom))
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .noopStretchesOnPull(height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
