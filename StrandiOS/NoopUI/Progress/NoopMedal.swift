#if os(iOS)
import StrandAnalytics
import SwiftUI

// NoopMedal: a trophy as a struck-metal object (trophies plan §4). The rim is the Aura ring with its gap at the top,
// and the tier gems sit in the gap, Aura's own way to show stars. An enamel centre carries the family colour and an
// engraved glyph. The relief is drawn from gradients, one key light at the top left; no bitmap, blur or shadow
// filter, and the whole object is flattened into one layer, so a grid of them stays cheap.

struct NoopMedal: View {
    /// The family's silhouette, read before any colour.
    enum Silhouette: CaseIterable {
        /// Training: a round coin.
        case coin
        /// Effort: a rounded hexagon.
        case hexagon
        /// Charge and Rest: a squircle seal.
        case seal
        /// Wear, rhythm and logs: the seal with a narrow bevel.
        case narrowSeal
        /// Records: a faceted octagon.
        case octagon
        /// Firsts: a small flat token.
        case token
        /// Rare: a crystal disc, clear glass over the ring.
        case crystal
    }

    enum Tier: Int, CaseIterable {
        case one = 1, two, three, four, five

        var numeral: String { ["I", "II", "III", "IV", "V"][rawValue - 1] }
        /// "Tier III".
        var name: String { String(localized: "Tier \(numeral)") }
    }

    enum Status: Equatable {
        case earned(Tier)
        /// Not earned yet: dim metal, and the ring fills in the family colour toward the first tier.
        case locked(done: Int, target: Int)
        /// A rare trophy not earned yet: shown as "?" until it is.
        case hidden
    }

    enum Size {
        /// The summary card and a row.
        case chip
        /// The case grid.
        case grid
        /// The detail sheet and the moment.
        case hero

        var side: CGFloat { switch self { case .chip: 36; case .grid: 96; case .hero: 280 } }
    }

    /// For VoiceOver: the trophy's name.
    let title: String
    /// An SF Symbol, engraved on the enamel.
    let symbol: String
    /// The family colour.
    let enamel: Color
    var shape: Silhouette = .coin
    var state: Status
    var size: Size = .grid
    /// Clear Run earned: the wearer's newest Sober chip, in place of the struck medal.
    var chip: SoberChip? = nil
    var artKey: String?
    var earnedDate: Date?
    /// A large medal as a picture, never the live 3D one: for an image, or beside another live medal.
    var still = false

    @Environment(\.colorScheme) private var scheme

    /// Gem sockets in the gap: five tiers, or one for a token and a rare trophy.
    private var sockets: Int { shape == .token || shape == .crystal ? 1 : 5 }
    private var lit: Int {
        guard case let .earned(tier) = state else { return 0 }
        return sockets == 1 ? 1 : tier.rawValue
    }
    private var metal: NoopMedalMetal {
        if case .earned = state { return NoopMedalMetal.of(artKey) }
        return .locked
    }

    var body: some View {
        let s = size.side
        ZStack {
            if let chip {
                NoopChipStill(chip: chip, size: s)
            } else if let artKey, case .earned = state, AuraMedalArt.item(artKey) != nil {
                if size == .hero, still {
                    NoopMedalPortrait(key: artKey)
                } else if size == .hero {
                    AuraMedalRenderer(key: artKey, title: title, subtitle: spokenState, earned: earnedDate)
                } else {
                    NoopMedalPicture(key: artKey)
                }
            } else {
                relief(s).drawingGroup()
            }
        }
        .frame(width: s, height: s)
        .background { if chip == nil { contactShadow(s) } }
        .background { if chip == nil, metal.glows { glow(s) } }
        .accessibilityElement(children: size == .hero && artKey != nil && !still ? .contain : .ignore)
        .accessibilityLabel(Text(verbatim: state == .hidden ? String(localized: "Hidden trophy") : title))
        .accessibilityValue(Text(verbatim: spokenState))
    }

    private var spokenState: String {
        switch state {
        case let .earned(tier):
            sockets == 1 ? String(localized: "Earned") : tier.name
        case let .locked(done, target): String(localized: "Locked, \(done) of \(target)")
        case .hidden: String(localized: "Locked")
        }
    }

    // MARK: Geometry

