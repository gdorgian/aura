import SwiftUI

// MARK: - Glow's surface
//
// Every card on a Glow page is near black in the middle, with its topic's colour coming in from the edges. The light
// is still gradients, drawn once: no blur, no glass, no motion. A page puts the topic of each
// section into the environment, and the shared card fills read it; without one they draw as they always have. Outline
// and Neon take the same places with their own surfaces (`noopOutline`, `noopNeon`).

/// What a card is about, which is what its light says.
enum NoopGlowTopic: CaseIterable {
    case night, energy, heart, breath, move, body, neutral

    /// The colour at the edges, and the second one it leans into.
    var hues: (edge: Color, lean: Color) {
        switch self {
        case .night: (Color(hex: 0x5C63E6), Color(hex: 0x8465E0))
        case .energy: (Color(hex: 0xC2417F), Color(hex: 0x8A3FB8))
        case .heart: (Color(hex: 0xD8383F), Color(hex: 0xC94A2C))
        case .breath: (Color(hex: 0x1A8A5C), Color(hex: 0x1F8F80))
        case .move: (Color(hex: 0xDD4A22), Color(hex: 0xC9651F))
        case .body: (Color(hex: 0x2574B4), Color(hex: 0x23838F))
        case .neutral: (Color(hex: 0x5D6670), Color(hex: 0x7C8691))
        }
    }

    /// The light parts of a chart on a card of this topic.
    var bright: Color {
        switch self {
        case .night: Color(hex: 0xB4B6FF)
        case .energy: Color(hex: 0xF3A6CC)
        case .heart: Color(hex: 0xFF9B94)
        case .breath: Color(hex: 0x86E3BC)
        case .move: Color(hex: 0xFFB48A)
        case .body: Color(hex: 0x93D0F5)
        case .neutral: Color(hex: 0xC9D0D6)
        }
    }

    /// A section's topic, on the pages that have Glow so far; the page's own where the section has none.
    static func of(_ section: String, page: NoopGlowTopic = .neutral) -> NoopGlowTopic {
        switch section {
        case let id where id.hasPrefix("sleep") || id.hasPrefix("night") || id.hasPrefix("shape"): .night
        case "tile-sleep", "tile-bedtime", "tile-debt", "tile-rhythm", "alarm", NoopYearBarStore.sectionID: .night
        case "energy", "energy-level", "energy-reservoir", "tile-recovery", "tile-calories": .energy
        case "tile-heart", "tile-cycle", "heart-big", "heart-zones", "day": .heart
        case "stress-card", "tile-stress", "tile-breathe", "timer", "detox": .breath
        case NoopStrainWeekCard.section.id, NoopStrainMonthCard.section.id, NoopEventCard.section.id, NoopMuscleLoadCard.section.id, NoopSoFarCard.section.id, "tile-effort", "tile-workout", "tile-food", "fasting": .move
        case "tile-weight", "tile-stacks": .body
        case NoopScoreCalendarCard.section.id: .neutral
        case NoopTrainingGridCard.section.id: .move
        case let id where id.hasPrefix("water") || id.hasPrefix("vitals") || id == NoopStoodOutCard.section.id || id == NoopSixCard.section.id: .body
        default: page
        }
    }

    /// The topic of a measure, by its key ("hrv", "sleep_debt_min").
    static func of(measure key: String) -> NoopGlowTopic {
        if ["hrv", "resp_rate", "spo2", "vo2max"].contains(key), NoopHeroFamily.current.recipe?.tones.signal != nil { return .breath }
        return switch key {
        case "recovery", "energy_kcal": .energy
        case "hrv": .night
        case "rhr", "avg_hr": .heart
        case "resp_rate": .breath
        case "spo2": .energy
        case "skin_temp": .body
        case "steps": .neutral
        case let k where k.contains("sleep") || k == "restorative_pct" || k == "in_bed_min": .night
        default: .move
        }
    }
}

extension EnvironmentValues {
    /// The topic whose light the cards here are drawn in; nil on every page that is not in Glow, Outline or Neon.
    @Entry var noopGlow: NoopGlowTopic? = nil
}

