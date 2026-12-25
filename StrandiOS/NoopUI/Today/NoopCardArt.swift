#if os(iOS)
import StrandDesign
import SwiftUI
import WhoopStore

extension NoopTodayCard {
    /// An activity Aura spotted, from its row.
    @MainActor static func activity(_ row: WorkoutRow, sport: String) -> NoopTodayCard {
        .spottedActivity(symbol: NoopFitnessCardioLive.symbol(for: sport),
                         start: Date(timeIntervalSince1970: TimeInterval(row.startTs)).formatted(date: .omitted, time: .shortened),
                         kcal: row.energyKcal, avgHr: row.avgHr, minutes: (row.endTs - row.startTs) / 60)
    }
}

/// The picture behind the card (`NoopCardArt`): as big as the card, cropped by its edges, faded out under the words.
/// All drawn here, still: no timeline, nothing that moves. Hidden from
/// VoiceOver; the card's words say everything.
struct NoopCardArtBand: View, Equatable {
    let art: NoopCardArt
    let tint: Color

    /// The reveal's dial, large, rising from the card's foot on the trailing side.
    static let dial: CGFloat = 130

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = max(g.size.height, 1)
            ZStack(alignment: .topLeading) {
                switch art {
                case .reveal(let symbol):
                    // The dial rising from the card's foot on the trailing side, its lower part under the edge, clear of the arrow.
                    reveal(symbol, at: CGPoint(x: w - 120, y: h - 4), in: g.size)
                        .mask(Self.cornerFade(CGPoint(x: w - 120, y: h - 4), in: g.size, solid: 80, to: 230))
                case .night:
                    NoopNightScene().mask(Self.fadeOut(solid: (NoopNightScene.horizon + 10) / h, to: (NoopNightScene.horizon + 70) / h))
                case .svea(let color): svea(color).mask(Self.fadeOut(solid: 0.15, to: 0.6))
                case .activity(let tiles):
                    // The tiles along the card's foot, cut by its edge, left of the arrow.
                    ZStack(alignment: .bottomTrailing) {
                        activityGlow
                        NoopActivityTiles(tiles: tiles, tint: tint)
                            .frame(width: CGFloat(tiles.count) * 68)
                            .padding(.bottom, -10).padding(.trailing, 58)
                    }
                    .frame(width: w, height: h, alignment: .bottomTrailing)
                    .mask(Self.cornerFade(CGPoint(x: w - 120, y: h), in: g.size, solid: 120, to: 260))
                case .gauge(let fraction, let value, let symbol):
                    NoopBodyGauge(fraction: fraction, value: value, symbol: symbol, tint: tint, centre: CGPoint(x: w - 120, y: h + 6))
                        .mask(Self.cornerFade(CGPoint(x: w - 120, y: h - 20), in: g.size, solid: 90, to: 240))
                case .flight(let symbol): NoopFlightArc(symbol: symbol, tint: tint).opacity(0.8)
                case .weather: NoopDaySkyBand().mask(Self.fadeOut(solid: 0.3, to: 0.95))
                case .capsules(let colors):
                    // Left of the arrow, their lower halves under the card's edge.
                    capsules(colors, at: CGPoint(x: w - 180, y: h + 40))
                        .mask(Self.cornerFade(CGPoint(x: w - 180, y: h), in: g.size, solid: 50, to: 220))
                case .powder:
                    powder(at: CGPoint(x: w - 190, y: h - 30))
                        .mask(Self.cornerFade(CGPoint(x: w - 190, y: h), in: g.size, solid: 60, to: 230))
                case .themes:
                    // As the activity's tiles: along the foot, cut by its edge, left of the arrow.
                    HStack(spacing: 6) {
                        ForEach([NoopHeroFamily.dials, .glance, .glow], id: \.self) { family in
                            NoopThemeMiniature(family: family)
                                .frame(width: 110, height: 132)
                                .clipShape(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 1))
                                .scaleEffect(0.6)
                                .frame(width: 66, height: 79)
                        }
                    }
                    .padding(.bottom, -10).padding(.trailing, 58)
                    .frame(width: w, height: h, alignment: .bottomTrailing)
                    .mask(Self.cornerFade(CGPoint(x: w - 120, y: h), in: g.size, solid: 120, to: 260))
                }
            }
            .frame(width: w, height: h, alignment: .topLeading)
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Full strength down to `solid` of the card's height, then fading out by `to`.
    static func fadeOut(solid: CGFloat, to end: CGFloat) -> LinearGradient {
        LinearGradient(stops: [.init(color: .black, location: solid),
                               .init(color: .black.opacity(0.6), location: (solid + end) / 2),
                               .init(color: .clear, location: end)],
                       startPoint: .top, endPoint: .bottom)
    }

    /// Full strength round a picture's centre at the card's trailing foot, fading out towards the words: the picture
    /// keeps its corner and the words read over the glass.
    static func cornerFade(_ centre: CGPoint, in size: CGSize, solid: CGFloat, to end: CGFloat) -> some View {
        RadialGradient(stops: [.init(color: .black, location: 0),
                               .init(color: .black, location: solid / end),
                               .init(color: .black.opacity(0.35), location: (solid / end + 1) / 2),
                               .init(color: .clear, location: 1)],
                       center: UnitPoint(x: centre.x / max(size.width, 1), y: centre.y / max(size.height, 1)),
                       startRadius: 0, endRadius: end)
    }

    // MARK: Capsules

    /// Up to three capsules fanned out round `centre`, the lower ends under the card's edge.
    private func capsules(_ colors: [Color], at centre: CGPoint) -> some View {
        let shown = colors.isEmpty ? [tint] : Array(colors.prefix(3))
        let angles: [Double] = shown.count == 1 ? [18] : shown.count == 2 ? [-14, 22] : [-28, 6, 36]
        return ZStack {
            ForEach(shown.indices, id: \.self) { i in
                NoopCapsuleShape(color: shown[i], height: 130)
                    .rotationEffect(.degrees(angles[i]), anchor: .bottom)
                    .offset(x: CGFloat(i - shown.count / 2) * 34)
            }
        }
        .opacity(0.8)
        .position(x: centre.x, y: centre.y - 65)
    }

    /// A tilted clear glass plate on the dark card: three thick, soft lines of powder with grains strayed round
    /// them, a small heap at one end, and a plain single-edge blade beside them. Drawn once, no motion.
    private func powder(at centre: CGPoint) -> some View {
        let plate = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return ZStack {
            // Glass: barely there, an edge that catches the light along the top and left.
            plate.fill(.white.opacity(0.05))
            plate.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08), .white.opacity(0.2)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2)
            plate.inset(by: 5).strokeBorder(.white.opacity(0.06), lineWidth: 1)
            Canvas { ctx, size in
                var seed: UInt64 = 0x2545_F491_4F6C_DD1D
                func next() -> CGFloat {
                    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    return CGFloat(seed >> 33) / CGFloat(UInt32.max >> 1)
                }
                func grain(_ p: CGPoint, _ r: CGFloat, _ alpha: CGFloat) {
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
                             with: .color(.white.opacity(alpha)))
                }
                let left = size.width / 2 - 70, length: CGFloat = 132
                // Three chunky lines: a soft body, then grains packed along it so the edges are ragged.
                for line in 0..<3 {
                    let y = size.height / 2 - 4 + CGFloat(line - 1) * 30
                    var body = ctx
                    body.addFilter(.blur(radius: 2.5))
                    body.fill(Path(roundedRect: CGRect(x: left, y: y - 6, width: length, height: 12), cornerRadius: 6),
                              with: .color(.white.opacity(0.75)))
                    for _ in 0..<160 {
                        let along = next() * length, off = (next() + next() - 1) * 8
                        grain(CGPoint(x: left + along, y: y + off), 0.8 + next() * 1.6, 0.25 + next() * 0.45)
                    }
                }
                // The heap at the left end: denser in the middle, its foot spreading out.
                let heap = CGPoint(x: left - 26, y: size.height / 2 + 2)
                var soft = ctx
                soft.addFilter(.blur(radius: 6))
                soft.fill(Path(ellipseIn: CGRect(x: heap.x - 24, y: heap.y - 18, width: 48, height: 36)),
                          with: .color(.white.opacity(0.8)))
                for _ in 0..<220 {
                    let angle = next() * 2 * .pi, dist = pow(next(), 1.6) * 30
                    grain(CGPoint(x: heap.x + cos(angle) * dist, y: heap.y + sin(angle) * dist * 0.75),
                          0.7 + next() * 1.4, 0.2 + (1 - dist / 30) * 0.6)
                }
                // Strays over the glass.
                for _ in 0..<90 {
                    grain(CGPoint(x: next() * size.width, y: next() * size.height), 0.5 + next() * 0.9, 0.1 + next() * 0.3)
                }
            }
            .blur(radius: 0.5)
            .blendMode(.screen)
            blade
                .rotationEffect(.degrees(24))
                .offset(x: 92, y: -30)
        }
        .frame(width: 270, height: 150)
        .rotationEffect(.degrees(-10))
        .opacity(0.85)
        .position(x: centre.x, y: centre.y)
    }

    /// A plain single-edge blade: a steel body with a slot, a folded spine along the top, a bright cutting edge.
    private var blade: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 2)
                .fill(LinearGradient(colors: [Color(white: 0.78), Color(white: 0.45), Color(white: 0.7)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(alignment: .center) {
                    Capsule().fill(Color(white: 0.08)).frame(width: 30, height: 5).offset(y: 3)
                }
                .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.85)).frame(height: 1) }
            RoundedRectangle(cornerRadius: 1.5)
                .fill(LinearGradient(colors: [Color(white: 0.35), Color(white: 0.2)], startPoint: .top, endPoint: .bottom))
                .frame(height: 7)
        }
        .frame(width: 74, height: 30)
        .opacity(0.8)
    }

    // MARK: Reveal

    private func reveal(_ symbol: String?, at dial: CGPoint, in size: CGSize) -> some View {
        let centre = UnitPoint(x: dial.x / max(size.width, 1), y: dial.y / max(size.height, 1))
        return ZStack(alignment: .topLeading) {
            // A pastel wash of soft lights round the dial.
            ZStack {
                RadialGradient(colors: [Color(hex: 0xF4B8D4).opacity(0.6), .clear], center: .topLeading,
                               startRadius: 0, endRadius: size.width * 0.5)
                RadialGradient(colors: [Color(hex: 0xA9C8F5).opacity(0.6), .clear], center: .topTrailing,
                               startRadius: 0, endRadius: size.width * 0.6)
                RadialGradient(colors: [Color(hex: 0xC7B5F2).opacity(0.8), Color(hex: 0xC7B5F2).opacity(0.2), .clear],
                               center: centre, startRadius: 0, endRadius: Self.dial * 1.1)
            }
            NoopRevealSparkles(centre: CGPoint(x: dial.x, y: dial.y - 10))
            NoopRevealDial(symbol: symbol, tint: tint)
                .frame(width: Self.dial, height: Self.dial)
                .position(dial)
        }
    }

    // MARK: Activity

    /// The card's colour glowing up from under the tiles; the tiles themselves sit in the card's words.
    private var activityGlow: some View {
        GeometryReader { g in
            RadialGradient(colors: [tint.opacity(0.4), tint.opacity(0.1), .clear],
                           center: UnitPoint(x: 0.3, y: 1), startRadius: 0, endRadius: g.size.width * 0.75)
        }
    }

    // MARK: Night

    /// A still band of Aura's own sky over a dark land; the land fades into the glass under the message.
    private var night: some View { NoopNightScene() }

    // MARK: Svea

    /// Her colour washed in from the leading corner and the top: a note, so no picture.
    private func svea(_ color: Color) -> some View {
        GeometryReader { g in
            ZStack {
                RadialGradient(colors: [color.opacity(0.5), color.opacity(0.15), .clear], center: .topLeading,
                               startRadius: 0, endRadius: g.size.width * 0.75)
                LinearGradient(colors: [color.opacity(0.25), .clear], startPoint: .top, endPoint: .bottom)
            }
        }
    }
}