    /// The body's share of the frame: a token is smaller and flatter.
    private var bodyScale: CGFloat { shape == .token ? 0.84 : 1 }
    private var bevel: CGFloat { shape == .narrowSeal || shape == .token ? 0.035 : 0.06 }

    private var outline: AnyShape {
        switch shape {
        case .coin, .token, .crystal: AnyShape(Circle())
        case .hexagon: AnyShape(NoopRoundedPolygon.hexagon(corner: 0.09))
        case .seal, .narrowSeal: AnyShape(RoundedRectangle(cornerRadius: size.side * 0.26, style: .continuous))
        case .octagon: AnyShape(NoopRoundedPolygon.octagon(chamfer: 0.293, corner: 0.05))
        }
    }

    // MARK: Layers

    @ViewBuilder
    private func relief(_ s: CGFloat) -> some View {
        let b = s * bodyScale
        ZStack {
            blank(b)
            rim(b)
            centre(b)
            gems(b)
        }
        .frame(width: b, height: b)
    }

    /// The struck blank: lit from the top left, a raised bevel at its edge, a satin grain in the metal.
    private func blank(_ b: CGFloat) -> some View {
        let m = metal
        return ZStack {
            outline.fill(LinearGradient(colors: [m.highlight, m.base, m.shadow], startPoint: .topLeading, endPoint: .bottomTrailing))
            // Radial grain: thin light spokes, barely there, so the metal reads brushed rather than flat.
            outline.fill(AngularGradient(colors: Array(repeating: [Color.white.opacity(0), Color.white.opacity(m.grain)], count: 18).flatMap { $0 }
                                         + [Color.white.opacity(0)], center: .center))
            // The bevel: light on the top-left edge, dark on the bottom-right.
            outline.stroke(LinearGradient(colors: [m.highlight, m.base.opacity(0.4), m.shadow], startPoint: .topLeading, endPoint: .bottomTrailing),
                           lineWidth: b * bevel * 2)
                .clipShape(outline)
            // The field inside the bevel sits a shade lower than the rim and the ring.
            outline.fill(Color.black.opacity(0.1))
                .scaleEffect(1 - bevel * 2.1)
            // The step down from the bevel to the field, lit the other way.
            outline.stroke(LinearGradient(colors: [m.shadow.opacity(0.7), m.highlight.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing),
                           lineWidth: max(0.5, b * 0.012))
                .scaleEffect(1 - bevel * 2.1)
        }
    }

    /// The Aura ring: a raised tube with its gap at the top, its own shadow cast down and right onto the field.
    private func rim(_ b: CGFloat) -> some View {
        let m = metal
        let d = b * 0.7, line = b * 0.085
        let ring = NoopOpenRing(gap: gap(b)).inset(by: line / 2)
        let style = StrokeStyle(lineWidth: line, lineCap: .round)
        return ZStack {
            ring.stroke(m.shadow.opacity(0.55), style: StrokeStyle(lineWidth: line * 1.15, lineCap: .round))
                .offset(x: b * 0.01, y: b * 0.016)
            // A dark seam where the tube meets the field, so the polished ring stands off the satin blank.
            ring.stroke(m.shadow.opacity(0.8), style: StrokeStyle(lineWidth: line * 1.16, lineCap: .round))
            // Polished: bright where the light falls, dark at the turn, a reflection again at the bottom right.
            ring.stroke(LinearGradient(stops: [.init(color: m.highlight, location: 0), .init(color: m.highlight, location: 0.18),
                                               .init(color: m.base, location: 0.48), .init(color: m.shadow, location: 0.78),
                                               .init(color: m.base, location: 1)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing), style: style)
            // The specular line along the tube's top-left, kept inside the tube.
            ring.stroke(LinearGradient(colors: [Color.white.opacity(0.75), Color.white.opacity(0)], startPoint: .topLeading, endPoint: .center),
                        style: StrokeStyle(lineWidth: line * 0.32, lineCap: .round))
                .offset(x: -line * 0.2, y: -line * 0.2)
                .mask(ring.stroke(style: style))
            if case let .locked(done, target) = state, target > 0, done > 0 {
                let p = min(1, Double(done) / Double(target))
                ring.trim(from: 0, to: p)
                    .stroke(enamel, style: StrokeStyle(lineWidth: line * 0.5, lineCap: .round))
            }
        }
        .frame(width: d, height: d)
    }

    /// The gap: wide enough for the gem sockets, at every size.
    private func gap(_ b: CGFloat) -> Double {
        let line = b * 0.085, radius = b * 0.35 - line / 2
        return NoopOpenRing.gap(free: gemRow(b), radius: radius, line: line)
    }

    private func gemSize(_ b: CGFloat) -> CGFloat { b * 0.068 }
    private func gemRow(_ b: CGFloat) -> CGFloat { CGFloat(sockets) * gemSize(b) * 1.45 }

    /// The enamel sunk into a metal well, glossy, with the glyph struck into it.
    private func centre(_ b: CGFloat) -> some View {
        let m = metal
        let well = b * 0.52, face = b * 0.46
        let locked = state.isLocked
        let fill = locked ? Color(hex: 0x1B2126) : enamel
        return ZStack {
            // The well: dark where the light cannot reach (top left), lit at the bottom right.
            Circle()
                .fill(LinearGradient(colors: [m.shadow, m.base, m.highlight], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: well, height: well)
            Group {
                if shape == .crystal, !locked {
                    crystalFace(face)
                } else {
                    Circle().fill(fill)
                    Circle().fill(RadialGradient(colors: [Color.white.opacity(locked ? 0.06 : 0.38), Color.white.opacity(0)],
                                                 center: UnitPoint(x: 0.32, y: 0.28), startRadius: 0, endRadius: face * 0.6))
                    Circle().fill(LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.28)], startPoint: .center, endPoint: .bottom))
                }
                // The enamel sits 2 pt below the rim: its top edge is in shade.
                Circle()
                    .stroke(LinearGradient(colors: [Color.black.opacity(0.45), Color.black.opacity(0)], startPoint: .top, endPoint: .center),
                            lineWidth: face * 0.08)
                    .clipShape(Circle())
                // Gloss on the dome.
                Ellipse()
                    .fill(LinearGradient(colors: [Color.white.opacity(locked ? 0.08 : 0.5), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .frame(width: face * 0.7, height: face * 0.32)
                    .offset(y: -face * 0.24)
                glyph(face)
            }
            .frame(width: face, height: face)
            .clipShape(Circle())
        }
    }

    /// Clear glass with a few cut facets, the ring's blue showing through.
    private func crystalFace(_ face: CGFloat) -> some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [Color(hex: 0xE8F1F8).opacity(0.9), Color(hex: 0x7FC9EE).opacity(0.7), Color(hex: 0x0C2A4A).opacity(0.85)],
                                         center: UnitPoint(x: 0.4, y: 0.35), startRadius: 0, endRadius: face * 0.62))
            NoopRoundedPolygon.octagon(chamfer: 0.293, corner: 0)
                .stroke(Color.white.opacity(0.35), lineWidth: max(0.5, face * 0.012))
                .frame(width: face * 0.56, height: face * 0.56)
                .rotationEffect(.degrees(22.5))
            Path { p in
                for i in 0..<8 {
                    let a = Double(i) * .pi / 4 + .pi / 8
                    p.move(to: CGPoint(x: face / 2 + cos(a) * face * 0.28, y: face / 2 + sin(a) * face * 0.28))
                    p.addLine(to: CGPoint(x: face / 2 + cos(a) * face * 0.5, y: face / 2 + sin(a) * face * 0.5))
                }
            }
            .stroke(Color.white.opacity(0.22), lineWidth: max(0.5, face * 0.01))
            .frame(width: face, height: face)
        }
    }

    /// The glyph struck into the enamel: a dark edge at the bottom right, a light one at the top left, metal on top.
    @ViewBuilder
    private func glyph(_ face: CGFloat) -> some View {
        let m = metal
        let mark = Group {
            if state == .hidden {
                Text(verbatim: "?").font(.system(size: face * 0.5, weight: .bold, design: .rounded))
            } else {
                Image(systemName: symbol).font(.system(size: face * 0.4, weight: .semibold))
            }
        }
        let e = max(0.5, face * 0.012)
        ZStack {
            mark.foregroundStyle(Color.black.opacity(0.45)).offset(x: e, y: e * 1.4)
            mark.foregroundStyle(Color.white.opacity(state.isLocked ? 0.12 : 0.55)).offset(x: -e, y: -e)
            mark.foregroundStyle(LinearGradient(colors: [m.highlight, m.base], startPoint: .top, endPoint: .bottom))
                .opacity(state.isLocked ? 0.55 : 1)
        }
    }

    /// The tier gems in the ring's gap: lit cut stones for the tiers reached, empty sockets for the rest.
    private func gems(_ b: CGFloat) -> some View {
        let m = metal
        let g = gemSize(b), step = g * 1.45
        let radius = b * 0.35 - b * 0.085 / 2
        return ZStack {
            ForEach(0..<sockets, id: \.self) { i in
                let a = (Double(i) - Double(sockets - 1) / 2) * Double(step / radius) - .pi / 2
                gem(lit: i < lit, colour: m.gem, size: g, bezel: m)
                    .offset(x: CGFloat(cos(a)) * radius, y: CGFloat(sin(a)) * radius)
            }
        }
    }

    private func gem(lit: Bool, colour: Color, size g: CGFloat, bezel m: NoopMedalMetal) -> some View {
        ZStack {
            if lit {
                Circle().fill(RadialGradient(colors: [Color.white, colour, colour.opacity(0.75)],
                                             center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: g * 0.6))
                // A facet glint.
                Circle().fill(Color.white.opacity(0.9)).frame(width: g * 0.26, height: g * 0.26).offset(x: -g * 0.16, y: -g * 0.16)
            } else {
                Circle().fill(LinearGradient(colors: [Color.black.opacity(0.7), m.shadow.opacity(0.6)], startPoint: .top, endPoint: .bottom))
            }
            Circle().stroke(LinearGradient(colors: [m.highlight, m.shadow], startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: max(0.5, g * 0.12))
        }
        .frame(width: g, height: g)
    }

    /// One soft contact shadow on the ground, drawn as a fading ellipse.
    private func contactShadow(_ s: CGFloat) -> some View {
        Ellipse()
            .fill(RadialGradient(colors: [Color.black.opacity(scheme == .dark ? 0.5 : 0.22), Color.black.opacity(0)],
                                 center: .center, startRadius: 0, endRadius: s * 0.42))
            .frame(width: s * 0.86 * bodyScale, height: s * 0.16)
            .offset(y: s * 0.44 * bodyScale)
    }

    /// The top tier's faint light, around it, in the medal's own colour.
    private func glow(_ s: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: [metal.gem.opacity(0.4), metal.gem.opacity(0)],
                                 center: .center, startRadius: s * 0.3, endRadius: s * 0.68))
            .frame(width: s * 1.36, height: s * 1.36)
    }
}

