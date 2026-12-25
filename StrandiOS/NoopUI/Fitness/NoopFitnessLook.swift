#if os(iOS)
import SwiftUI
import StrandFitness

// MARK: - Fitness in the themes
//
// What a Fitness card is about, for the themes that light their cards (Glow, Outline, Neon). Weights are green and cardio
// blue in all of them, as in Aura. The colour names the topic, never good or bad.

enum NoopFitnessLook: CaseIterable {
    case training, cardio, weights, energy, oxygen, recovery, zones, rest, review, gear, progress, goals

    var glow: NoopGlowTopic {
        switch self {
        case .training: .move
        case .cardio, .oxygen: .body
        case .weights: .breath
        case .energy: .energy
        case .recovery, .zones: .heart
        case .rest: .night
        case .review, .gear, .progress, .goals: .neutral
        }
    }

    var neon: NeonTopic {
        switch self {
        case .training: .workout
        case .cardio, .zones: .hrv
        case .weights: .strength
        case .energy: .energy
        case .oxygen: .breathing
        case .recovery: .heart
        case .rest: .bedtime
        case .review: .journal
        case .gear, .progress: .steps
        case .goals: .day
        }
    }

    static func of(_ section: NoopFitnessSettings.Section) -> NoopFitnessLook {
        switch section {
        case .week, .activity, .effortWeek, .totals: .training
        case .sports, .bests, .segments, .heatmap, .load, .cardio: .cardio
        case .tests, .tally, .routines, .strength: .weights
        case .gear: .gear
        }
    }

    static func of(_ card: NoopFitnessSettings.Card) -> NoopFitnessLook {
        switch card {
        case .activeTime, .focus: .training
        case .activeEnergy: .energy
        case .vo2: .oxygen
        case .recovery: .recovery
        case .zones: .zones
        default: .weights
        }
    }

    static func of(_ metric: NoopFitnessMetric) -> NoopFitnessLook {
        switch metric {
        case .cardioLoad: .cardio
        case .muscularLoad, .sets, .volume: .weights
        case .activeTime, .focus: .training
        case .activeEnergy: .energy
        case .vo2: .oxygen
        case .recovery: .recovery
        case .zones: .zones
        }
    }
}

extension View {
    /// The topic of a block of cards on a Fitness page.
    func noopFitnessCards(_ theme: NoopHeroFamily, _ look: NoopFitnessLook) -> some View {
        noopThemeCards(theme, look.glow, neon: look.neon).environment(\.noopOutlineFigures, true)
    }

    /// Another topic for one card of such a block; nothing where no theme lights the cards.
    func noopFitnessTopic(_ look: NoopFitnessLook) -> some View {
        transformEnvironment(\.noopGlow) { if $0 != nil { $0 = look.glow } }.noopNeonTopic(look.neon)
    }
}

/// The dashed frame of a place still empty; a lit card where the theme lights its cards.
struct NoopFitnessDashed: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
        content
            .noopCardGround(Color.clear, in: shape)
            .noopCardRim(shape.strokeBorder(NoopHTMLColor.borderStrong, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }
}

/// The least height of the two-column cards, inside their padding: as tall as Neon's drawn squares in Neon, so a row is even.
struct NoopFitnessCardHeight: ViewModifier {
    @Environment(\.noopNeon) private var neon
    @Environment(\.dynamicTypeSize) private var type
    func body(content: Content) -> some View {
        content.frame(minHeight: neon == nil ? NoopFitnessHome.cardHeight : NoopNeonTile.height(type) - 30, alignment: .topLeading)
    }
}

/// Puts a picture that stands bare on the page (the body map) on a card where the theme lights its cards.
struct NoopFitnessPlate: ViewModifier {
    @Environment(\.noopGlow) private var glow
    func body(content: Content) -> some View {
        content
            .padding(.vertical, glow == nil ? 0 : NoopSpace.m)
            .noopCardGround(Color.clear, in: Rectangle())
    }
}
#endif