/// The activity's tiles: two or three large glass tiles side by side, a symbol over a number each, along the card's
/// foot.
struct NoopActivityTiles: View {
    let tiles: [NoopCardArt.Tile]
    let tint: Color

    static let height: CGFloat = 78

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
                tileView(tile)
            }
        }
        .frame(height: Self.height)
        .accessibilityHidden(true)
    }

    private func tileView(_ tile: NoopCardArt.Tile) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(spacing: 4) {
            Image(systemName: tile.symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(tint)
            if let text = tile.text {
                Text(verbatim: text)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.06)],
                                              startPoint: .top, endPoint: .bottom)))
        .background(shape.fill(Color(hex: 0x1A1F26).opacity(0.5)))
        .overlay(shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.5), tint.opacity(0.3)],
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
    }
}

/// A flight across the whole card: a dotted arc rising from a ring low on the leading side (where you were) to a lit
/// dot at the top trailing corner (where you are), the symbol riding it above the title, over a dusk glow. Drawn soft,
/// so the title and message read over it.
private struct NoopFlightArc: View {
    let symbol: String
    let tint: Color

    /// Where the symbol rides the arc (0...1).
    private static let ride = 0.8

    /// The arc's start, control point and end in a card `size`.
    private static func curve(_ size: CGSize) -> (a: CGPoint, c: CGPoint, b: CGPoint) {
        (CGPoint(x: size.width * 0.07, y: size.height * 0.62), CGPoint(x: size.width * 0.5, y: -size.height * 0.12),
         CGPoint(x: size.width - 26, y: 12))
    }