struct NoopGlowSurface: View {
    let topic: NoopGlowTopic
    /// Glow's own cards are lit more strongly than the ones it only gives its surface, whose small text runs
    /// closer to the edge.
    var strong = false
    static let radius: CGFloat = 32
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopNeon) private var neon

    var body: some View {
        if let neon { NoopNeonGround(topic: neon) } else if outline { NoopOutlineSurface(topic: topic) } else { light }
    }

    private var light: some View {
        let shape = RoundedRectangle(cornerRadius: strong ? 40 : Self.radius, style: .continuous)
        return NoopGlowLight(topic: topic, strength: strong ? 1 : 0.5)
            .clipShape(shape)
            .overlay(shape.strokeBorder(LinearGradient(colors: [topic.bright.opacity(0.30), topic.bright.opacity(0.07)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
    }
}

/// Near black with the topic's light at its edges, in no particular shape. Measured on renders (24 Dec 2026): inside
/// the text inset `inkSoft` keeps 4.5:1 on the strong light and `copy` 4.5:1 on the calm one, at the brightest point.
struct NoopGlowLight: View {
    let topic: NoopGlowTopic
    var strength: Double = 1

    var body: some View {
        let hues = topic.hues
        ZStack {
            Color(hex: 0x09090D)
            // Around the whole edge, off centre so the light has a side it comes from.
            EllipticalGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 0.42),
                                       .init(color: hues.edge.opacity(0.20 * strength), location: 0.72),
                                       .init(color: hues.edge.opacity(0.62 * strength), location: 1)],
                               center: UnitPoint(x: 0.44, y: 0.42), startRadiusFraction: 0, endRadiusFraction: 0.76)
            // And up from the far corner.
            RadialGradient(colors: [hues.lean.opacity(strength < 1 ? 0.14 : 0.34), .clear], center: .bottomTrailing,
                           startRadius: 0, endRadius: 190)
        }
    }
}

extension View {
    /// `.background(fill, in: shape)` that gives way to Glow's surface on a Glow page. `inset` is the card's side padding.
    func noopCardGround<F: ShapeStyle, S: Shape>(_ fill: F, in shape: S, inset: CGFloat = NoopSpace.cardPadding) -> some View {
        modifier(NoopCardGround(fill: fill, shape: shape, inset: inset))
    }

    /// The same for a card whose ground is a view of its own.
    func noopCardGround<G: View>(_ ground: G, inset: CGFloat = NoopSpace.cardPadding) -> some View {
        modifier(NoopCardGroundView(ground: ground, inset: inset))
    }

    /// `.overlay(rim)` that Glow's surface, which has its own rim, leaves out.
    func noopCardRim<R: View>(_ rim: R) -> some View { modifier(NoopCardRim(rim: rim)) }
}

private struct NoopCardGround<F: ShapeStyle, S: Shape>: ViewModifier {
    let fill: F
    let shape: S
    let inset: CGFloat
    @Environment(\.noopGlow) private var glow
    @Environment(\.noopRecipe) private var recipe
    func body(content: Content) -> some View {
        content.background {
            if let glow { NoopGlowSurface(topic: glow) } else if let recipe { NoopKitSurface(recipe: recipe) } else { shape.fill(fill) }
        }
        .noopKitOpen(inset: inset)
    }
}

private struct NoopCardGroundView<G: View>: ViewModifier {
    let ground: G
    let inset: CGFloat
    @Environment(\.noopGlow) private var glow
    @Environment(\.noopRecipe) private var recipe
    func body(content: Content) -> some View {
        content.background {
            if let glow { NoopGlowSurface(topic: glow) } else if let recipe { NoopKitSurface(recipe: recipe) } else { ground }
        }
        .noopKitOpen(inset: inset)
    }
}

private struct NoopCardRim<R: View>: ViewModifier {
    let rim: R
    @Environment(\.noopGlow) private var glow
    @Environment(\.noopRecipe) private var recipe
    func body(content: Content) -> some View {
        content.overlay { if glow == nil, recipe == nil { rim } }
    }
}
