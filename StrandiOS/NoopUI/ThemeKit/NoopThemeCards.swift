import SwiftUI

// MARK: - Cards a theme brings along, and the order it starts a page in
//
// A theme may add a card of its own. The card is a section like any other: a line in the page's catalog, a case where
// the page draws its sections, and its place in `NoopPageLayout.standardOrders` or the theme's own start below. `theme`
// on the section is the one flag that keeps it to that theme. Without the flag it is there in every theme.
//
// On a page that was never arranged the card shows while its theme is on. An arranged page only offers it in Add
// section. In another theme it is hidden and keeps its place.
//
// A theme may also start a page in an order of its own, with cards left out or moved. That holds only on a page the
// wearer never arranged, and is never written into their layout: another theme brings the usual cards back.

enum NoopThemeCards {
    static let all: [NoopPageSection] = [NoopStoodOutCard.section, NoopStrainWeekCard.section, NoopStrainMonthCard.section, NoopEventCard.section, NoopSixCard.section,
                                         NoopSoFarCard.section, NoopScoreCalendarCard.section, NoopTrainingGridCard.section]

    /// The same on other pages, each in its own page's catalog.
    static let elsewhere: [NoopPageSection] = [NoopWhyCard.section, NoopMuscleLoadCard.section]

    /// Whether `id` is another theme's card.
    static func hides(_ id: String) -> Bool {
        guard let card = (all + elsewhere).first(where: { $0.id == id }) else { return false }
        return !shows(card)
    }

    /// Whether the theme on now has this card. Asked by itself for a card that is on a page without sections of its own.
    static func shows(_ card: NoopPageSection) -> Bool { card.theme == nil || card.theme == NoopHeroFamily.current.rawValue }

    // MARK: Where a page starts

    struct Start {
        /// The whole page, in order. On Today "breathe" is the theme's header, as in `standardOrders`.
        let cards: [String]
        /// Cards the theme's header already is, by the reading that stands in its strain place. Where the wearer put
        /// another reading there, the card is back.
        var said: [String: NoopCircle] = [:]
    }

    /// By theme, then by page. A theme without a line here keeps every page as it is.
    static let starts: [String: [String: Start]] = [
        NoopThemeRecipe.grain.id: [
            "today": Start(cards: ["breathe", "tile-sleep", "tile-effort", "so-far", "sleep", "water-glass", "day", "experiment", "logged"],
                           said: ["tile-effort": .strain])
        ],
        NoopThemeRecipe.flare.id: [
            "today": Start(cards: ["breathe", "tile-sleep", "tile-effort", "six-readings", "sleep", "water-glass", "day", "experiment", "logged"]),
            "rest": Start(cards: ["night", "inbed", "seven", "shape-lanes", "overtime", "next", "timeline", "trends", "about"]),
            "strain": Start(cards: ["hero", "tiles", "trophies", "timeline", "trends", "about"]),
            // After training asks for something, so it stays, after the cards of the drawing.
            "nutrition": Start(cards: ["rings", "meal-plan", "intake-food", "intake-water", "intake-alcohol", "intake-caffeine", "intake-stacks", "intake-nights",
                                       "intake-weight", "intake-plants", "myfoods", "training"]),
            "fitness": Start(cards: ["week", "activity", "routines", "sports", "bests", "heatmap", "gear", "load", "cardio", "strength", "muscle-load", "tests", "tally"])
        ],
        // Its other pages are drawn in the usual order.
        NoopThemeRecipe.summit.id: [
            "rest": Start(cards: ["night", "inbed", "seven", "shape-lanes", "overtime", "next", "timeline", "trends", "about"]),
            "nutrition": Start(cards: ["rings", "meal-plan", "intake-food", "intake-water", "intake-alcohol", "intake-caffeine", "intake-stacks", "intake-nights",
                                       "intake-weight", "intake-plants", "myfoods", "training"])
        ]
    ]

    /// The order the theme on now starts `page` in; nil for the page's usual one.
    static func start(of page: String) -> [String]? {
        starts[NoopHeroFamily.current.rawValue]?[page]?.cards.filter { !says($0, on: page) }
    }

    /// Whether the header of the theme on now already says what `card` does. Such a card is not offered either.
    static func says(_ card: String, on page: String) -> Bool {
        guard let reading = starts[NoopHeroFamily.current.rawValue]?[page]?.said[card] else { return false }
        return NoopTodayCircles(rawValue: UserDefaults.standard.string(forKey: NoopTodayCircles.key) ?? "").shown(foodOn: NoopFood.on)[.strain] == reading
    }
}