private extension NoopMedal.Status {
    var isLocked: Bool {
        if case .earned = self { return false }
        return true
    }
}

/// A medal's colours, read from its own artwork (`AuraMedalArt`), so a tier has the same colours wherever it is drawn or
/// named: the metal as base, its enamel as shadow, its bright enamel as the gem and the light around it.
struct NoopMedalMetal {
    let base: Color
    let highlight: Color
    let shadow: Color
    let gem: Color
    let grain: Double
    var glows = false

    /// `key` is an award id ("full-nights.3", "sport-running.2"); a medal with no artwork of its own is struck in steel.
    static func of(_ key: String?) -> NoopMedalMetal {
        guard let key, let art = AuraMedalArt.item(key) else { return steel }
        func color(_ hex: String) -> Color { Color(hex: UInt32(hex.dropFirst(), radix: 16) ?? 0) }
        return NoopMedalMetal(base: color(art.tint), highlight: .white, shadow: color(art.tone), gem: color(art.light),
                              grain: 0.05, glows: art.mesh == "crystal" || art.tier == 5)
    }

    private static let steel = NoopMedalMetal(base: Color(hex: 0xC7CFDF), highlight: .white, shadow: Color(hex: 0x38455B),
                                              gem: Color(hex: 0xAFC9DF), grain: 0.05)

    /// Not earned yet: gunmetal.
    static let locked = NoopMedalMetal(base: Color(hex: 0x3A4249), highlight: Color(hex: 0x5E6870), shadow: Color(hex: 0x15191C),
                                       gem: .clear, grain: 0.03)
}
#endif
