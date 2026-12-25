#if os(iOS)
import SwiftUI
import StrandFitness

// The Aura ring, the one visual language of progress (trophies plan U1): the open ring from the app icon, its gap at
// the top. The gap holds each unit's state: a medal's gems, the streak's flame, a chest's tier glow. This file has
// the ring itself and the small units drawn on it; the medal is in `NoopMedal.swift`.

// MARK: - Shapes

/// The open ring: a circle with a gap centred at 12 o'clock. It is drawn from the gap's right edge clockwise to its
/// left edge, so `.trim(from: 0, to: p)` fills it in the direction a clock runs, and the trim animates by itself.
struct NoopOpenRing: InsettableShape {
    /// The gap's width, in degrees.
    var gap: Double
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = max(0, min(rect.width, rect.height) / 2 - inset)
        var p = Path()
        // In SwiftUI's y-down space a growing angle turns clockwise on screen, and `clockwise: false` grows it.
        p.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: r,
                 startAngle: .degrees(-90 + gap / 2), endAngle: .degrees(270 - gap / 2), clockwise: false)
        return p
    }

    func inset(by amount: CGFloat) -> NoopOpenRing {
        var ring = self
        ring.inset += amount
        return ring
    }

    /// The gap, in degrees, that leaves `free` points of arc open between the two round caps of a stroke `line`
    /// wide on a ring of centre-line radius `radius`.
    static func gap(free: CGFloat, radius: CGFloat, line: CGFloat) -> Double {
        guard radius > 0 else { return 0 }
        return min(150, Double((free + line) / radius) * 180 / .pi)
    }
}

/// A polygon with rounded corners, from corner points in the unit square. One shape for the medal's hexagon and
/// octagon and for the record chip's octagon.
struct NoopRoundedPolygon: Shape {
    let points: [CGPoint]
    /// Corner radius as a share of the shorter side.
    var corner: CGFloat

    func path(in rect: CGRect) -> Path {
        let pts = points.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) }
        guard pts.count > 2 else { return Path() }
        let r = corner * min(rect.width, rect.height)
        var p = Path()
        let first = CGPoint(x: (pts[0].x + pts[1].x) / 2, y: (pts[0].y + pts[1].y) / 2)
        p.move(to: first)
        for i in 1...pts.count {
            p.addArc(tangent1End: pts[i % pts.count], tangent2End: pts[(i + 1) % pts.count], radius: r)
        }
        p.closeSubpath()
        return p
    }

    /// A hexagon with points left and right (flat top and bottom), as the Effort medal.
    static func hexagon(corner: CGFloat) -> NoopRoundedPolygon {
        let h: CGFloat = 0.5 - sqrt(3) / 4
        return NoopRoundedPolygon(points: [CGPoint(x: 0.25, y: h), CGPoint(x: 0.75, y: h), CGPoint(x: 1, y: 0.5),
                                           CGPoint(x: 0.75, y: 1 - h), CGPoint(x: 0.25, y: 1 - h), CGPoint(x: 0, y: 0.5)],
                                  corner: corner)
    }

    /// An octagon cut `chamfer` (a share of the height) into each corner. A regular octagon in a square is 0.293;
    /// a wide chip keeps the same cut in points, so its share is taken of the height and scaled to the width.
    static func octagon(chamfer: CGFloat, aspect: CGFloat = 1, corner: CGFloat) -> NoopRoundedPolygon {
        let cy = chamfer, cx = chamfer / max(aspect, 0.01)
        return NoopRoundedPolygon(points: [CGPoint(x: cx, y: 0), CGPoint(x: 1 - cx, y: 0), CGPoint(x: 1, y: cy),
                                           CGPoint(x: 1, y: 1 - cy), CGPoint(x: 1 - cx, y: 1), CGPoint(x: cx, y: 1),
                                           CGPoint(x: 0, y: 1 - cy), CGPoint(x: 0, y: cy)],
                                  corner: corner)
    }
}

// MARK: - Ink

/// Text and track colours for the progress units. Aura is dark-first and its tokens are light ink; the units also
/// draw on a pale field (the gallery's light column, a share card), so they pick their ink from the colour scheme.
enum NoopProgressInk {
    static func primary(_ scheme: ColorScheme) -> Color { scheme == .dark ? NoopHTMLColor.ink : Color(hex: 0x0B1620) }
    static func secondary(_ scheme: ColorScheme) -> Color { scheme == .dark ? NoopHTMLColor.copy : Color(hex: 0x4A5763) }
    static func track(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08) }
}