    /// A point on the arc (a quadratic curve) at `t`.
    private static func point(_ t: Double, in size: CGSize) -> CGPoint {
        let (a, c, b) = curve(size)
        let u = 1 - t
        return CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x, y: u * u * a.y + 2 * u * t * c.y + t * t * b.y)
    }

    var body: some View {
        GeometryReader { g in
            let at = Self.point(Self.ride, in: g.size), next = Self.point(Self.ride + 0.02, in: g.size)
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    let (a, c, b) = Self.curve(size)
                    // A dusk glow across the top of the card, warm on the trailing side where you are.
                    context.fill(Path(CGRect(origin: .zero, size: size)),
                                 with: .linearGradient(Gradient(colors: [tint.opacity(0.32), tint.opacity(0.08), .clear]),
                                                       startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height * 0.8)))
                    context.fill(Path(CGRect(origin: .zero, size: size)),
                                 with: .radialGradient(Gradient(colors: [Color(hex: 0xF0A878).opacity(0.3), .clear]),
                                                       center: b, startRadius: 0, endRadius: size.width * 0.45))
                    var arc = Path()
                    arc.move(to: a)
                    arc.addQuadCurve(to: b, control: c)
                    context.stroke(arc, with: .color(.white.opacity(0.4)),
                                   style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 7]))
                    // Where you were: a ring. Where you are: a lit dot with a halo.
                    context.stroke(Path(ellipseIn: CGRect(x: a.x - 5, y: a.y - 5, width: 10, height: 10)),
                                   with: .color(.white.opacity(0.45)), lineWidth: 2)
                    context.fill(Path(ellipseIn: CGRect(x: b.x - 16, y: b.y - 16, width: 32, height: 32)),
                                 with: .radialGradient(Gradient(colors: [tint.opacity(0.8), .clear]), center: b,
                                                       startRadius: 0, endRadius: 16))
                    context.fill(Path(ellipseIn: CGRect(x: b.x - 5, y: b.y - 5, width: 10, height: 10)), with: .color(.white))
                }
                // The traveller on the arc, turned along it for a plane; soft, as the title may run under it.
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white.opacity(0.55))
                    .rotationEffect(symbol == "airplane" ? .radians(atan2(next.y - at.y, next.x - at.x)) : .zero)
                    .position(at)
            }
        }
    }
}

