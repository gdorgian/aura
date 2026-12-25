#if os(iOS)
import SwiftUI
import StrandDesign

// MARK: - Cards of other pages, on Today
//
// A borrowed card is the view its own page draws, with the same data and buttons. It stays on that page. Its id
// names the page, because sections of two pages can share an id. All are off until the wearer adds one, and one
// that is not on the page costs nothing.

enum NoopBorrowedCard: String, CaseIterable {
    // Fitness
    case routines = "from.fitness.routines"
    case week = "from.fitness.week"
    case strainWeek = "from.fitness.effortWeek"
    case freshness = "from.fitness.freshness"
    case goals = "from.fitness.goals"
    // Nutrition
    case mealPlan = "from.nutrition.meal-plan"
    case food = "from.nutrition.intake-food"
    case usuals = "from.nutrition.intake-quick"
    case foodScore = "from.nutrition.intake-score"
    case protein = "from.nutrition.intake-protein"
    case eatingWindow = "from.nutrition.intake-window"
    case caffeine = "from.nutrition.intake-caffeine"
    case maintenance = "from.nutrition.intake-weight"
    case checkIn = "from.nutrition.checkin"
    // Sleep
    case sevenNights = "from.sleep.seven"
    case sleepNeeded = "from.sleep.sleep-needed"
    case fallAsleep = "from.sleep.fall-asleep"
    // Trends
    case markers = "from.trends.markers-tiles"
    case thenNow = "from.trends.then-now"
    // Recovery and Strain
    case recoveryFigures = "from.recovery.tiles"
    case strainFigures = "from.strain.tiles"

    var section: NoopPageSection {
        // The same words as on its own page.
        let (title, detail): (String, String) = switch self {
        case .routines: ("Routines", "Today's routine, large with Start, and your others beside it")
        case .week: ("This week", "Each day's training, and the routines still planned")
        case .strainWeek: ("Strain, last seven days", "Each day's Strain for the past week")
        case .freshness: ("Muscle freshness", "Which muscles are ready to train, and which still recover")
        case .goals: ("Goals", "Your next goals and how far you are")
        case .mealPlan: ("Meal plan", "Your next meal, picked to meet today's targets")
        case .food: ("Food", "What is left today, your macros, and the Timeline")
        case .usuals: ("Your usuals now", "Foods you often eat at this time, one tap to log")
        case .foodScore: ("Food score", "What moved today's score, food group by group")
        case .protein: ("Protein per meal", "Each meal against 25 to 40 g")
        case .eatingWindow: ("Eating window", "Your first and last food, and the gap before bed")
        case .caffeine: ("Caffeine", "What is in you through the day, and your last-coffee time")
        case .maintenance: ("Maintenance", "The calories that keep your weight steady, from your logs")
        case .checkIn: ("Your week", "Your diet plan's weekly check-in: pace, burn and what to change")
        case .sevenNights: ("Your last seven", "Seven nights against your need")
        case .sleepNeeded: ("Sleep needed", "What the night asked of you, and why")
        case .fallAsleep: ("Time to fall asleep", "Lying down to asleep, fast to late")
        case .markers: ("Markers", "Your pinned measures as a grid of tiles")
        case .thenNow: ("You, a year ago", "Now against the same weeks of an earlier year")
        case .recoveryFigures: ("HRV and resting heart rate", "The night's figures")
        case .strainFigures: ("Exercise and energy", "The day's two figures")
        }
        return NoopPageSection(id: rawValue, title: title, detail: detail, topic: page, onByDefault: false)
    }

    static let sections = allCases.map(\.section)

    /// The page it comes from, its row in the Add sheet.
    var page: NoopSectionTopic {
        switch self {
        case .routines, .week, .strainWeek, .freshness, .goals: .fromFitness
        case .mealPlan, .food, .usuals, .foodScore, .protein, .eatingWindow, .caffeine, .maintenance, .checkIn: .fromNutrition
        case .sevenNights, .sleepNeeded, .fallAsleep: .fromSleep
        case .markers, .thenNow: .fromTrends
        case .recoveryFigures: .fromRecovery
        case .strainFigures: .fromStrain
        }
    }