// MARK: - Streak ring

/// The streak: the count inside an open ring, the flame in the gap in the wearer's flame colour, and the ring filling
/// from the last rung to the next. On a +1 the count rolls like an odometer and the fill grows; any other change
/// snaps. At risk (U13a) the ring turns amber and today's part of it drains; the caller steps `atRisk` on the hour,
/// so nothing here runs on a clock.
struct NoopStreakRing: View {
    enum Size {
        /// A row or a Today strip.
        case small
        /// A card's hero.
        case card
        /// The streak moment and the share card.
        case hero

        var side: CGFloat { switch self { case .small: 64; case .card: 132; case .hero: 220 } }
        var line: CGFloat { switch self { case .small: 6; case .card: 10; case .hero: 15 } }
        var count: CGFloat { switch self { case .small: 22; case .card: 46; case .hero: 76 } }
        var flame: CGFloat { switch self { case .small: 16; case .card: 26; case .hero: 40 } }
    }

    let count: Int
    /// The rung the run passed last (0 before the first) and the one it reaches next.
    let lastRung: Int
    let nextRung: Int
    var skin: NoopFlameSkin = .ember
    /// Set from 18:00 when today is not worn yet: the share of today's ring still left, 1 down to 0.
    var atRisk: Double?
    var size: Size = .card

    @Environment(\.colorScheme) private var scheme
    /// What the odometer shows: it rolls from `from` to `shown`. Both change only in `onChange`, so the first pass
    /// after a new count still draws the old one and the roll starts from it.
    @State private var from: Int
    @State private var shown: Int
    @State private var rolled: Bool

    /// `rollingFrom` rolls the count in from that number when the ring first appears (the streak moment); nil shows
    /// `count` at once. A count on a rung reads as a full ring when the caller passes that rung as `nextRung`.
    init(count: Int, lastRung: Int, nextRung: Int, skin: NoopFlameSkin = .ember, atRisk: Double? = nil,
         size: Size = .card, rollingFrom: Int? = nil) {
        self.count = count; self.lastRung = lastRung; self.nextRung = nextRung
        self.skin = skin; self.atRisk = atRisk; self.size = size
        _from = State(initialValue: rollingFrom ?? count)
        _shown = State(initialValue: count)
        _rolled = State(initialValue: rollingFrom == nil)
    }

    /// One day's share of the way between the rungs.
    private var daySpan: Double { 1 / Double(max(1, nextRung - lastRung)) }
    private var progress: Double { min(1, max(0, Double(count - lastRung) * daySpan)) }