/// The morning sky Aura draws behind Today, still, across the whole card: its colours, a sun with a glow high on the
/// trailing side and two soft clouds, drawn translucent so the title reads over them.
private struct NoopDaySkyBand: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width
            let noon = NoopWeatherSky.lightSky(.noon)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(stops: [.init(color: Color(hex: noon[0]), location: 0),
                                 .init(color: Color(hex: noon[2]), location: 0.5)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            // High on the trailing side, the sun half over the card's top edge, so it sits above the title.
            let sun = CGPoint(x: w - 48, y: 6)
            context.fill(Path(ellipseIn: CGRect(x: sun.x - 70, y: sun.y - 70, width: 140, height: 140)),
                         with: .radialGradient(Gradient(colors: [Color(hex: 0xFFE7A8).opacity(0.55), .clear]),
                                               center: sun, startRadius: 0, endRadius: 70))
            context.fill(Path(ellipseIn: CGRect(x: sun.x - 15, y: sun.y - 15, width: 30, height: 30)),
                         with: .radialGradient(Gradient(colors: [.white.opacity(0.7), Color(hex: 0xFFE7A8).opacity(0.6)]), center: sun,
                                               startRadius: 0, endRadius: 15))
            // Two clouds of overlapping puffs, lit from above.
            func cloud(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat) {
                var p = Path()
                p.addEllipse(in: CGRect(x: x, y: y, width: 34 * s, height: 16 * s))
                p.addEllipse(in: CGRect(x: x + 10 * s, y: y - 9 * s, width: 22 * s, height: 20 * s))
                p.addEllipse(in: CGRect(x: x + 24 * s, y: y - 4 * s, width: 24 * s, height: 18 * s))
                context.fill(p, with: .linearGradient(Gradient(colors: [.white.opacity(0.5), Color(hex: 0xC9D6E6).opacity(0.35)]),
                                                      startPoint: CGPoint(x: x, y: y - 9 * s), endPoint: CGPoint(x: x, y: y + 16 * s)))
            }
            cloud(w - 110, 10, 1.1)
            cloud(w - 44, 2, 0.7)
        }
    }
}