    /// Its section on that page.
    var home: String { rawValue.split(separator: ".").last.map(String.init) ?? "" }

    /// It has something to say about a day already past; the others are about now.
    var followsDay: Bool { [.sleepNeeded, .fallAsleep, .recoveryFigures, .strainFigures].contains(self) }
    /// Nothing to draw without a night, which Today knows before the card is built.
    var needsNight: Bool { page == .fromSleep }

    /// Its feature is turned off: not drawn and not offered, but kept in its place.
    @MainActor func isOff(foodOn: Bool) -> Bool {
        page == .fromNutrition && !foodOn || self == .goals && !NoopGoalsStore.shared.goalsOn
    }

    /// What it is about, for the themes that light their cards: what its own page gives it.
    var look: (glow: NoopGlowTopic, neon: NeonTopic) {
        switch self {
        case .routines, .freshness: (NoopFitnessLook.weights.glow, NoopFitnessLook.weights.neon)
        case .week, .strainWeek: (NoopFitnessLook.training.glow, NoopFitnessLook.training.neon)
        case .goals: (NoopFitnessLook.goals.glow, NoopFitnessLook.goals.neon)
        case .markers, .thenNow: (.trends(home), .trends(home))
        case .sevenNights, .sleepNeeded, .fallAsleep: (.of(home, page: .night), .of(home, page: .sleep))
        case .recoveryFigures: (.of(home, page: .energy), .of(home))
        case .strainFigures: (.of(home, page: .move), .of(home))
        default: (.nutrition(home), .nutrition(home))
        }
    }

    /// Outline draws the figures of Fitness, Nutrition and Trends in their topic's colour.
    var colorsFigures: Bool { [.fromFitness, .fromNutrition, .fromTrends].contains(page) }

    /// About the height it will have, for the place it holds until it is near and read.
    var height: CGFloat {
        switch self {
        case .routines: 330
        case .week, .thenNow, .maintenance, .checkIn: 280
        case .freshness, .markers, .caffeine: 230
        case .food, .foodScore, .usuals, .eatingWindow, .sevenNights: 170
        case .strainWeek, .protein, .goals, .fallAsleep: 130
        case .mealPlan: 90
        case .sleepNeeded, .recoveryFigures, .strainFigures: 40
        }
    }
}

extension View {
    /// What a section of Today is about; a borrowed card keeps its own page's answer.
    func noopTodayCard(_ theme: NoopHeroFamily, _ id: String) -> some View {
        let card = NoopBorrowedCard(rawValue: id)
        return noopThemeCards(theme, card?.look.glow ?? .of(id), neon: card?.look.neon ?? .of(id))
            .environment(\.noopOutlineFigures, card?.colorsFigures ?? false)
    }
}

struct NoopBorrowedCardView: View {
    let card: NoopBorrowedCard
    let navigation: NoopNavigation
    let day: NoopDayRecord

    var body: some View {
        NoopNearScreen(ready: day.loaded, height: card.height) { content }.noopCardGap()
    }