    var body: some View {
        let side = size.side, line = size.line
        let radius = side / 2 - line / 2
        let gap = NoopOpenRing.gap(free: size.flame * 0.9, radius: radius, line: line)
        let ring = NoopOpenRing(gap: gap).inset(by: line / 2)
        let stroke = StrokeStyle(lineWidth: line, lineCap: .round)
        // At risk the run's own colours give way to one plain amber, track included, so the state reads at a glance.
        let fill = atRisk == nil ? skin.outer : [NoopHTMLColor.amber]
        let today = atRisk.map { min(1, progress + daySpan * max(0, min(1, $0))) } ?? progress

        ZStack {
            ZStack {
                ring.stroke(atRisk == nil ? NoopProgressInk.track(scheme) : NoopHTMLColor.amber.opacity(0.14), style: stroke)
                if let atRisk, atRisk > 0 {
                    // Today's part, still to wear: the same amber, quieter, shrinking each hour.
                    ring.trim(from: progress, to: today)
                        .stroke(NoopHTMLColor.amber.opacity(0.45), style: stroke)
                }
                if count > 0 {
                    ring.trim(from: 0, to: max(progress, 0.001))
                        .stroke(LinearGradient(colors: [fill[0], fill[fill.count - 1]], startPoint: .top, endPoint: .bottom), style: stroke)
                }
            }
            // The fill's own timing; the flame and the count keep theirs.
            .noopAnimation(NoopMotion.driftLonger, value: progress)
            .noopAnimation(NoopMotion.driftLonger, value: atRisk)
            flame.offset(y: -radius)
            counter
        }
        .frame(width: side, height: side)
        .onChange(of: count) { old, new in
            var quiet = Transaction()
            quiet.disablesAnimations = true
            guard new == old + 1 else {
                withTransaction(quiet) { from = new; shown = new; rolled = true }
                return
            }
            // Re-arm at the old count without motion, then roll on the next turn of the run loop.
            withTransaction(quiet) { from = old; shown = new; rolled = false }
            Task { rolled = true }
        }
        .task {
            guard !rolled else { return }
            try? await Task.sleep(for: .milliseconds(350))
            rolled = true
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(count)-day streak"))
        .accessibilityValue(accessibilityValue)
    }

    @ViewBuilder
    private var flame: some View {
        if count > 0 {
            NoopTierFlame(skin: skin, size: size.flame)
        } else {
            Image(systemName: "flame")
                .font(.system(size: size.flame * 0.62, weight: .semibold))
                .foregroundStyle(NoopProgressInk.secondary(scheme).opacity(0.6))
        }
    }

    private var counter: some View {
        VStack(spacing: 0) {
            NoopStreakOdometer(from: from, to: shown, rolled: rolled, size: size.count, tracking: -size.count * 0.04)
                .foregroundStyle(NoopProgressInk.primary(scheme))
            if size != .small {
                Text("day streak")
                    .font(NoopHTMLFont.sans(size == .hero ? NoopType.caption : NoopType.eyebrow))
                    .foregroundStyle(NoopProgressInk.secondary(scheme))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: size.side - size.line * 2 - NoopSpace.xs)
        .offset(y: size.side * 0.03)
    }

    private var accessibilityValue: Text {
        if atRisk != nil { return Text("At risk. Wear your band today to keep it.") }
        if count == 0 { return Text("Wear your band today to start a streak.") }
        let left = max(0, nextRung - count)
        return left == 1 ? Text("1 more day to \(nextRung)") : Text("\(left) more days to \(nextRung)")
    }
}

// MARK: - Chest ring

/// A chest as a mark: a small open ring whose gap glows in the chest's tier colour. Drawing only (VoiceOver skips
/// shapes); the badge and the waiting dot name it.
struct NoopChestRing: View {
    let tier: RewardChest.Tier
    var size: CGFloat = 16

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let line = max(1.5, size * 0.15)
        let radius = size / 2 - line / 2
        let glow = tier.color
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [glow.opacity(0.85), glow.opacity(0)], center: .center,
                                     startRadius: 0, endRadius: size * 0.42))
                .frame(width: size * 0.84, height: size * 0.84)
                .offset(y: -radius)
            NoopOpenRing(gap: NoopOpenRing.gap(free: size * 0.22, radius: radius, line: line))
                .inset(by: line / 2)
                .stroke(NoopProgressInk.primary(scheme).opacity(0.78), style: StrokeStyle(lineWidth: line, lineCap: .round))
            Circle()
                .fill(glow)
                .frame(width: line * 1.25, height: line * 1.25)
                .offset(y: -radius)
        }
        .frame(width: size, height: size)
    }
}

/// A chest's label: its ring and "Rare chest".
struct NoopChestBadge: View {
    let tier: RewardChest.Tier
    /// The rarity word alone, for a tight row: the ring already says chest.
    var compact = false

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: NoopSpace.xs) {
            NoopChestRing(tier: tier, size: 16)
            Text(compact ? tier.label : String(localized: "\(tier.label) chest"))
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(NoopProgressInk.primary(scheme))
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .padding(.horizontal, NoopSpace.s)
        .frame(minHeight: 30)
        .background(Capsule().fill(NoopProgressInk.primary(scheme).opacity(0.07)))
        .overlay(Capsule().strokeBorder(tier.color.opacity(0.45), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(tier.label) chest"))
    }
}

/// A chest waiting to be opened: the ring alone, small, beside whatever earned it. Still; it never pulses.
struct NoopChestDot: View {
    let tier: RewardChest.Tier

    var body: some View {
        NoopChestRing(tier: tier, size: 14)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(tier.label) chest waiting"))
    }
}
#endif