/// A body number on a large half gauge rising from the card's trailing foot: a glossy half disc with ticks, the fill
/// up to the number's place and a knob, the symbol and the number inside the arc.
private struct NoopBodyGauge: View {
    let fraction: Double?
    let value: String?
    let symbol: String
    let tint: Color
    /// The gauge's centre on the card, and its radius.
    let centre: CGPoint
    private static let radius: CGFloat = 78

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                let r = Self.radius
                let c = centre
                // A warm glow behind the gauge.
                context.fill(Path(ellipseIn: CGRect(x: c.x - r * 2.2, y: c.y - r * 2.2, width: r * 4.4, height: r * 4.4)),
                             with: .radialGradient(Gradient(colors: [tint.opacity(0.4), tint.opacity(0.1), .clear]),
                                                   center: c, startRadius: 0, endRadius: r * 2.2))
                // The face: a glossy half disc.
                var face = Path()
                face.addArc(center: c, radius: r, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
                face.closeSubpath()
                context.fill(face, with: .linearGradient(Gradient(colors: [Color.white.opacity(0.3), Color.white.opacity(0.06)]),
                                                         startPoint: CGPoint(x: c.x, y: c.y - r), endPoint: c))
                context.stroke(face, with: .color(.white.opacity(0.35)), lineWidth: 0.75)
                // Ticks round the inside of the arc.
                for i in 0...12 {
                    let a = Double.pi + Double(i) / 12 * .pi
                    let outer = r - 16, inner = outer - (i % 3 == 0 ? 8 : 4)
                    var p = Path()
                    p.move(to: CGPoint(x: c.x + cos(a) * outer, y: c.y + sin(a) * outer))
                    p.addLine(to: CGPoint(x: c.x + cos(a) * inner, y: c.y + sin(a) * inner))
                    context.stroke(p, with: .color(.white.opacity(i % 3 == 0 ? 0.5 : 0.28)), lineWidth: 1)
                }
                // The track, and the fill up to the number's place.
                var track = Path()
                track.addArc(center: c, radius: r - 6, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
                context.stroke(track, with: .color(.white.opacity(0.16)), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                if let fraction {
                    let end = Angle.degrees(180 + 180 * min(1, max(0, fraction)))
                    var fill = Path()
                    fill.addArc(center: c, radius: r - 6, startAngle: .degrees(180), endAngle: end, clockwise: false)
                    context.stroke(fill, with: .linearGradient(Gradient(colors: [Color(hex: 0xFCE3C8), tint]),
                                                               startPoint: CGPoint(x: c.x - r, y: c.y), endPoint: CGPoint(x: c.x + r, y: c.y)),
                                   style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    // The knob at the end of the fill.
                    let k = CGPoint(x: c.x + cos(end.radians) * (r - 6), y: c.y + sin(end.radians) * (r - 6))
                    context.fill(Path(ellipseIn: CGRect(x: k.x - 7, y: k.y - 7, width: 14, height: 14)), with: .color(.white))
                    context.fill(Path(ellipseIn: CGRect(x: k.x - 3.5, y: k.y - 3.5, width: 7, height: 7)), with: .color(tint))
                }
            }
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(tint)
                .position(x: centre.x, y: centre.y - 50)
            if let value {
                Text(verbatim: value)
                    .font(NoopHTMLFont.sans(NoopType.body, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: Self.radius * 1.3)
                    .position(x: centre.x, y: centre.y - 24)
            }
        }
    }
}

/// A glossy dial: a metal bezel, a pastel face with a gauge arc and ticks, the hidden value big in the middle and a
/// light across the top. Drawn at `NoopCardArtBand.dial`; every size inside follows it.
private struct NoopRevealDial: View {
    let symbol: String?
    let tint: Color

    var body: some View {
        let d = NoopCardArtBand.dial
        ZStack {
            // The bezel: a bright metal ring.
            Circle().fill(AngularGradient(colors: [.white, Color(hex: 0xD9CCF2), Color(hex: 0xF7E3EE), .white,
                                                   Color(hex: 0xBFD3F5), .white],
                                          center: .center))
            // The face.
            Circle().fill(RadialGradient(colors: [.white, Color(hex: 0xF3E6F6), Color(hex: 0xD8C8F4), Color(hex: 0xB4C6F2)],
                                         center: UnitPoint(x: 0.36, y: 0.3), startRadius: 1, endRadius: d * 0.5))
                .padding(d * 0.07)
            Canvas { context, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let r = size.width / 2 - d * 0.07
                // A gauge arc round three quarters of the face, pink to blue to the card's colour.
                var arc = Path()
                arc.addArc(center: c, radius: r - d * 0.07, startAngle: .degrees(135), endAngle: .degrees(405), clockwise: false)
                context.stroke(arc, with: .conicGradient(Gradient(colors: [Color(hex: 0xF2A7CB), Color(hex: 0xA9C8F5), tint,
                                                                           Color(hex: 0xF2A7CB)]),
                                                         center: c, angle: .degrees(90)),
                               style: StrokeStyle(lineWidth: d * 0.06, lineCap: .round))
                for i in 0..<36 {
                    let a = Double(i) / 36 * 2 * .pi
                    let outer = r - d * 0.14, inner = outer - (i % 6 == 0 ? d * 0.08 : d * 0.045)
                    var p = Path()
                    p.move(to: CGPoint(x: c.x + cos(a) * outer, y: c.y + sin(a) * outer))
                    p.addLine(to: CGPoint(x: c.x + cos(a) * inner, y: c.y + sin(a) * inner))
                    context.stroke(p, with: .color(Color(hex: 0x3A2F5C).opacity(i % 6 == 0 ? 0.45 : 0.25)), lineWidth: 1)
                }
            }
            Group {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: d * 0.3, weight: .bold))
                } else {
                    Text(verbatim: "?").font(.system(size: d * 0.4, weight: .heavy, design: .rounded))
                }
            }
            .foregroundStyle(Color(hex: 0x2E2650))
            // The gloss: a soft light across the top of the face.
            Ellipse().fill(LinearGradient(colors: [Color.white.opacity(0.75), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                .frame(width: d * 0.62, height: d * 0.3)
                .offset(y: -d * 0.24)
            Circle().strokeBorder(Color.white.opacity(0.8), lineWidth: 1)
        }
        .shadow(color: tint.opacity(0.4), radius: 10, y: 4)
    }
}

/// Four-point sparkles in fixed places round a picture's `centre` on the card.
private struct NoopRevealSparkles: View {
    var centre: CGPoint
    /// Each sparkle's place from the centre, and its size.
    private static let spots: [(dx: CGFloat, dy: CGFloat, size: CGFloat)] = [
        (-84, -26, 9), (-66, 26, 5), (78, -30, 10), (92, 18, 5), (-112, 2, 3), (118, -8, 3), (56, 44, 4), (-46, -50, 3)
    ]

    var body: some View {
        Canvas { context, size in
            for s in Self.spots {
                let c = CGPoint(x: centre.x + s.dx, y: centre.y + s.dy)
                let r = s.size, w = s.size * 0.24
                var p = Path()
                p.move(to: CGPoint(x: c.x, y: c.y - r))
                p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + w, y: c.y - w))
                p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + w, y: c.y + w))
                p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - w, y: c.y + w))
                p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - w, y: c.y - w))
                context.fill(Path(ellipseIn: CGRect(x: c.x - r * 1.4, y: c.y - r * 1.4, width: r * 2.8, height: r * 2.8)),
                             with: .radialGradient(Gradient(colors: [.white.opacity(0.35), .clear]), center: c,
                                                   startRadius: 0, endRadius: r * 1.4))
                context.fill(p, with: .color(.white.opacity(0.95)))
            }
        }
    }
}