    @ViewBuilder private var content: some View {
        switch card {
        case .routines:
            NoopTodayRoutinesCard(navigation: navigation)
        case .week, .freshness:
            NoopBorrowedTrainingCard(card: card, navigation: navigation)
        case .strainWeek:
            VStack(alignment: .leading, spacing: 0) {
                NoopBorrowedTitle(title: "Strain, last seven days") { navigation.push(.fitness) }
                opening(.fitness) { NoopFitnessEffortWeek() }
            }
        case .goals:
            NoopFitnessGoalsCard(navigation: navigation)
        case .sevenNights:
            NoopOriginCard(navigation: navigation) { open in
                NoopSevenNightsCard(rest: day.rest, selected: day.rest.slots.lastIndex { $0 != nil }) { back in
                    navigation.selectedRestDay = back
                    open(.rest)
                }
            }
        case .sleepNeeded:
            if let night = day.rest.current {
                NoopSleepNeededSection(night: night, rest: day.rest, isLatest: navigation.todayDayOffset == 0)
            }
        case .fallAsleep:
            if let night = day.rest.current { opening(.rest) { NoopFallAsleepSection(night: night) } }
        case .markers:
            NoopTrendsMarkersSection(navigation: navigation, tiles: true).contentShape(Rectangle()).onTapGesture { navigation.push(.trends) }
        case .thenNow:
            // Its own buttons change the period; a tap beside them opens Trends.
            NoopThenNowCard().contentShape(Rectangle()).onTapGesture { navigation.push(.trends) }
        case .recoveryFigures:
            opening(.recovery) { NoopRecoveryFigures(day: day, offset: navigation.todayDayOffset) }
        case .strainFigures:
            opening(.strain) { NoopStrainFigures(day: day, offset: navigation.todayDayOffset) }
        default:
            NoopBorrowedFoodCard(card: card, navigation: navigation)
        }
    }

    /// A card with no way of its own opens its page, on the day Today shows.
    private func opening(_ route: NoopRoute, @ViewBuilder _ content: () -> some View) -> some View {
        let inside = content()
        return NoopOriginCard(navigation: navigation) { open in
            inside.noopPressableCard {
                switch route {
                case .recovery, .strain: navigation.scoreDayOffset = navigation.todayDayOffset
                case .rest: navigation.selectedRestDay = min(navigation.todayDayOffset, NoopRestRecord.olderDays)
                default: break
                }
                open(route)
            }
        }
    }
}

/// The name of a borrowed card that has none on it, and the way to its page.
struct NoopBorrowedTitle: View {
    let title: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: NoopSpace.xs) {
                NoopSectionLabel(title)
                Spacer(minLength: 0)
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

/// This week's training and Muscle freshness, from the Fitness pages' own record: read for them only here, and not
/// again when Fitness has it.
private struct NoopBorrowedTrainingCard: View {
    let card: NoopBorrowedCard
    let navigation: NoopNavigation
    @Environment(NoopFitnessModel.self) private var fitness
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if card == .week { NoopBorrowedTitle(title: "This week") { navigation.push(.fitness) } }
            if let s = fitness.snapshot {
                NoopOriginCard(navigation: navigation) { open in
                    if card == .week {
                        NoopFitnessWeekMixCard(week: s.week, history: s.history.sessions, now: s.history.now)
                            .noopPressableCard { open(.fitness) }
                    } else {
                        NoopFitnessFreshnessCard(readings: s.freshness).noopPressableCard { open(.fitnessMuscles) }
                    }
                }
            } else {
                Color.clear.frame(height: card.height)
            }
        }
        .noopFrontTask(id: "\(repo.refreshSeq)-\(fitness.changeTick)") { await fitness.load(repo: repo, profile: profile) }
    }
}

/// Holds its content's place until `ready` and the place is on the screen or within one screen of it. From then on
/// the content stays, so scrolling away and back reads nothing again.
struct NoopNearScreen<Content: View>: View {
    let ready: Bool
    let height: CGFloat
    @ViewBuilder let content: () -> Content
    @State private var near = false

    var body: some View {
        if near, ready {
            content()
        } else {
            NoopSlotCard(tint: NoopHTMLColor.ink) { Color.clear.frame(height: height) }
                .accessibilityHidden(true)
                .onGeometryChange(for: Bool.self) { proxy in
                    guard let seen = proxy.bounds(of: .scrollView(axis: .vertical)) else { return true }
                    return seen.maxY + seen.height > 0 && seen.minY - seen.height < proxy.size.height
                } action: { if $0 { near = true } }
        }
    }
}
#endif