/// Aura's night sky behind the title, turning to dawn down to a horizon under it, stars and a crescent moon, a thin
/// warm line where the light comes up, and low dark hills in front, under the message. Fixed: the same every time it
/// is drawn.
private struct NoopNightScene: View {
    /// The horizon, under the title row: the message sits on the land.
    static let horizon: CGFloat = 44
    /// The sky above the title's first line (the card's top padding): stars and moon stay in it.
    static let clear: CGFloat = 14

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = Self.horizon
            let night = NoopWeatherSky.lightSky(.night), dawn = NoopWeatherSky.lightSky(.dawn)
            let sky = CGRect(x: 0, y: 0, width: w, height: h + 1)
            // The sky: night at the top, the dawn colours only in the last stretch above the horizon.
            context.fill(Path(sky), with: .linearGradient(
                Gradient(stops: [.init(color: Color(hex: night[0]), location: 0),
                                 .init(color: Color(hex: night[2]), location: 0.45),
                                 .init(color: Color(hex: dawn[0]), location: 0.7),
                                 .init(color: Color(hex: dawn[1]), location: 0.88),
                                 .init(color: Color(hex: dawn[2]), location: 1)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            // Where the light comes up: a warm glow low on the left.
            var glow = context
            glow.clip(to: Path(sky))
            let sun = CGPoint(x: w * 0.3, y: h)
            glow.fill(Path(ellipseIn: CGRect(x: sun.x - w * 0.45, y: sun.y - w * 0.45, width: w * 0.9, height: w * 0.9)),
                      with: .radialGradient(Gradient(colors: [Color(hex: 0xF0A878).opacity(0.55), .clear]),
                                            center: sun, startRadius: 0, endRadius: w * 0.45))
            // Stars in fixed places, only in the strip above the title, so nothing sits behind its words.
            var seed: UInt64 = 0x9E3779B97F4A7C15
            func next() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat(seed >> 33) / CGFloat(1 << 31)
            }
            for i in 0..<24 {
                let x = next() * (w - 50), y = 2 + next() * (Self.clear - 4)
                let r = 0.4 + next() * (i % 9 == 0 ? 1.1 : 0.7)
                context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                             with: .color(.white.opacity(Double(0.5 + 0.4 * next()))))
            }
            // A crescent with a soft halo, top right, in the same strip.
            let m = CGPoint(x: w - 28, y: Self.clear / 2), r: CGFloat = 5
            context.fill(Path(ellipseIn: CGRect(x: m.x - r * 2, y: m.y - r * 2, width: r * 4, height: r * 4)),
                         with: .radialGradient(Gradient(colors: [Color(hex: 0xDCE2EE).opacity(0.3), .clear]),
                                               center: m, startRadius: 0, endRadius: r * 2))
            var moon = context
            moon.clip(to: Path(ellipseIn: CGRect(x: m.x - r, y: m.y - r, width: r * 2, height: r * 2)))
            moon.fill(Path(ellipseIn: CGRect(x: m.x - r, y: m.y - r, width: r * 2, height: r * 2)),
                      with: .color(Color(hex: 0xF1F3F8)))
            moon.fill(Path(ellipseIn: CGRect(x: m.x - r * 0.5, y: m.y - r * 1.15, width: r * 2, height: r * 2)),
                      with: .color(Color(hex: night[0])))
            // The horizon: a thin warm line with a little light round it.
            context.fill(Path(CGRect(x: 0, y: h - 3, width: w, height: 6)),
                         with: .linearGradient(Gradient(colors: [.clear, Color(hex: 0xF6C29A).opacity(0.35), .clear]),
                                               startPoint: CGPoint(x: 0, y: h - 3), endPoint: CGPoint(x: 0, y: h + 3)))
            context.fill(Path(CGRect(x: 0, y: h - 0.5, width: w, height: 1)),
                         with: .linearGradient(Gradient(colors: [Color(hex: 0xF6C29A).opacity(0.5), Color(hex: 0xFFE2C4),
                                                                 Color(hex: 0xF6C29A).opacity(0.3)]),
                                               startPoint: CGPoint(x: 0, y: h), endPoint: CGPoint(x: w, y: h)))
            // The land: low hills, darkest in front.
            var far = Path()
            far.move(to: CGPoint(x: 0, y: h + 2))
            far.addQuadCurve(to: CGPoint(x: w * 0.55, y: h + 1), control: CGPoint(x: w * 0.3, y: h - 7))
            far.addQuadCurve(to: CGPoint(x: w, y: h - 4), control: CGPoint(x: w * 0.8, y: h + 4))
            far.addLine(to: CGPoint(x: w, y: size.height)); far.addLine(to: CGPoint(x: 0, y: size.height))
            far.closeSubpath()
            context.fill(far, with: .color(Color(hex: 0x141A33)))
            var near = Path()
            near.move(to: CGPoint(x: 0, y: h + 8))
            near.addQuadCurve(to: CGPoint(x: w * 0.42, y: h + 12), control: CGPoint(x: w * 0.12, y: h - 2))
            near.addQuadCurve(to: CGPoint(x: w, y: h + 10), control: CGPoint(x: w * 0.75, y: h + 16))
            near.addLine(to: CGPoint(x: w, y: size.height)); near.addLine(to: CGPoint(x: 0, y: size.height))
            near.closeSubpath()
            context.fill(near, with: .color(Color(hex: 0x0B0F21)))
        }
    }
}
#endif
