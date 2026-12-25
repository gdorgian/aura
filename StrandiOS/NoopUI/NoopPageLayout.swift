import ImageIO
import Observation
import SwiftUI
import UIKit.UIGestureRecognizerSubclass
import StrandDesign

// MARK: - Editable pages
//
// Every page is a list of sections the wearer can remove, add back and reorder. The page lists its
// sections in default order; the layout keeps the wearer's order per page. A section added in a
// later build is not one the wearer removed, so it is slotted in at its default place the first
// time the page sees it. Editing happens on the live page: each section gets a remove disc and can
// be dragged, and the page's own spacing is kept, with no titles added between sections.
//
// A page opens in its original look: only sections marked `onByDefault` are on it until the wearer
// adds others. Alternative designs sit in the Add sheet.

/// The rows of the Add sheet, in their order. Each page uses the ones that fit it.
enum NoopSectionTopic: CaseIterable {
    case headers, sleep, night, stages, heart, energy, body, fitness, markers, activity, workouts, routes, load
    case meals, timing, nutrients, score, drinks, food, tools, details, trends, more, tiles
    /// Cards of other pages, on Today (`NoopBorrowedCard`): a row for each page, also with one card.
    case fromFitness, fromNutrition, fromSleep, fromTrends, fromRecovery, fromStrain
    static let pages: [NoopSectionTopic] = [.fromFitness, .fromNutrition, .fromSleep, .fromTrends, .fromRecovery, .fromStrain]

    var title: String {
        switch self {
        case .headers: String(localized: "Headers")
        case .sleep: String(localized: "Sleep")
        case .night: String(localized: "The night")
        case .stages: String(localized: "Stages")
        case .heart: String(localized: "Heart and stress")
        case .energy: String(localized: "Energy")
        case .body: String(localized: "Vitals and body")
        case .fitness: String(localized: "Fitness and progress")
        case .markers: String(localized: "Markers")
        case .activity: String(localized: "Activity")
        case .workouts: String(localized: "Workouts")
        case .routes: String(localized: "Routes and gear")
        case .load: String(localized: "Cardio and strength")
        case .meals: String(localized: "Meals")
        case .timing: String(localized: "Meal timing")
        case .nutrients: String(localized: "Nutrients")
        case .score: String(localized: "Food score")
        case .drinks: String(localized: "Drinks")
        case .food: String(localized: "Food and habits")
        case .tools: String(localized: "Tools")
        case .details: String(localized: "Details")
        case .trends: String(localized: "Trends")
        case .more: String(localized: "More")
        case .tiles: String(localized: "Tiles")
        case .fromFitness: String(localized: "From Fitness")
        case .fromNutrition: String(localized: "From Nutrition")
        case .fromSleep: String(localized: "From Sleep")
        case .fromTrends: String(localized: "From Trends")
        case .fromRecovery: String(localized: "From Recovery")
        case .fromStrain: String(localized: "From Strain")
        }
    }
}

/// One row of the Add sheet.
struct NoopSectionRow: Identifiable {
    let topic: NoopSectionTopic
    let sections: [NoopPageSection]
    var id: NoopSectionTopic { topic }

    /// `sections` in rows. Topics with a single section share the row "More"; if that leaves one there, it joins
    /// the row above it.
    static func rows(_ sections: [NoopPageSection]) -> [NoopSectionRow] {
        var groups = Dictionary(grouping: sections, by: \.topic)
        let shared = NoopSectionTopic.allCases.filter { !([.headers, .tiles, .more] + NoopSectionTopic.pages).contains($0) }
        for topic in shared {
            guard let only = groups[topic], only.count == 1 else { continue }
            groups[topic] = nil
            groups[.more, default: []] += only
        }
        if let only = groups[.more], only.count == 1, let above = shared.last(where: { groups[$0] != nil }) {
            groups[.more] = nil
            groups[above, default: []] += only
        }
        return NoopSectionTopic.allCases.compactMap { topic in
            groups[topic].map { NoopSectionRow(topic: topic, sections: $0) }
        }
    }
}

struct NoopPageSection: Identifiable, Hashable {
    let id: String
    let title: String
    /// One line for the Add sheet and for the placeholder an empty section shows while editing.
    let detail: String
    /// Its row in the Add sheet.
    let topic: NoopSectionTopic
    var removable = true
    /// On the page before the wearer changes anything. Alternative designs are off, waiting in Add.
    var onByDefault = true
    /// Stays interactive while the page is being edited, for a section with its own controls in edit
    /// mode (hiding cards inside it, say). Others are drawn but not touchable while editing.
    var liveWhileEditing = false
    /// A small tile that takes half the page's width; two in a row sit side by side.
    var half = false
    /// Sections with the same `look` show the same thing in different designs. Headers need none: a page's headers
    /// are all looks of its header.
    var look: String? = nil
    /// A theme's own card (`NoopThemeCards`): the theme it is kept to. Nil: every theme has it.
    var theme: String? = nil

    func isLook(of other: NoopPageSection) -> Bool {
        topic == .headers ? other.topic == .headers : look != nil && look == other.look
    }
}

@MainActor
@Observable
final class NoopPageLayout {
    let page: String
    let catalog: [NoopPageSection]
    private(set) var order: [String]
    /// Default-on sections a later build added to a page the wearer had already arranged. They are
    /// offered on the page ("New on this page") instead of slipped in, so an arranged page never
    /// changes behind the wearer's back (26 Oct 2026). Fresh pages simply have them.
    private(set) var suggestions: [String] = []
    /// The section just added from "New on this page": the page scrolls to it and it glows once, so the wearer
    /// sees where it went (9 Nov 2026).
    private(set) var justAdded: String?
    static let showSection = Notification.Name("noop.page.showSection")
    static func anchor(_ id: String) -> String { "noop.section." + id }

    private var orderKey: String { Self.orderKey(page) }
    private var knownKey: String { "noop.layout.\(page).known" }
    private var versionKey: String { "noop.layout.\(page).version" }
    @ObservationIgnored private var resetObserver: NSObjectProtocol?
    @ObservationIgnored private var placedObserver: NSObjectProtocol?
    @ObservationIgnored private var savedObserver: NSObjectProtocol?

    nonisolated static func orderKey(_ page: String) -> String { "noop.layout.\(page)" }

    /// Raised when the meaning of a saved layout changes. Version 2: alternative sections became
    /// off by default, so layouts saved before then (which held every section) start over.
    static let version = 2

    /// Sections that became part of a page's standard look after wearers had already arranged it. Each is
    /// offered once on those pages ("New on this page"), never slipped in. Maintenance joined Nutrition on
    /// 3 Dec 2026 (on for everyone).
    static let reoffered: [String: [String]] = ["nutrition": ["intake-weight"]]

    init(page: String, catalog: [NoopPageSection]) {
        self.page = page
        self.catalog = catalog
        let defaults = UserDefaults.standard
        let ids = Self.standardOrder(page: page, catalog: catalog)
        if defaults.integer(forKey: "noop.layout.\(page).version") < Self.version {
            defaults.removeObject(forKey: "noop.layout.\(page)")
            defaults.removeObject(forKey: "noop.layout.\(page).known")
            defaults.set(Self.version, forKey: "noop.layout.\(page).version")
        }
        if let saved = defaults.string(forKey: "noop.layout.\(page)") {
            let allIDs = catalog.map(\.id)
            var known = Set((defaults.string(forKey: "noop.layout.\(page).known") ?? saved).split(separator: ",").map(String.init))
            for id in Self.reoffered[page] ?? [] where !defaults.bool(forKey: "noop.layout.\(page).reoffered.\(id)") {
                known.remove(id)
                defaults.set(true, forKey: "noop.layout.\(page).reoffered.\(id)")
                // Kept unknown until the wearer adds or declines it, so the offer survives a relaunch.
                defaults.set(known.sorted().joined(separator: ","), forKey: "noop.layout.\(page).known")
            }
            var result = Self.drawn(saved, page: page, ids: allIDs)
            // Sections that cannot be removed are always present.
            for (index, section) in catalog.enumerated() where !section.removable && !result.contains(section.id) {
                result.insert(section.id, at: min(index, result.count))
            }
            order = result
            // Spaces in a standard layout are part of its look, never something to offer; nor is the theme's header.
            // A theme's own card waits in Add section, too.
            suggestions = ids.filter { id in !catalog.contains { $0.id == id && $0.theme != nil } }.filter { !Self.isSpacer($0) && !known.contains($0) && !result.contains($0) && NoopTheme.family(ofToday: [$0]) == .noop && !NoopThemeCards.says($0, on: page) }
        } else {
            order = ids
        }
    }

    /// The part of a saved order this build can draw. A Today that wears the header of a theme from a later build has
    /// the current theme's in its place.
    private static func drawn(_ saved: String, page: String, ids: [String]) -> [String] {
        let all = saved.split(separator: ",").map(String.init), header = NoopTheme.of(.current).header
        let bare = page == "today" && !all.contains { ids.contains($0) && NoopTheme.header(of: [$0]) != nil }
        let later = bare ? all.firstIndex { $0.hasPrefix("rings") } : nil
        return all.enumerated().compactMap { index, id in
            index == later ? header : ids.contains(id) || isSpacer(id) ? id : nil
        }
    }

    /// `order` with the sections of the saved order that only another build knows back where they sat, so nothing is
    /// lost there. A header is not kept: the page has chosen another.
    private func keepingUnknown(_ order: [String]) -> [String] {
        var result = order
        for (index, id) in (Self.savedOrder(page) ?? []).enumerated()
        where section(id) == nil && !id.hasPrefix("rings") && !id.hasPrefix("hero") && !result.contains(id) {
            result.insert(id, at: min(index, result.count))
        }
        return result
    }

    /// Follows a reset, a `place` and another copy's save from here on. Called by the page that shows this layout,
    /// not by `init`: a view holding this as state builds a new one on every init of the view and throws it away,
    /// so `init` must not register anything. Calling it again does nothing.
    func listen() {
        guard resetObserver == nil else { return }
        resetObserver = NotificationCenter.default.addObserver(forName: Self.resetAll, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.useDefault() }
        }
        // Matched by value: a posted String is not the same object as this page's.
        placedObserver = NotificationCenter.default.addObserver(forName: Self.placed, object: nil, queue: .main) { [weak self, page] note in
            guard (note.object as? String) == page else { return }
            MainActor.assumeIsolated { self?.reloadPlaced() }
        }
        // The same page can be open more than once (Today kept alive, and the overview's own copy). Each held the
        // order it read when it opened, so an offer answered in an old copy saved that old order over a newer
        // edit (5 Dec 2026). Every copy now takes the saved order whenever another copy saves.
        savedObserver = NotificationCenter.default.addObserver(forName: Self.saved, object: nil, queue: .main) { [weak self, page] note in
            guard (note.object as? String) == page else { return }
            MainActor.assumeIsolated {
                guard let self, (note.userInfo?["sender"] as? ObjectIdentifier) != ObjectIdentifier(self) else { return }
                self.reloadPlaced()
            }
        }
    }

    static let saved = Notification.Name("noop.layout.saved")

    deinit {
        if let resetObserver { NotificationCenter.default.removeObserver(resetObserver) }
        if let placedObserver { NotificationCenter.default.removeObserver(placedObserver) }
        if let savedObserver { NotificationCenter.default.removeObserver(savedObserver) }
    }

    func section(_ id: String) -> NoopPageSection? { catalog.first { $0.id == id } ?? Self.spacerSection(id) }

    /// Whether `id` can be swapped for another look of the same thing.
    func hasOtherLooks(_ id: String) -> Bool {
        guard let info = section(id) else { return false }
        return catalog.contains { $0.id != id && $0.isLook(of: info) && !Self.withdrawn($0.id) }
    }

    /// `draft` with `id` added from the Add sheet: right after the tile `beside`; in the place of `swapping` when it is
    /// another look of it; a header in the place of the page's first header, or on top; anything else at the end.
    func adding(_ id: String, to draft: [String], beside: String? = nil, swapping: String? = nil) -> [String] {
        guard !draft.contains(id), let info = section(id) else { return draft }
        var result = draft
        if let beside, let at = draft.firstIndex(of: beside) {
            result.insert(id, at: at + 1)
        } else if let swapping, let old = section(swapping), info.isLook(of: old), let at = draft.firstIndex(of: swapping) {
            result[at] = id
        } else if info.topic == .headers {
            if let at = draft.firstIndex(where: { section($0)?.topic == .headers }) { result[at] = id } else { result.insert(id, at: 0) }
        } else {
            result.append(id)
        }
        return result
    }

    /// A section of a feature the wearer turned off (food, water or cycle tracking, medals), or another theme's card: neither drawn
    /// nor offered in Add, but kept in the saved order, so it comes back where it was.
    static func withdrawn(_ id: String, foodOn: Bool = NoopFood.on, waterOn: Bool = NoopHydration.on,
                          cycleOn: Bool = CycleLog.on, medalsOn: Bool = ProgressMedals.shown()) -> Bool {
        NoopThemeCards.hides(id) || (!foodOn && foodSections.contains(id)) || (!waterOn && waterSections.contains(id))
            || (!cycleOn && cycleSections.contains(id)) || (!medalsOn && medalSections.contains(id))
            || NoopBorrowedCard(rawValue: id)?.isOff(foodOn: foodOn) == true
    }
    static let foodSections: Set<String> = ["tile-food"]
    /// Off by default: the tile is there once cycle tracking is set up (Profile › Cycle tracking).
    static let cycleSections: Set<String> = ["tile-cycle"]
    static let medalSections: Set<String> = ["progress"]
    /// Today's four water cards and Nutrition's water cards.
    static let waterSections: Set<String> = ["water-glass", "water-pill", "water-line", "water-tide",
                                             "intake-water", "intake-water-nights", "water", "water-bottle", "water-drops", "water-ring"]

    /// The order the Edit page works on: the page as drawn, without withdrawn sections, which have no place
    /// on screen to carry past.
    var editableOrder: [String] { order.filter { !Self.withdrawn($0) } }

    /// Saves an edit, with each withdrawn section put back where it sat, so it returns there.
    func saveEdited(_ edited: [String]) {
        var result = edited
        for (index, id) in order.enumerated() where Self.withdrawn(id) && !result.contains(id) {
            result.insert(id, at: min(index, result.count))
        }
        save(result)
    }

    // MARK: Space and dividers
    //
    // A page can hold any number of blank spaces and thin dividers (testers, 27 Oct 2026). Each one is its own
    // entry, `noop.space.<n>` or `noop.divider.<n>`, so several can sit in one page; the page never draws them
    // itself, the editable list does.

    static let spacePrefix = "noop.space."
    static let dividerPrefix = "noop.divider."

    static func isSpacer(_ id: String) -> Bool { id.hasPrefix(spacePrefix) || id.hasPrefix(dividerPrefix) }

    /// How tall a space is. The size rides in the id (`noop.space.s.<n>`); an id without one, saved
    /// before sizes existed, is medium.
    enum SpaceSize: String, CaseIterable {
        case small = "s", medium = "m", large = "l"
        var height: CGFloat { switch self { case .small: 12; case .medium: 28; case .large: 56 } }
        var title: String { switch self { case .small: "Small space"; case .medium: "Space"; case .large: "Large space" } }
    }

    static func spaceSize(_ id: String) -> SpaceSize {
        let rest = id.dropFirst(spacePrefix.count)
        guard rest.count > 2, rest.dropFirst().first == "." else { return .medium }
        return SpaceSize(rawValue: String(rest.prefix(1))) ?? .medium
    }

    static func newSpacerID(divider: Bool, size: SpaceSize = .medium) -> String {
        let n = String(UUID().uuidString.prefix(8)).lowercased()
        return divider ? dividerPrefix + n : spacePrefix + size.rawValue + "." + n
    }

    static func spacerSection(_ id: String) -> NoopPageSection? {
        if id.hasPrefix(spacePrefix) {
            let size = spaceSize(id)
            return NoopPageSection(id: id, title: size.title, detail: String(localized: "A blank gap, \(Int(size.height)) points tall"), topic: .more)
        }
        if id.hasPrefix(dividerPrefix) { return NoopPageSection(id: id, title: "Divider", detail: "A thin line between sections", topic: .more) }
        return nil
    }

    func save(_ newOrder: [String]) {
        // Reset: nothing taken from this page is left to come back with Aura.
        let reset = newOrder == defaultOrder
        if newOrder != order, reset { NoopTheme.forgetReplaced(page: page) }
        // The start a theme gives a page is never saved: the page goes on following its theme.
        if reset, NoopThemeCards.start(of: page) != nil {
            useDefault()
            NotificationCenter.default.post(name: Self.saved, object: page, userInfo: ["sender": ObjectIdentifier(self)])
            return
        }
        order = newOrder
        // A section now on the page is no longer on offer (Reset can put an offered one back).
        suggestions.removeAll { newOrder.contains($0) }
        UserDefaults.standard.set((reset ? newOrder : keepingUnknown(newOrder)).joined(separator: ","), forKey: orderKey)
        // A section still on offer stays unknown, so saving an edit does not quietly decline it.
        let unseen = Self.unseen(page: page, catalog: catalog).subtracting(newOrder)
        UserDefaults.standard.set(catalog.map(\.id).filter { !suggestions.contains($0) && !unseen.contains($0) }.joined(separator: ","), forKey: knownKey)
        UserDefaults.standard.set(Self.version, forKey: versionKey)
        NotificationCenter.default.post(name: Self.saved, object: page, userInfo: ["sender": ObjectIdentifier(self)])
    }

    var defaultOrder: [String] { Self.standardOrder(page: page, catalog: catalog) }

    /// How each page looks on a fresh install, spaces included.
    /// A page not named here shows its catalog's default-on sections, in catalog order. An arranged page
    /// never moves to a new standard on its own: only sections it has never seen are offered.
    static let standardOrders: [String: [String]] = [
        "today": ["breathe", "tile-sleep", "tile-effort", "stood-out", "six-readings", "recovery-strain-week", "sleep", "water-glass", "day", "event-countdown", "strain-month", "score-calendar", "training-grid", "experiment", "logged"],
        "trends": ["hero", "markers", "changes", "then-now", "bloodwork", "experiments", "explore"],
        "fitness": ["week", "activity", "tally", "routines", "sports", "heatmap", "muscle-load", "tests"],
        "nutrition": ["rings", "training", "meal-plan", "intake-food", "intake-water", "intake-alcohol", "intake-caffeine", "intake-stacks", "intake-nights", "intake-weight", "intake-plants", "myfoods"]
    ]

    /// The page's usual cards that the theme on now left out of its start, and the wearer has not met on this page in any
    /// theme. They stay unknown when the page is saved, so another theme offers them instead of losing them.
    private static func unseen(page: String, catalog: [NoopPageSection]) -> Set<String> {
        guard let start = NoopThemeCards.start(of: page) else { return [] }
        let known = (UserDefaults.standard.string(forKey: "noop.layout.\(page).known") ?? "").split(separator: ",").map(String.init)
        return Set(standardOrders[page] ?? catalog.filter(\.onByDefault).map(\.id)).subtracting(start).subtracting(known).filter { !NoopThemeCards.hides($0) }
    }

    /// A page that was never arranged takes its order again, after something the order hangs on has changed.
    func follow() {
        guard Self.savedOrder(page) == nil, order != defaultOrder else { return }
        order = defaultOrder
    }

    /// Today opens on the theme's header. Another theme's card is left out. A theme may start a page its own way.
    static func standardOrder(page: String, catalog: [NoopPageSection]) -> [String] {
        guard var standard = NoopThemeCards.start(of: page) ?? standardOrders[page] else { return catalog.filter { $0.onByDefault && !NoopThemeCards.hides($0.id) }.map(\.id) }
        if page == "today" { standard = standard.map { $0 == "breathe" ? NoopTheme.of(.current).header : $0 } }
        let ids = Set(catalog.map(\.id))
        return standard.filter { ids.contains($0) && !NoopThemeCards.hides($0) || isSpacer($0) }
    }

    /// Put an offered section in at its default place: after the nearest default section above it.
    func acceptSuggestion(_ id: String) {
        UserDefaults.standard.set(true, forKey: offeredKey(id))
        suggestions.removeAll { $0 == id }
        justAdded = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            NotificationCenter.default.post(name: Self.showSection, object: id)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in
            if self?.justAdded == id { self?.justAdded = nil }
        }
        reloadPlaced()
        var result = order
        let ids = defaultOrder
        if let index = ids.firstIndex(of: id), !result.contains(id) {
            let before = ids[..<index].last { result.contains($0) }
            let at = before.flatMap { result.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            result.insert(id, at: at)
        } else if !result.contains(id) {
            // Not part of the standard look (`offer`): under the page's first section, where it was offered.
            result.insert(id, at: min(1, result.count))
        }
        save(result)
    }

    /// Offer a section that is not part of the page's standard look, until the wearer adds or declines it once.
    func offer(_ id: String) {
        guard !UserDefaults.standard.bool(forKey: offeredKey(id)), !order.contains(id), !suggestions.contains(id),
              catalog.contains(where: { $0.id == id }) else { return }
        suggestions.append(id)
    }

    private func offeredKey(_ id: String) -> String { "noop.layout.\(page).offered.\(id)" }

    /// Decline an offered section: it stays in Add, and is not offered again.
    func declineSuggestion(_ id: String) {
        UserDefaults.standard.set(true, forKey: offeredKey(id))
        reloadPlaced()
        suggestions.removeAll { $0 == id }
        save(order)
    }

    /// Forget the arrangement: the page shows its default, as on a fresh install.
    func useDefault() {
        UserDefaults.standard.removeObject(forKey: orderKey)
        UserDefaults.standard.removeObject(forKey: knownKey)
        suggestions = []
        order = defaultOrder
    }

    /// Puts `id` on `page` right after the first of `after` that is on the page (first when none is), for a
    /// section the wearer's own action asks for: starting a Get younger plan puts "Your plan" under Today's
    /// orb or rings, whichever the page wears. Open pages take it at once.
    static func place(_ id: String, page: String, catalog: [NoopPageSection], after: [String]) {
        let defaults = UserDefaults.standard
        var ids = defaults.string(forKey: orderKey(page)).map { $0.split(separator: ",").map(String.init) }
            ?? standardOrder(page: page, catalog: catalog)
        guard !ids.contains(id) else { return }
        ids.insert(id, at: ids.firstIndex { after.contains($0) }.map { $0 + 1 } ?? 0)
        arrange(ids, page: page, catalog: catalog)
    }

    /// The saved order of `page`, or nil when it was never arranged.
    nonisolated static func savedOrder(_ page: String, in defaults: UserDefaults = .standard) -> [String]? {
        defaults.string(forKey: orderKey(page)).map { $0.split(separator: ",").map(String.init) }
    }

    /// Saves `ids` as the order of `page` from outside it, and open pages take it at once. Nil forgets the
    /// arrangement. Sections still on offer stay on offer.
    static func arrange(_ ids: [String]?, page: String, catalog: [NoopPageSection]) {
        let defaults = UserDefaults.standard
        let knownKey = "noop.layout.\(page).known"
        if let ids {
            let met = defaults.string(forKey: knownKey).map { $0.split(separator: ",").map(String.init) }
            var known = Set(met ?? catalog.map(\.id)).subtracting(unseen(page: page, catalog: catalog))
            known.formUnion(ids.filter { !isSpacer($0) })
            defaults.set(ids.joined(separator: ","), forKey: orderKey(page))
            defaults.set(known.sorted().joined(separator: ","), forKey: knownKey)
            defaults.set(version, forKey: "noop.layout.\(page).version")
        } else {
            defaults.removeObject(forKey: orderKey(page))
            defaults.removeObject(forKey: knownKey)
        }
        NotificationCenter.default.post(name: placed, object: page)
    }

    static let placed = Notification.Name("noop.layout.placed")

    /// Re-reads the saved order after `arrange` changed it.
    private func reloadPlaced() {
        guard let saved = UserDefaults.standard.string(forKey: orderKey) else {
            order = defaultOrder
            return
        }
        let allIDs = catalog.map(\.id)
        order = Self.drawn(saved, page: page, ids: allIDs)
        suggestions.removeAll { order.contains($0) }
    }

    /// Posted to put every open page back on its default at once (the new-look choice).
    static let resetAll = Notification.Name("noop.layout.resetAll")

    /// Whether the wearer has a saved arrangement for `page` that differs from `catalog`'s default.
    static func hasArrangement(page: String, catalog: [NoopPageSection]) -> Bool {
        let defaults = UserDefaults.standard
        guard defaults.integer(forKey: "noop.layout.\(page).version") >= version,
              let saved = defaults.string(forKey: orderKey(page)) else { return false }
        let allIDs = Set(catalog.map(\.id))
        let order = saved.split(separator: ",").map(String.init).filter { (allIDs.contains($0) && !NoopThemeCards.hides($0)) || isSpacer($0) }
        return order != standardOrder(page: page, catalog: catalog)
    }

    /// Every page back on its default: the saved arrangements are forgotten, and pages already open
    /// redraw at once.
    static func resetAllToDefault(pages: [String]) {
        for page in pages {
            UserDefaults.standard.removeObject(forKey: orderKey(page))
            UserDefaults.standard.removeObject(forKey: "noop.layout.\(page).known")
        }
        NoopTheme.forgetReplaced()
        NotificationCenter.default.post(name: resetAll, object: nil)
    }
}

/// The edit session a page holds: the order being edited, kept apart until Save.
struct NoopPageEditing {
    var active = false
    var draft: [String] = []
    var adding = false
    /// Counts saves; each one drops a ripple on the page.
    var saves = 0
    /// Set when Add was opened from the free half beside a lone tile: the sheet offers tiles only,
    /// and the one picked goes in beside it.
    var addBeside: String?
    /// The section whose "Looks" opened the Add sheet: another look of it picked there takes its place.
    var swapping: String?
    /// A section being dragged out of the Add sheet onto the page.
    var incoming: String?
}

/// Builds a page's section switch with each section boxed on its own, so opening a page makes only the types of the
/// sections it shows. As one `@ViewBuilder` type, every section in every theme's look, a page grew so deep that the
/// phone ran out of stack opening it (Stress and Sleep, 25 Dec 2026). Every function that turns a section's id into
/// its view is `@NoopSectionBuilder` and returns `AnyView`.
@MainActor @resultBuilder
enum NoopSectionBuilder {
    static func buildExpression<V: View>(_ section: V) -> AnyView { AnyView(section) }
    static func buildBlock() -> AnyView { AnyView(EmptyView()) }
    static func buildPartialBlock(first: AnyView) -> AnyView { first }
    static func buildPartialBlock(accumulated: AnyView, next: AnyView) -> AnyView { AnyView(TupleView((accumulated, next))) }
    static func buildOptional(_ section: AnyView?) -> AnyView { AnyView(section) }
    static func buildLimitedAvailability(_ section: AnyView) -> AnyView { section }
    // The two ways of a choice stay two views, as SwiftUI's own builder keeps them.
    static func buildEither(first: AnyView) -> AnyView {
        let way: _ConditionalContent<AnyView, AnyView> = ViewBuilder.buildEither(first: first)
        return AnyView(way)
    }
    static func buildEither(second: AnyView) -> AnyView {
        let way: _ConditionalContent<AnyView, AnyView> = ViewBuilder.buildEither(second: second)
        return AnyView(way)
    }
}

/// Lays out a page's sections in the wearer's order. While editing, every section carries a remove
/// disc and can be held and carried to a new place, and the foot of the page offers Add and Reset;
/// otherwise the foot offers Edit. Each step answers with its own tap: picked up, passed, dropped,
/// removed, added, reset.
struct NoopEditableSections<Section: View>: View {
    let layout: NoopPageLayout
    /// The order from before the `--noop-auto-edit` path saved its own.
    @State private var autoEditKept: [String]?
    @Binding var editing: NoopPageEditing
    var spacing: CGFloat = NoopSpace.cardGap
    /// Whether a section has nothing to show right now; it is skipped, or drawn as a placeholder
    /// while editing so it can still be moved or removed.
    var isEmpty: (String) -> Bool = { _ in false }
    /// Fixed content after the last section and before Edit page: part of the page, never part of
    /// its arrangement (You's Settings, 27 Oct 2026). Hidden while editing.
    var trailing: AnyView? = nil
    /// On a split window the first section is a pane before the fold that stays in view (`NoopSectionFlow.leads`).
    var leads = false
    /// Room kept at the top of the column before the fold on a split window (`NoopSectionFlow.firstTop`).
    var firstTop: CGFloat = 0
    @ViewBuilder let section: (String) -> Section

    /// The section being carried, where its middle was when it was picked up, and how far the
    /// finger has moved since. Each section's frame is kept so the carried one can swap places as its
    /// middle passes another's.
    @State private var dragging: String?
    @State private var dragStartMid: CGPoint = .zero
    /// How far the finger has moved, kept out of the page's own state: it changes every frame of a
    /// carry, and as state it redrew every section on the page each frame. Observed, only the carried
    /// section's offset reads it, so only that offset redraws.
    @State private var carryMotion = NoopCarryMotion()
    /// Kept in a reference rather than state: every section reports here on each frame of any layout
    /// animation, and as state each report redrew the whole page, until a phone could not keep up and
    /// stopped answering touches (1 Nov 2026, seen in its own reports).
    @State private var frameStore = NoopSectionFrames()
    private var frames: [String: CGRect] {
        get { frameStore.rects }
        nonmutating set { frameStore.rects = newValue }
    }
    /// One clock for every section's jiggle while editing, read only by each section's rotation.
    @State private var jiggleClock = NoopJiggleClock()
    /// Where the sections sit on screen: for a section carried in from the Add sheet, and the width they
    /// are given. Kept in a reference rather than state: it changes on every scroll frame, and as state it
    /// re-rendered the whole page each frame (thousands of updates a second while scrolling, profiled 25 Oct 2026).
    @State private var screenFrame = NoopFrameBox()
    /// Where a save's wave starts, across the middle of what is in view; a reference for the same reason.
    @State private var waveOrigin = NoopFrameBox()
    /// The wave running through the page after a drop or a save, and how far through it is (0 to 1),
    /// animated linearly so every section reads its own push from the same moment.
    @State private var wave: NoopSurfaceWave?
    @State private var waveProgress: Double = 0
    /// Where a section carried out of the Add sheet is, on screen.
    @State private var incomingDrag = NoopIncomingDrag()
    /// The section whose hold just started editing. Its own taps are switched off before the page swaps
    /// into editing and stay off until that finger has lifted (`NoopLiftWatch`), so the lift opens nothing
    /// behind it (a hold on the plan card opened Your ages, one on the rings opened Recovery, 22 Nov and
    /// again 11 Dec 2026).
    @State private var holding: String?
    /// Where the window splits at the fold, for the columns; a page in a sheet keeps one column.
    @Environment(\.noopWindow) private var window
    @Environment(\.noopInSheet) private var inSheet

    /// What the page draws, in order: its sections, and while editing a "+ Add" in the free half
    /// beside a tile that has no partner.
    private var entries: [String] {
        let ids = (editing.active ? editing.draft : layout.order.filter { !isEmpty($0) }).filter { !NoopPageLayout.withdrawn($0) }
        guard editing.active else { return ids }
        var result: [String] = []
        var index = 0
        while index < ids.count {
            let id = ids[index]
            result.append(id)
            if isHalf(id) {
                if index + 1 < ids.count, isHalf(ids[index + 1]) {
                    result.append(ids[index + 1])
                    index += 1
                } else if dragging == nil {
                    result.append(Self.besidePrefix + id)
                }
            }
            index += 1
        }
        return result
    }

    private static var besidePrefix: String { "noop.add-beside." }
    private func isHalf(_ id: String) -> Bool {
        id.hasPrefix(Self.besidePrefix) || (layout.section(id)?.half ?? false)
    }

    /// One question at a time: while the new-look choice is open on Today, no page offers sections.
    @AppStorage(NoopDefaults.lookChoiceKey) private var lookChoice = ""
    /// Read so the page redraws when food, water or cycle tracking, or medals, are turned on or off.
    @AppStorage(NoopFood.key) private var foodOn = true
    @AppStorage(NoopHydration.key) private var waterOn = true
    @AppStorage(AppModel.cycleAwarenessKey) private var cycleOn = false
    @AppStorage(ProgressMedals.key) private var medalsOn = true
    /// And when another theme's cards come or go.
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    private var offersSuggestions: Bool { !lookChoice.isEmpty || !NoopDefaults.lookChoicePendingAtLaunch }

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        let firstColumn = inSheet ? nil : window.panes(margin: NoopSpace.gutter)?.first.width
        // The section that leads a split page; nil on a phone, so its sections never change there.
        let lead = leads && firstColumn != nil ? entries.first : nil
        NoopSectionFlow(spacing: spacing, splits: !editing.active, firstColumn: firstColumn, leads: leads, firstTop: firstTop,
                        fills: !editing.active && theme.recipe?.card.open == true) {
            // Only a section that has something to show now is offered: one that would sit empty looks like a
            // button that did nothing.
            if !editing.active, offersSuggestions, let id = layout.suggestions.first(where: { !isEmpty($0) && !NoopPageLayout.withdrawn($0) }),
               let info = layout.section(id) {
                suggestionCard(info)
                    .padding(.bottom, 14)
                    .layoutValue(key: NoopFlowSpan.self, value: true)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
            ForEach(entries, id: \.self) { id in
                Group {
                    if id.hasPrefix(Self.besidePrefix) {
                        addBeside(String(id.dropFirst(Self.besidePrefix.count)))
                    } else if id == lead {
                        // Pinned only while the page splits: editing puts it back in one column.
                        entry(id).noopPinnedPane(on: !editing.active)
                    } else {
                        entry(id)
                    }
                }
                .layoutValue(key: NoopHalfWidth.self, value: isHalf(id))
                .id(NoopPageLayout.anchor(id))
                .overlay {
                    if layout.justAdded == id {
                        NoopJustAddedGlow().allowsHitTesting(false)
                    }
                }
                // Each section's place in the page, measured before any carry or wave moves it.
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { frames[id] = proxy.frame(in: .named("noop.sections")) }
                            .onChange(of: proxy.frame(in: .named("noop.sections"))) { _, frame in
                                frames[id] = frame
                                if dragging == id { carryMotion.homeMoves &+= 1 }
                            }
                    }
                }
                .modifier(NoopWaveMotion(wave: wave, id: id, frame: frames[id], progress: waveProgress))
                // Like the Home Screen: hold any section to start editing and carry it in the same
                // press; while editing, a short hold is enough. The press sits on the page's own
                // element, so it survives the switch into editing mid-gesture.
                .modifier(NoopReorderPress(enabled: editing.active && !id.hasPrefix(Self.besidePrefix),
                                           holdSeconds: 0.18) { phase in carry(id, phase) })
                // Outside editing, a hold on any section starts it, alongside the section's own taps.
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                    guard !editing.active else { return }
                    NoopHaptics.prepare()
                    NoopHaptics.play(.enterEdit)
                    // First switch off the held section's taps; the swap into editing waits one pass so the
                    // card still under the finger is the switched-off one when the finger lifts.
                    holding = id
                    DispatchQueue.main.async {
                        editing.draft = layout.editableOrder
                        noopWithAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { editing.active = true }
                    }
                // A header with circles has a hold of its own, whose menu edits the page too.
                }, including: editing.active || hasCircles(id) ? .subviews : .all)
                // The finger that started editing has lifted: the held section takes taps again a moment later, after
                // its own button has seen the same lift while still switched off. Before iOS 18 it waits for editing
                // to end.
                .modifier(NoopLiftWatch { release(id) })
                // Layering and removal belong to the ForEach's own children, or the lifted card
                // would draw under the sections after it.
                .zIndex(dragging == id ? 1 : 0)
                .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
            if let trailing, !editing.active { trailing.layoutValue(key: NoopFlowSpan.self, value: true) }
            foot.padding(.top, 14).layoutValue(key: NoopFlowSpan.self, value: true)
        }
        // Room for Cancel and Save, so the first section's remove disc never sits under them.
        .padding(.top, editing.active ? 52 : 0)
        .coordinateSpace(name: "noop.sections")
        .onChange(of: editing.active) { _, active in if !active { holding = nil } }
        // A section carried out of the Add sheet: the page makes room under the finger as it moves.
        // Only this small observer follows the finger, so the page is not redrawn every frame.
        .background(NoopIncomingObserver(drag: incomingDrag) { point in
            place(incomingAt: CGPoint(x: point.x - screenFrame.rect.minX, y: point.y - screenFrame.rect.minY))
        })
        // The `--noop-auto-edit` path's steps; never there without that launch argument.
        .background {
            if NoopAutoScroll.editsPage, layout.page == "today" { NoopAutoEditListener { autoEdit($0) } }
        }
        // The jiggle's one clock, while editing. Still while the gallery covers the page: nobody can see it rock,
        // and the phone needs the time.
        .background {
            if editing.active && !editing.adding { NoopJiggleTicker(clock: jiggleClock) }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { screenFrame.rect = $0 }
        // A wave starts across the middle of what is in view: the scroll view's visible area, in the sections' space.
        .onGeometryChange(for: CGRect.self) { proxy in
            let middle = proxy.bounds(of: .scrollView)?.midY ?? proxy.size.height / 2
            return CGRect(x: 0, y: middle, width: proxy.size.width, height: 0)
        } action: { waveOrigin.rect = $0 }
        .onChange(of: editing.saves) { send(NoopSurfaceWave(origin: waveOrigin.rect)) }
        // The first entry into the app lands like a section does.
        .onReceive(NotificationCenter.default.publisher(for: .noopWelcomeWave)) { _ in
            send(NoopSurfaceWave(origin: waveOrigin.rect))
        }
        // Leaving the page mid-edit (another tab) drops the unsaved edit rather than keeping it open.
        .onDisappear { if editing.active { editing.active = false } }
        .fullScreenCover(isPresented: $editing.adding, onDismiss: {
            editing.addBeside = nil
            editing.swapping = nil
            // Landed: the page answers with its wave from where it went.
            if let id = incomingDrag.landed, let frame = frames[id] {
                send(NoopSurfaceWave(origin: frame, delay: 0.05, source: id))
            }
            incomingDrag.landed = nil
        }) {
            NoopAddSectionSheet(layout: layout, editing: $editing, drag: incomingDrag, pageWidth: screenFrame.rect.width,
                                isEmpty: isEmpty,
                                section: { id in AnyView(draw(id)) })
        }
    }

    /// One section a later build added, offered on a page the wearer had already arranged.
    private func suggestionCard(_ info: NoopPageSection) -> some View {
        NoopNoticeCard(tint: NoopHTMLColor.blue, eyebrow: "New on this page", title: info.title, message: info.detail,
                       decline: "Not now", accept: "Add it",
                       onDecline: {
                           NoopHaptics.play(.cancel)
                           withAnimation(NoopMotion.reveal) { layout.declineSuggestion(info.id) }
                       },
                       onAccept: {
                           NoopHaptics.play(.add)
                           withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { layout.acceptSuggestion(info.id) }
                       }) {
            Image(systemName: "sparkles").font(.system(size: 15, weight: .semibold))
        }
    }

    /// A page section, or a space or divider the wearer put in.
    @ViewBuilder
    private func draw(_ id: String) -> some View {
        if NoopPageLayout.isSpacer(id) {
            NoopLayoutSpacer(divider: id.hasPrefix(NoopPageLayout.dividerPrefix),
                             height: NoopPageLayout.spaceSize(id).height, editing: editing.active)
        } else {
            section(id)
        }
    }

    /// A section on the page, editing or not. One shape for both: a branch between an editing and a resting
    /// version built every section anew each time editing started or ended (its state, its load, its arrival
    /// motion), so the editing parts below are values that change, never views that come and go around it.
    @ViewBuilder
    private func entry(_ id: String) -> some View {
        let info = layout.section(id)
        Group {
            if editing.active && isEmpty(id) {
                NoopSectionPlaceholder(title: info?.title ?? id, detail: info?.detail ?? "")
            } else {
                // The held section takes no tap until the finger that started editing has lifted, in both modes: the
                // section stays the same view as editing starts, so its own button keeps following that finger and
                // only being switched off at the lift stops it from opening its page.
                draw(id)
                    .disabled(holding == id)
                    .environment(\.noopPageEditing, editing.active)
                    .allowsHitTesting(holding != id && (editing.active ? (info?.liveWhileEditing ?? false) : true))
            }
        }
        .frame(maxWidth: editing.active ? .infinity : nil)
        // While editing the whole width takes the hold, sections whose own touches are off included; so does the held
        // section until its finger lifts, so the touch still has somewhere to end.
        .background {
            Color.clear.contentShape(Rectangle()).allowsHitTesting(editing.active || holding == id)
        }
        // Cards are see-through; a lifted one is backed with the page so nothing shows through it, and casts the
        // shadow. On the backing rather than on the section: a shadow on every section, clear or not, is drawn
        // for each one on every frame of the jiggle.
        .background {
            if dragging == id {
                RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).fill(NoopHTMLColor.canvas)
                    .shadow(color: .black.opacity(0.55), radius: 22, y: 12)
            }
        }
        .scaleEffect(dragging == id ? 1.06 : 1)
        // The gap a section coming from the Add sheet will land in; the drag itself carries its look.
        .opacity(editing.incoming == id ? 0 : dragging == id ? 0.94 : 1)
        .overlay(alignment: .topLeading) {
            if editing.active && (info?.removable ?? true) && dragging == nil {
                Button {
                    NoopHaptics.play(.remove)
                    withAnimation(NoopMotion.swap) { editing.draft.removeAll { $0 == id } }
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .frame(width: 24, height: 24)
                        .background(Color(hex: 0x3A3F45), in: Circle())
                        .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 1))
                        .noopHitTarget()
                }
                .buttonStyle(NoopPlainHitStyle())
                .offset(x: -8, y: -8)
                .accessibilityLabel("Remove \(info?.title ?? id)")
            }
        }
        // Another look of the same thing, picked in the Add sheet, takes this one's place.
        .overlay(alignment: .topTrailing) {
            if editing.active && dragging == nil {
                HStack(spacing: NoopSpace.xs) {
                    if hasCircles(id) {
                        Menu { NoopCirclePlaces(recoveryFixed: NoopTodayCircles.recoveryFixed(id)) } label: { corner("Circles") }
                            .accessibilityHint("Chooses what each circle shows")
                    }
                    if layout.hasOtherLooks(id) {
                        Button {
                            NoopHaptics.play(.tick)
                            editing.swapping = id
                            NoopEditableSections.presentGallery($editing)
                        } label: { corner("Looks") }
                        .accessibilityValue(Text(verbatim: (info?.title ?? id).noopLocalized))
                    }
                }
                .buttonStyle(NoopPlainHitStyle())
                .offset(y: -8)
            }
        }
        // Still while the gallery covers the page: nobody can see it rock, and the phone needs the time.
        .modifier(NoopJiggle(clock: jiggleClock, active: editing.active && !editing.adding && dragging != id,
                             seed: id.hashValue, amplitude: (info?.half ?? false) ? 1.1 : 0.35))
        .modifier(NoopCarryOffset(motion: carryMotion, frames: frameStore, id: id, active: dragging == id, start: dragStartMid))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(editing.active ? (info?.title ?? id) : "")
        .accessibilityActions {
            if editing.active {
                Button("Move up") { move(id, by: -1) }
                Button("Move down") { move(id, by: 1) }
            }
        }
    }

    /// Nutrition's own "rings" are not Today's circles.
    private func hasCircles(_ id: String) -> Bool { layout.page == "today" && NoopTodayCircles.has(id) }

    /// A small button on a section's corner while editing.
    private func corner(_ title: LocalizedStringKey) -> some View {
        Text(title).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
            .foregroundStyle(NoopHTMLColor.ink)
            .padding(.horizontal, 10)
            .frame(minHeight: 24)
            .background(Color(hex: 0x3A3F45), in: Capsule())
            .overlay(Capsule().stroke(Color.black.opacity(0.5), lineWidth: 1))
            .noopHitTarget()
    }

    /// The hold on `id` is over. The order of the lift's own events is not known, so the guard stays a moment longer
    /// than the touch; a newer hold on another section is left alone.
    private func release(_ id: String) {
        guard holding == id else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            if holding == id { holding = nil }
        }
    }

    /// Starts a wave and clears it once it has died away, so the page stops redrawing.
    private func send(_ newWave: NoopSurfaceWave) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            wave = newWave
            waveProgress = 0
        }
        DispatchQueue.main.async {
            withAnimation(.linear(duration: NoopSurfaceWave.duration)) { waveProgress = 1 }
        }
    }

    /// One place up or down, for VoiceOver, which cannot hold and carry.
    private func move(_ id: String, by step: Int) {
        guard let from = editing.draft.firstIndex(of: id) else { return }
        let to = from + step
        guard editing.draft.indices.contains(to) else { return }
        withAnimation(NoopMotion.arrive) { editing.draft.swapAt(from, to) }
    }

    /// Hold to pick a section up, move to carry it; it takes the place of whichever section its
    /// middle passes, and settles where it is when the finger lifts.
    private func carry(_ id: String, _ phase: NoopReorderPress.Phase) {
        switch phase {
        case .began:
            if !editing.active {
                NoopHaptics.prepare()
                editing.draft = layout.editableOrder
                noopWithAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { editing.active = true }
            }
            guard editing.draft.contains(id) else { return }
            NoopHaptics.play(.lift)
            noopWithAnimation(.spring(response: 0.28, dampingFraction: 0.75)) {
                dragging = id
                dragStartMid = frames[id].map { CGPoint(x: $0.midX, y: $0.midY) } ?? .zero
                carryMotion.translation = .zero
            }
        case .moved(let delta):
            guard dragging == id else { return }
            carryMotion.translation = delta
            let point = CGPoint(x: dragStartMid.x + delta.width, y: dragStartMid.y + delta.height)
            let others = editing.draft.filter { $0 != id }
            let target = others.filter { Self.isBefore(frames[$0], point, pageWidth: screenFrame.rect.width) }.count
            if editing.draft.firstIndex(of: id) != target {
                // The others make way the way Home Screen icons do: a quick, soft spring.
                withAnimation(NoopMotion.pop) {
                    var order = others
                    order.insert(id, at: min(target, order.count))
                    editing.draft = order
                }
                NoopHaptics.play(.pass)
            }
        case .ended:
            guard dragging == id else { return }
            noopWithAnimation(.spring(response: 0.36, dampingFraction: 0.72)) {
                dragging = nil
                carryMotion.translation = .zero
            }
            // It lands like a drop: the page moves out from its edges, and the phone feels it.
            NoopHaptics.play(.land)
            if let landed = frames[id] {
                send(NoopSurfaceWave(origin: landed, delay: 0.12, source: id))
            }
        }
    }

    /// One step of the `--noop-auto-edit` path, done through the same code a touch runs. It leaves once as Save does
    /// and once as Cancel does; the order it saved is put back.
    private func autoEdit(_ step: String) {
        switch step {
        case "enter":
            NoopHaptics.prepare()
            NoopHaptics.play(.enterEdit)
            editing.draft = layout.editableOrder
            withAnimation(NoopMotion.swap) { editing.active = true }
        case "drag":
            // A full-width section with two full-width ones after it, carried past both, as a finger would.
            let draft = editing.draft
            let full = { (id: String) -> Bool in
                !(layout.section(id)?.half ?? true) && (frames[id]?.width ?? 0) > screenFrame.rect.width * 0.66
            }
            guard draft.count > 3,
                  let k = (1..<(draft.count - 2)).first(where: { full(draft[$0]) && full(draft[$0 + 1]) && full(draft[$0 + 2]) }),
                  let from = frames[draft[k]], let past = frames[draft[k + 2]] else {
                NoopAutoScroll.autoNote("EDIT-MISSING drag")
                return
            }
            let id = draft[k]
            let distance = past.midY - from.midY + 12
            Task { @MainActor in
                carry(id, .began)
                try? await Task.sleep(for: .milliseconds(250))
                for i in 1...45 {
                    carry(id, .moved(CGSize(width: 0, height: distance * CGFloat(i) / 45)))
                    try? await Task.sleep(for: .milliseconds(16))
                }
                try? await Task.sleep(for: .milliseconds(150))
                carry(id, .ended)
            }
        case "remove":
            guard let id = editing.draft.dropFirst().first(where: {
                !NoopPageLayout.isSpacer($0) && (layout.section($0)?.removable ?? false) && !(layout.section($0)?.half ?? true)
            }) else {
                NoopAutoScroll.autoNote("EDIT-MISSING remove")
                return
            }
            NoopHaptics.play(.remove)
            withAnimation(NoopMotion.swap) { editing.draft.removeAll { $0 == id } }
        case "add-sheet":
            editing.addBeside = nil
            NoopEditableSections.presentGallery($editing)
        case "save":
            // Save as the button does, with the edited draft; `restore` puts the wearer's own order back.
            autoEditKept = layout.order
            layout.saveEdited(editing.draft)
            withAnimation(NoopMotion.swap) { editing.active = false }
            editing.saves += 1
            NoopHaptics.play(.save)
        case "restore":
            if let kept = autoEditKept { layout.save(kept) }
            autoEditKept = nil
        case "leave":
            NoopHaptics.play(.cancel)
            withAnimation(NoopMotion.swap) { editing.active = false }
        default:
            break
        }
    }

    /// The gallery layer appears at once; its own panel springs up and its dim fades in.
    static func presentGallery(_ editing: Binding<NoopPageEditing>) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { editing.wrappedValue.adding = true }
    }

    /// Puts the section coming from the Add sheet where the finger is, the rest making way.
    private func place(incomingAt point: CGPoint) {
        guard let id = editing.incoming else { return }
        let others = editing.draft.filter { $0 != id }
        let target = others.filter { Self.isBefore(frames[$0], point, pageWidth: screenFrame.rect.width) }.count
        guard editing.draft.firstIndex(of: id) != target else { return }
        let first = !editing.draft.contains(id)
        withAnimation(NoopMotion.pop) {
            var order = others
            order.insert(id, at: min(target, order.count))
            editing.draft = order
        }
        NoopHaptics.play(first ? .lift : .pass)
    }

    /// Whether a section sits before the carried one's middle: one wholly above it, or one beside it
    /// in the same row and to its left. A full-width section is passed at its middle.
    private static func isBefore(_ frame: CGRect?, _ point: CGPoint, pageWidth: CGFloat) -> Bool {
        guard let frame else { return false }
        if point.y > frame.maxY { return true }
        if point.y < frame.minY { return false }
        let full = frame.width > pageWidth * 0.66
        return full ? frame.midY < point.y : frame.midX < point.x
    }

    /// The free half beside a lone tile while editing: Add, offering tiles that go in beside it.
    private func addBeside(_ id: String) -> some View {
        Button {
            NoopHaptics.play(.tick)
            editing.addBeside = id
            NoopEditableSections.presentGallery($editing)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 14, weight: .semibold))
                Text("Add").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
            }
            .foregroundStyle(NoopHTMLColor.inkSoft)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(minHeight: NoopSlotPill.height)
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .contentShape(Capsule())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel("Add a tile beside \(layout.section(id)?.title ?? id)")
    }

    @ViewBuilder
    private var foot: some View {
        if editing.active {
            VStack(spacing: 12) {
                // Always offered: a space or a divider can be added however many sections are on the page.
                do {
                    Button { editing.addBeside = nil; NoopEditableSections.presentGallery($editing) } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "plus").font(.system(size: 17, weight: .semibold))
                            Text("Add section").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        }
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 92)
                        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                }
                NoopActionButton(title: "Reset to default", variant: .plain, size: .small) {
                    NoopHaptics.play(.add)
                    withAnimation(NoopMotion.swap) { editing.draft = layout.defaultOrder }
                }
            }
        } else {
            // There if you look for it; it should not catch the eye if you are not.
            Button {
                NoopHaptics.prepare()
                NoopHaptics.play(.enterEdit)
                editing.draft = layout.editableOrder
                withAnimation(NoopMotion.swap) { editing.active = true }
            } label: {
                Text("Edit page")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
        }
    }
}

/// Whether a section is a half-width tile, read by `NoopSectionFlow`.
struct NoopHalfWidth: LayoutValueKey {
    static let defaultValue = false
}

/// Whether a piece of the page runs across both columns of a split page (the offer above the sections, the
/// fixed content and Edit page below them), read by `NoopSectionFlow`.
struct NoopFlowSpan: LayoutValueKey {
    static let defaultValue = false
}

/// The page's sections top to bottom; two half-width tiles in a row share it, a lone one keeps its
/// half and leaves the other free. On a split window (the iPhone Duo open, 17 Dec 2026) the rows go into
/// two columns with the gap on the fold: each row goes to the shorter column, so the first (the page's hero)
/// leads the left one and the two end level.
struct NoopSectionFlow: Layout {
    var spacing: CGFloat
    /// Two columns where the page is wide enough; one while the page is edited, as a carry moves rows in a line.
    var splits = true
    /// The width of the column before the fold on a split window (`NoopWindowMetrics.panes`); nil keeps one column.
    var firstColumn: CGFloat?
    /// Split, the first section (the page's hero) has the column before the fold to itself and every other row
    /// goes after the fold: the hero stays in view as a pane while the cards scroll.
    var leads = false
    /// Split, the column before the fold starts this far down: the page drew its own cards there (Fitness's day).
    var firstTop: CGFloat = 0
    /// A tile without a partner takes the whole row, for a recipe whose cards are open.
    var fills = false
    /// The gap between two tiles in a row.
    static let gap: CGFloat = NoopSpace.cardGap

    static func halfWidth(of width: CGFloat) -> CGFloat { max(0, (width - gap) / 2) }

    private struct Row { var members: [Int]; var half: Bool; var span = false }

    /// A row where it goes: from the flow's top left, its width, and its height.
    private struct Placed { var row: Row; var x: CGFloat; var y: CGFloat; var width: CGFloat; var height: CGFloat }

    private func rows(_ subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var index = 0
        while index < subviews.count {
            if subviews[index][NoopFlowSpan.self] {
                rows.append(Row(members: [index], half: false, span: true))
                index += 1
            } else if subviews[index][NoopHalfWidth.self] {
                if index + 1 < subviews.count, subviews[index + 1][NoopHalfWidth.self] {
                    rows.append(Row(members: [index, index + 1], half: true))
                    index += 2
                } else {
                    rows.append(Row(members: [index], half: !fills))
                    index += 1
                }
            } else {
                rows.append(Row(members: [index], half: false))
                index += 1
            }
        }
        return rows
    }

    private func height(of row: Row, width: CGFloat, _ subviews: Subviews) -> CGFloat {
        let w = row.half ? Self.halfWidth(of: width) : width
        // A section alone in its row is asked once and placed with no height, so it draws as it answered.
        // Two tiles share their row's height, and asked with no height some answer taller than they draw
        // once given it (4 Nov 2026): those are asked again at the height they will get.
        // Asked twice, every section was laid out a second time, and under the fixed height some text drew
        // below its set size. Launch on an iPhone 11 Pro Max, this function in the first second after the
        // first frame: 76 to 82 ms, from 103 to 121 (10 Dec 2026).
        return row.members.map { member in
            let ideal = subviews[member].sizeThatFits(ProposedViewSize(width: w, height: nil)).height
            return row.half ? subviews[member].sizeThatFits(ProposedViewSize(width: w, height: ideal)).height : ideal
        }.max() ?? 0
    }

    /// Every row's place, and the flow's height. In one column each row follows the last; in two each row
    /// takes the shorter column, or, led, the hero the first and every other row the second. A row meant across
    /// the page (the offer above the sections, the fixed content and Edit page below them) would sit on the
    /// crease: it goes after the fold, below both columns.
    private func plan(_ subviews: Subviews, width: CGFloat) -> (rows: [Placed], height: CGFloat) {
        // A page narrower than the window (a sheet) keeps one column.
        let first = firstColumn.flatMap { width - $0 - NoopWindowMetrics.foldGap >= NoopWindowMetrics.columnWidth ? $0 : nil }
        let columns = splits && first != nil
        let widths = columns ? [first ?? 0, width - (first ?? 0) - NoopWindowMetrics.foldGap] : [width]
        var tops: [CGFloat] = columns ? [firstTop, 0] : [0]
        var placed: [Placed] = []
        var led = false
        for row in rows(subviews) {
            if !columns {
                let y = tops[0]
                let h = height(of: row, width: width, subviews)
                placed.append(Placed(row: row, x: 0, y: y, width: width, height: h))
                tops[0] = y + h + spacing
            } else {
                let c: Int
                if row.span {
                    c = 1
                } else if leads {
                    c = led ? 1 : 0
                    led = true
                } else {
                    c = tops[0] <= tops[1] ? 0 : 1
                }
                let y = row.span ? tops.max() ?? 0 : tops[c]
                let h = height(of: row, width: widths[c], subviews)
                placed.append(Placed(row: row, x: c == 0 ? 0 : widths[0] + NoopWindowMetrics.foldGap, y: y,
                                     width: widths[c], height: h))
                tops[c] = y + h + spacing
            }
        }
        return (placed, placed.isEmpty ? 0 : max(0, (tops.max() ?? 0) - spacing))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return CGSize(width: width, height: plan(subviews, width: width).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for place in plan(subviews, width: bounds.width).rows {
            let row = place.row
            let w = row.half ? Self.halfWidth(of: place.width) : place.width
            for (slot, member) in row.members.enumerated() {
                var x = bounds.minX + place.x + CGFloat(slot) * (w + Self.gap)
                // A section narrower than its column sits in its middle, as it did in the old stack.
                if !row.half {
                    let fitted = subviews[member].sizeThatFits(ProposedViewSize(width: w, height: nil)).width
                    x += max(0, (w - fitted) / 2)
                }
                subviews[member].place(at: CGPoint(x: x, y: bounds.minY + place.y), anchor: .topLeading,
                                       proposal: ProposedViewSize(width: w, height: row.half ? place.height : nil))
            }
        }
    }
}

/// A section's share of the wave: nudged along the page and breathing in scale as it passes.
/// A rectangle SwiftUI does not watch: writing it never re-renders anything.
final class NoopFrameBox {
    var rect: CGRect = .zero
}

/// Where each section sits on the page. A reference, for the same reason.
final class NoopSectionFrames {
    var rects: [String: CGRect] = [:]
}

private struct NoopWaveMotion: ViewModifier, Animatable {
    var wave: NoopSurfaceWave?
    var id: String
    var frame: CGRect?
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let motion = reduceMotion || progress >= 1 ? nil
            : wave?.motion(of: id, frame: frame, elapsed: progress * NoopSurfaceWave.duration)
        content
            .scaleEffect(motion?.scale ?? 1)
            .offset(y: motion?.dy ?? 0)
    }
}

/// Hold, then move: a short still press picks a section up, so a swipe that starts on one fails it
/// and the page scrolls. Reports how far the finger has moved vertically since the press began.
private struct NoopReorderPress: ViewModifier {
    enum Phase { case began, moved(CGSize), ended }
    var enabled = true
    var holdSeconds: Double = 0.35
    let onChange: (Phase) -> Void

    func body(content: Content) -> some View {
        // Always attached and switched on or off, never added and removed: a branch on `enabled` here built every
        // section anew each time editing started or ended.
        if #available(iOS 18.0, *) {
            content.gesture(NoopReorderRecognizer(enabled: enabled, holdSeconds: holdSeconds, onChange: onChange))
        } else {
            content
        }
    }
}

/// Tells when every finger on a section has lifted, or the system took the touch away. Always attached, never
/// switched: it only watches, so it holds up no tap and no scroll.
private struct NoopLiftWatch: ViewModifier {
    let onLift: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(NoopLiftRecognizer(onLift: onLift))
        } else {
            content
        }
    }
}

@available(iOS 18.0, *)
private struct NoopLiftRecognizer: UIGestureRecognizerRepresentable {
    let onLift: () -> Void

    func makeUIGestureRecognizer(context: Context) -> NoopLiftDetector {
        let watch = NoopLiftDetector()
        watch.onLift = onLift
        watch.cancelsTouchesInView = false
        watch.delaysTouchesBegan = false
        watch.delaysTouchesEnded = false
        return watch
    }

    func updateUIGestureRecognizer(_ recognizer: NoopLiftDetector, context: Context) {
        recognizer.onLift = onLift
    }
}

/// Never recognises, so it never wins a touch from anything: it cannot be stopped by another gesture and stops none,
/// delays no touch, and fails as the last finger lifts or is cancelled, after reporting it.
final class NoopLiftDetector: UIGestureRecognizer {
    var onLift: (() -> Void)?
    private var down = 0

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        down += touches.count
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lifted(touches.count) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lifted(touches.count) }

    private func lifted(_ count: Int) {
        down = max(0, down - count)
        guard down == 0 else { return }
        onLift?()
        state = .failed
    }

    override func reset() {
        super.reset()
        down = 0
    }
}

/// The Home Screen's jiggle while a page is being edited: each section rocks a little on its own
/// beat, tiles more than whole cards. The section is never wrapped in a timeline: `NoopAnimatedTimeline` draws a
/// resting clock and a running one as two different views, so a wrapped section was built anew, state, load and
/// arrival motion, each time editing started or ended, the Add sheet opened or closed, or it was picked up. Only
/// the angle reads the page's one clock (`NoopJiggleClock`), and only while it rocks.
private struct NoopJiggle: ViewModifier {
    let clock: NoopJiggleClock
    let active: Bool
    let seed: Int
    let amplitude: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.rotationEffect(.degrees(angle))
    }

    private var angle: Double {
        guard active && !reduceMotion else { return 0 }
        let phase = Double(abs(seed % 1000)) / 1000 * .pi * 2
        return amplitude * sin(clock.time * 2 * .pi * 3.4 + phase)
    }
}

/// The press itself, in UIKit so it can drive the page's scroll view: held near the top or bottom of
/// the screen, the page scrolls under the finger, faster the closer it is to the edge, and the carried
/// section moves with it.
@available(iOS 18.0, *)
private struct NoopReorderRecognizer: UIGestureRecognizerRepresentable {
    var enabled: Bool
    var holdSeconds: Double
    let onChange: (NoopReorderPress.Phase) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = holdSeconds
        press.allowableMovement = 10
        press.isEnabled = enabled
        return press
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        context.coordinator.onChange = onChange
        recognizer.minimumPressDuration = holdSeconds
        if recognizer.isEnabled != enabled { recognizer.isEnabled = enabled }
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let coordinator = context.coordinator
        coordinator.onChange = onChange
        switch recognizer.state {
        case .began: coordinator.begin(recognizer)
        case .changed: coordinator.move(recognizer)
        default: coordinator.end()
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(onChange: onChange) }

    @MainActor
    final class Coordinator: NSObject {
        var onChange: (NoopReorderPress.Phase) -> Void
        private weak var scrollView: UIScrollView?
        private var startY: CGFloat = 0
        private var startX: CGFloat = 0
        private var startOffset: CGFloat = 0
        private var fingerY: CGFloat = 0
        private var fingerX: CGFloat = 0
        private var link: CADisplayLink?
        private var scrolling = false

        /// The band at each end of the screen where holding scrolls, and the fastest it goes.
        private static let edge: CGFloat = 120
        private static let topClear: CGFloat = 110
        private static let bottomClear: CGFloat = 120
        private static let maxSpeed: CGFloat = 900

        init(onChange: @escaping (NoopReorderPress.Phase) -> Void) { self.onChange = onChange }

        func begin(_ recognizer: UILongPressGestureRecognizer) {
            scrollView = recognizer.view?.window.flatMap { Self.pageScroller(in: $0, at: recognizer.location(in: $0)) }
            fingerY = recognizer.location(in: recognizer.view?.window).y
            fingerX = recognizer.location(in: recognizer.view?.window).x
            startY = fingerY
            startX = fingerX
            startOffset = scrollView?.contentOffset.y ?? 0
            onChange(.began)
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            // `tick` counts a step of under half a point as not moving; at 120 a second a slow scroll would be.
            link.preferredFrameRateRange = .noopAmbient
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        func move(_ recognizer: UILongPressGestureRecognizer) {
            fingerY = recognizer.location(in: recognizer.view?.window).y
            fingerX = recognizer.location(in: recognizer.view?.window).x
            report()
        }

        func end() {
            link?.invalidate()
            link = nil
            scrolling = false
            onChange(.ended)
        }

        /// The deepest vertically scrolling view under the finger: the page, not a chart inside it.
        private static func pageScroller(in root: UIView, at point: CGPoint) -> UIScrollView? {
            var found: UIScrollView?
            func visit(_ view: UIView) {
                guard !view.isHidden, view.alpha > 0.01 else { return }
                if let scroll = view as? UIScrollView, scroll.isScrollEnabled,
                   scroll.contentSize.height > scroll.bounds.height + 1,
                   scroll.bounds.contains(scroll.convert(point, from: root)) {
                    found = scroll
                }
                view.subviews.forEach(visit)
            }
            visit(root)
            return found
        }

        /// How far the section has travelled in the page: the finger's move plus the page's.
        private func report() {
            let scrolled = (scrollView?.contentOffset.y ?? startOffset) - startOffset
            onChange(.moved(CGSize(width: fingerX - startX, height: fingerY - startY + scrolled)))
        }

        @objc private func tick(_ link: CADisplayLink) {
            guard let scrollView, let window = scrollView.window else { return }
            let height = window.bounds.height
            let top = Self.topClear + Self.edge, bottom = height - Self.bottomClear - Self.edge
            var speed: CGFloat = 0
            if fingerY < top { speed = -Self.maxSpeed * min(1, (top - fingerY) / Self.edge) }
            if fingerY > bottom { speed = Self.maxSpeed * min(1, (fingerY - bottom) / Self.edge) }
            let maxOffset = max(-scrollView.adjustedContentInset.top,
                                scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
            let minOffset = -scrollView.adjustedContentInset.top
            let current = scrollView.contentOffset.y
            let next = min(maxOffset, max(minOffset, current + speed * CGFloat(link.targetTimestamp - link.timestamp)))
            let moving = abs(next - current) > 0.5
            if moving != scrolling {
                // A soft bump when the page starts to carry along, and again when it reaches an end.
                NoopHaptics.play(moving ? .edge : .tick)
                scrolling = moving
            }
            guard moving else { return }
            scrollView.contentOffset.y = next
            report()
        }
    }
}

/// A section with nothing to show yet, drawn while editing so it can still be placed.
private struct NoopSectionPlaceholder: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
            Text(detail.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.vertical, 14)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }
}

/// The size of a card in the Add sheet, known before its section is built, so nothing moves when it is.
struct NoopPreviewSize: Equatable {
    let width: CGFloat
    let height: CGFloat
    /// The width the section is laid out at, as on the page, and how much smaller the card draws it.
    let natural: CGFloat
    let scale: CGFloat
    static let inset: CGFloat = NoopSpace.s
}

/// A section as it looks, in the Add gallery: the section's own view, drawn live with the wearer's data (drawn in
/// code, never a stored picture), as a small model on a card. A card builds its section only
/// after it has stayed in view for a moment, so a fast scroll past dozens of sections builds none of them (a gallery
/// of live sections froze on 4 Dec 2026); until then, and when the section has nothing to show, it shows its one
/// line. Its clocks rest (`noopPageHidden`), so a preview is still and the sheet draws nothing while it rests; its
/// glass is the card fill (`noopSurfaceInList`), as in any list. Equal on what it shows, so the sheet's own redraws
/// pass it by.
///
/// The card never changes its size: when a preview took the height of its section, the list changed its length with
/// every row that passed, and jumped under the finger (24 Dec 2026).
struct NoopSectionPreview<Live: View>: View, Equatable {
    let id: String
    let shelf: NoopPreviewShelf
    let detail: String
    let empty: Bool
    let size: NoopPreviewSize
    @ViewBuilder let live: () -> Live
    @State private var built = false
    /// The section's own height; 0 until it is built, and for one that draws nothing now.
    @State private var height: CGFloat = 0

    var body: some View {
        let room = CGSize(width: size.width - 2 * NoopPreviewSize.inset, height: size.height - 2 * NoopPreviewSize.inset)
        // A tall section is drawn smaller, so the whole of it shows; a very tall one shows its top.
        let scale = height > 0 ? min(size.scale, max(0.3, room.height / height)) : size.scale
        ZStack {
            if height == 0 || empty {
                Text(detail.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                    .multilineTextAlignment(.center).minimumScaleFactor(0.8)
                    .frame(width: room.width, height: room.height)
            }
            if built && !empty {
                live()
                    .frame(width: size.natural)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                    .scaleEffect(scale, anchor: .top)
                    .frame(width: room.width, height: min(room.height, height * scale), alignment: .top)
                    .environment(\.noopPageHidden, true)
                    // With its clocks at rest a draw-in would stay on its first frame, which for dots is nothing.
                    .environment(\.noopReturning, true)
                    .environment(\.noopSurfaceInList, true)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height)
        .background(Color.white.opacity(0.03))
        .clipShape(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .task(id: empty) {
            guard !empty, !built else { return }
            do {
                try await Task.sleep(for: .milliseconds(150))
                try await shelf.turn()
            } catch { return }
            if NoopAutoScroll.editsPage { NoopAutoScroll.autoNote("EDIT-BUILD \(id)") }
            built = true
        }
    }

    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.detail == b.detail && a.empty == b.empty && a.size == b.size
    }
}

/// What the Add gallery keeps while it is open: how far each row is swiped, for a row that leaves the lazy list and
/// comes back, and whose turn it is to be built. Previews that come to rest together are built one after the other,
/// not all in one frame.
@MainActor
final class NoopPreviewShelf {
    var places: [NoopSectionTopic: String] = [:]
    private var free = ContinuousClock.now

    /// Returns when the preview built before this one has had its frames.
    func turn() async throws {
        let mine = max(free, .now)
        free = mine + .milliseconds(80)
        try await Task.sleep(until: mine, clock: .continuous)
    }
}

/// A section's minute or second clock (`.everyMinute`, `.periodic`) that rests where `noopPageHidden` is set: in
/// the Add gallery's previews and on a page kept out of sight. Resting, it draws the time it stopped at; shown
/// again, it starts over from now. The same view either way, so the section keeps its state.
struct NoopSectionClock<Schedule: TimelineSchedule, Content: View>: View {
    private let schedule: Schedule
    private let content: (TimelineViewDefaultContext) -> Content
    @Environment(\.noopPageHidden) private var hidden

    init(_ schedule: Schedule, @ViewBuilder content: @escaping (TimelineViewDefaultContext) -> Content) {
        self.schedule = schedule
        self.content = content
    }

    var body: some View {
        TimelineView(NoopRestingSchedule(base: schedule, resting: hidden), content: content)
    }
}

/// `base`, or a single moment while `resting`.
private struct NoopRestingSchedule<Base: TimelineSchedule>: TimelineSchedule {
    let base: Base
    let resting: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        if resting {
            var first: Date? = startDate
            return AnyIterator {
                defer { first = nil }
                return first
            }
        }
        var dates = base.entries(from: startDate, mode: mode).makeIterator()
        return AnyIterator { dates.next() }
    }
}

/// Pictures the graphics chip draws while its caller waits. Never wait like that in a `Task`: the app has one worker for
/// each core, and enough of them waiting at once stop every task in Aura (the case of an eight-year counter, 25 Dec 2026).
nonisolated enum NoopDrawing {
    /// One picture after the other.
    static let line = DispatchQueue(label: "aura.drawing", qos: .userInitiated)
    /// For the one thing in the wearer's hand, which does not stand in the line.
    static let first = DispatchQueue(label: "aura.drawing.first", qos: .userInitiated)

    static func done<Picture: Sendable>(on queue: DispatchQueue = line, _ draw: @escaping @Sendable () -> Picture) async -> Picture {
        await withCheckedContinuation { next in queue.async { next.resume(returning: draw()) } }
    }
}

/// A decoded-image cache that holds at most `megabytes` of pixels (each insert passes `noopPixelBytes` as its
/// cost) and empties when Aura goes to the background.
func noopImageCache(megabytes: Int) -> NSCache<NSString, UIImage> {
    nonisolated(unsafe) let cache = NSCache<NSString, UIImage>()
    cache.totalCostLimit = megabytes << 20
    _ = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
        cache.removeAllObjects()
    }
    return cache
}

/// The bytes a decoded picture holds.
func noopPixelBytes(_ image: UIImage) -> Int {
    image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
}

/// The picture decoded with its long edge at `maxPixel`, never larger than the source.
func noopDownsample(_ source: CGImageSource?, maxPixel: CGFloat) -> UIImage? {
    let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                   kCGImageSourceCreateThumbnailWithTransform: true,
                   kCGImageSourceShouldCacheImmediately: true,
                   kCGImageSourceThumbnailMaxPixelSize: maxPixel] as CFDictionary
    guard let source, let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
    return UIImage(cgImage: cg)
}

/// Until 11 Dec 2026 the gallery kept a picture of each section in `Caches/gallery-<build>`. Those folders are
/// removed the first time the Add sheet opens in a launch, off the main thread.
@MainActor
private enum NoopOldGalleryPictures {
    private static var done = false

    static func removeOnce() {
        guard !done else { return }
        done = true
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            guard let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first,
                  let all = try? fm.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil) else { return }
            for old in all where old.lastPathComponent.hasPrefix("gallery-") { try? fm.removeItem(at: old) }
        }
    }
}

/// One row of the Add sheet: its name and count, and its cards to swipe through, the next one peeking in. Tiles sit
/// two to a column.
private struct NoopAddRow<Card: View>: View {
    let row: NoopSectionRow
    let shelf: NoopPreviewShelf
    let card: (NoopPageSection) -> Card
    /// The card at the row's leading edge.
    @State private var place: String?

    init(row: NoopSectionRow, shelf: NoopPreviewShelf, start: String?, @ViewBuilder card: @escaping (NoopPageSection) -> Card) {
        self.row = row
        self.shelf = shelf
        self.card = card
        _place = State(initialValue: shelf.places[row.topic] ?? start)
    }

    private var columns: [[NoopPageSection]] {
        let tall = row.topic == .tiles ? 2 : 1
        return stride(from: 0, to: row.sections.count, by: tall).map { Array(row.sections[$0..<min($0 + tall, row.sections.count)]) }
    }

    var body: some View {
        let name = String(localized: "\(row.topic.title) · \(row.sections.count)")
        VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
            NoopSectionLabel(name).padding(.horizontal, NoopSpace.gutter)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: NoopSpace.cardGap) {
                    ForEach(columns, id: \.[0].id) { column in
                        VStack(spacing: NoopSpace.s) {
                            ForEach(column) { card($0) }
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, NoopSpace.gutter, for: .scrollContent)
            // The sheet's own top and bottom margins are not this row's.
            .contentMargins(.vertical, 0, for: .scrollContent)
            .scrollPosition(id: $place)
            .onChange(of: place) { _, id in shelf.places[row.topic] = id }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}

/// Every section the page can hold, in rows by topic, each shown as it looks; the ones on the page carry a tick.
private struct NoopAddSectionSheet<Section: View>: View {
    let layout: NoopPageLayout
    @Binding var editing: NoopPageEditing
    let drag: NoopIncomingDrag
    /// The width the page gives its sections, so a carried one is drawn at the size it will land.
    let pageWidth: CGFloat
    let isEmpty: (String) -> Bool
    let section: (String) -> Section
    @Environment(\.dismiss) private var dismiss
    /// The section held and being carried out onto the page. The finger is in `drag.point`, read only by
    /// `NoopLiftedSection`: as state here it redrew the whole gallery, its live previews too, on every move.
    @State private var lifted: NoopPageSection?
    @State private var sheetOrigin: CGPoint = .zero
    @State private var shelf = NoopPreviewShelf()
    /// The panel is up; it springs in after the layer appears and drops before it goes.
    @State private var shown = false
    /// Down while a preview is held; a touch the system takes away still lands what it carried.
    @GestureState private var holding = false

    /// Hold a preview to lift it; the sheet steps aside and it follows the finger onto the page.
    private func carryOut(_ info: NoopPageSection) -> some Gesture {
        LongPressGesture(minimumDuration: 0.3)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .updating($holding) { _, state, _ in state = true }
            .onChanged { value in
                guard case .second(true, let moving) = value, let moving, lifted != nil || !onPage(info) else { return }
                if lifted == nil {
                    NoopHaptics.play(.lift)
                    editing.incoming = info.id
                    withAnimation(NoopMotion.snap) { lifted = info }
                }
                drag.point = moving.location
            }
            .onEnded { _ in land() }
    }

    /// The same carry, driven by the system's long press so the gallery scrolls freely under a
    /// moving finger and only a still hold picks a preview up, as the Home Screen's gallery does.
    private func carry(_ info: NoopPageSection, _ phase: NoopCarryOutPhase) {
        switch phase {
        case .moved(let point):
            guard lifted != nil || !onPage(info) else { return }
            if lifted == nil {
                NoopHaptics.play(.lift)
                editing.incoming = info.id
                withAnimation(NoopMotion.snap) { lifted = info }
            }
            drag.point = point
        case .ended:
            land()
        }
    }

    private func land() {
                guard let info = lifted else { return }
                if !editing.draft.contains(info.id) { editing.draft.append(info.id) }
                drag.landed = info.id
                drag.point = nil
                NoopHaptics.play(.land)
                // The layer goes at once, so the tile seems to drop straight into its place.
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) {
                    editing.incoming = nil
                    lifted = nil
                    editing.adding = false
                }
    }

    private var offered: [NoopPageSection] { layout.catalog.filter { !NoopPageLayout.withdrawn($0.id) } }

    /// Already on the page. Not the one being carried there now: it is in the draft while the finger holds it.
    private func onPage(_ info: NoopPageSection) -> Bool { editing.draft.contains(info.id) && editing.incoming != info.id }

    private func size(_ info: NoopPageSection, in topic: NoopSectionTopic) -> NoopPreviewSize {
        let page = max(NoopWindowMetrics.columnWidth, min(pageWidth, 400))
        let natural = info.half ? NoopSectionFlow.halfWidth(of: page) : page
        let tile = topic == .tiles
        let width: CGFloat = !tile ? 240 : editing.addBeside == nil ? 156 : natural
        return NoopPreviewSize(width: width, height: tile ? 92 : topic == .headers ? 216 : 164, natural: natural,
                               scale: (width - 2 * NoopPreviewSize.inset) / (tile ? natural : page))
    }

    private func card(_ info: NoopPageSection, in topic: NoopSectionTopic) -> some View {
        let on = onPage(info)
        let fit = size(info, in: topic)
        return VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionPreview(id: info.id, shelf: shelf, detail: info.detail, empty: isEmpty(info.id), size: fit) { section(info.id) }
                .equatable()
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                    .strokeBorder(on ? NoopHTMLColor.inkSoft : NoopHTMLColor.border, lineWidth: on ? 1 : 0.5))
            HStack(spacing: 5) {
                Image(systemName: on ? "checkmark.circle.fill" : "plus.circle.fill").font(.system(size: 14))
                Text(info.title.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(on ? NoopHTMLColor.ink : NoopHTMLColor.inkSoft)
            .padding(.leading, 6)
        }
        .frame(width: fit.width, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(on ? Text(verbatim: info.title.noopLocalized) : Text("Add \(info.title.noopLocalized)"))
        .accessibilityValue(on ? Text("On the page") : Text(verbatim: ""))
        .accessibilityHint(Text(verbatim: info.detail.noopLocalized))
        .accessibilityAddTraits(on ? .isSelected : [])
        .modifier(NoopGalleryItem(info: info, add: add, fallback: carryOut(info)) { carry(info, $0) })
    }

    /// A fresh space and divider each time the sheet opens, so each one added is its own entry.
    @State private var spacers: [NoopPageSection] =
        NoopPageLayout.SpaceSize.allCases.map { NoopPageLayout.spacerSection(NoopPageLayout.newSpacerID(divider: false, size: $0))! }
        + [NoopPageLayout.spacerSection(NoopPageLayout.newSpacerID(divider: true))!]

    private func add(_ info: NoopPageSection) {
        guard !onPage(info) else { return NoopHaptics.play(.tick) }
        NoopHaptics.play(.add)
        withAnimation(NoopMotion.swap) {
            editing.draft = layout.adding(info.id, to: editing.draft, beside: editing.addBeside, swapping: editing.swapping)
        }
        // `addBeside` stays until the layer has gone: clearing it here drew every section's live preview
        // into the gallery in the frame it started to close, which is what froze phones.
        close()
    }

    /// Down and away like a sheet, then the layer goes.
    private func close() {
        // The layer goes when the slide has finished, not after a guessed wait.
        withAnimation(.spring(response: 0.34, dampingFraction: 0.92)) { shown = false } completion: {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { editing.adding = false }
        }
    }

    var body: some View {
        // A full-screen layer with a panel drawn as a sheet, so the panel can slide away while a
        // section is carried out of it and the page shows underneath, as the Home Screen's gallery does.
        ZStack(alignment: .bottom) {
            Color.black.opacity(lifted == nil && shown ? 0.4 : 0)
                .ignoresSafeArea()
                .onTapGesture { close() }
            // Down by its own height and its shadow: wholly below the window, whatever the window's size.
            let away = lifted != nil || !shown
            panel
                .visualEffect { view, proxy in view.offset(y: away ? proxy.size.height + 40 : 0) }
        }
        .onAppear {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { shown = true }
            NoopOldGalleryPictures.removeOnce()
        }
        .overlay(alignment: .topLeading) {
            if let lifted {
                let width = pageWidth
                NoopLiftedSection(drag: drag, origin: sheetOrigin) {
                    section(lifted.id).allowsHitTesting(false)
                        .frame(width: lifted.half ? NoopSectionFlow.halfWidth(of: width) : width)
                        .scaleEffect(1.06)
                        .shadow(color: .black.opacity(0.55), radius: 22, y: 12)
                }
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { sheetOrigin = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { close() }
        .presentationBackground(.clear)
        .animation(.spring(response: 0.42, dampingFraction: 0.88), value: lifted == nil)
        .onChange(of: holding) { _, down in if !down { land() } }
        // The `--noop-auto-edit` path's add: the first section on offer, as a tap on it does.
        .background {
            if NoopAutoScroll.editsPage, layout.page == "today" {
                NoopAutoEditListener { step in
                    guard step == "add" else { return }
                    let missing = offered.filter { !onPage($0) }
                    if let info = missing.first(where: { !$0.half }) ?? missing.first { add(info) } else { NoopAutoScroll.autoNote("EDIT-MISSING add") }
                }
            }
        }
    }

    private static var spacesRow: String { "spaces" }

    /// The rows' names, to jump to one.
    private func names(_ rows: [NoopSectionRow], _ proxy: ScrollViewProxy) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: NoopSpace.xs) {
                ForEach(rows) { row in
                    NoopChip(title: row.topic.title, isOn: false) { proxy.scrollTo(row.id, anchor: .top) }
                }
                NoopChip(title: "Space and lines", isOn: false) { proxy.scrollTo(Self.spacesRow, anchor: .top) }
            }
        }
        .scrollClipDisabled()
        .noopRowFade(bleed: NoopSpace.gutter)
    }

    private var spaces: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel("Space and lines")
            ForEach(spacers) { info in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text(info.detail.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                    }
                    Spacer()
                    Image(systemName: "plus.circle.fill").font(.system(size: 20))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
                .modifier(NoopGalleryItem(info: info, add: add, fallback: carryOut(info)) { carry(info, $0) })
            }
        }
        .padding(.horizontal, NoopSpace.gutter)
    }

    private var panel: some View {
        let rows = editing.addBeside == nil ? NoopSectionRow.rows(offered) : []
        return ScrollViewReader { proxy in
            ScrollView {
                if editing.addBeside == nil {
                    LazyVStack(alignment: .leading, spacing: NoopSpace.sectionGap) {
                        ForEach(rows) { row in
                            NoopAddRow(row: row, shelf: shelf, start: row.sections.first { $0.id == editing.swapping }?.id) {
                                card($0, in: row.topic)
                            }
                        }
                        spaces.id(Self.spacesRow)
                    }
                    .padding(.bottom, 40)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: NoopSectionFlow.gap)], spacing: 18) {
                        ForEach(offered.filter { $0.half && !onPage($0) }) { card($0, in: .tiles) }
                    }
                    .padding(.horizontal, NoopSpace.gutter)
                    .padding(.bottom, 40)
                }
            }
            .noopSheetHeader(top: 18) {
                VStack(spacing: NoopSpace.s) {
                    NoopSheetHeader(title: editing.addBeside == nil ? "Add section" : "Add a tile") { close() }
                    if rows.count >= 5 { names(rows, proxy).padding(.bottom, NoopSpace.xs) }
                }
            }
            .scrollDisabled(lifted != nil)
            // Opened by a section's "Looks": at its row.
            .task {
                if let row = rows.first(where: { $0.sections.contains { $0.id == editing.swapping } }) {
                    proxy.scrollTo(row.id, anchor: .top)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .background(NoopHTMLColor.canvas,
                    in: UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .continuous))
        .padding(.top, 58)
        .ignoresSafeArea(edges: .bottom)
    }
}

/// A hold that lifts a preview out of the Add gallery. On iOS 18 it is a UIKit long press, which
/// leaves the gallery's scroll view to take any touch that moves first; earlier systems keep the
/// SwiftUI gesture.
/// A preview in the Add gallery: a tap adds it, a still hold lifts it out. Not a Button, whose
/// own touch handling would keep the hold from ever reaching the long press.
private struct NoopGalleryItem<Fallback: Gesture>: ViewModifier {
    let info: NoopPageSection
    let add: (NoopPageSection) -> Void
    let fallback: Fallback
    let onCarry: (NoopCarryOutPhase) -> Void

    func body(content: Content) -> some View {
        content
            .onTapGesture { add(info) }
            .modifier(NoopCarryOutPress(fallback: fallback, onChange: onCarry))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { add(info) }
    }
}

private enum NoopCarryOutPhase { case moved(CGPoint), ended }

private struct NoopCarryOutPress<Fallback: Gesture>: ViewModifier {
    let fallback: Fallback
    let onChange: (NoopCarryOutPhase) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(NoopCarryOutRecognizer(onChange: onChange))
        } else {
            content.simultaneousGesture(fallback)
        }
    }
}

@available(iOS 18.0, *)
private struct NoopCarryOutRecognizer: UIGestureRecognizerRepresentable {
    let onChange: (NoopCarryOutPhase) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.35
        press.allowableMovement = 10
        return press
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            onChange(.moved(recognizer.location(in: recognizer.view?.window)))
        case .ended, .cancelled, .failed:
            onChange(.ended)
        default:
            break
        }
    }
}

/// The finger's travel during a carry, read only by the carried section's offset.
@Observable
final class NoopCarryMotion {
    var translation: CGSize = .zero
    /// Counts moves of the carried section's own place, so its offset from the finger is worked out again. As page
    /// state it redrew the whole page each time, and the place reports on every frame of the others' making way.
    var homeMoves = 0
}

/// Moves the carried section with the finger, one to one, without redrawing the page around it.
private struct NoopCarryOffset: ViewModifier {
    var motion: NoopCarryMotion
    let frames: NoopSectionFrames
    let id: String
    let active: Bool
    /// Where its middle was when it was picked up.
    let start: CGPoint

    func body(content: Content) -> some View {
        content.offset(active ? offset : .zero)
    }

    /// Where it was picked up against where its slot now is, plus the finger's travel.
    private var offset: CGSize {
        let _ = motion.homeMoves
        let home = frames.rects[id]
        return CGSize(width: start.x - (home?.midX ?? start.x) + motion.translation.width,
                      height: start.y - (home?.midY ?? start.y) + motion.translation.height)
    }
}

/// The time every section's jiggle reads while a page is edited, written by one `NoopJiggleTicker`.
@Observable
final class NoopJiggleClock {
    var time: Double = 0
}

/// The jiggle's one clock: a single timeline for the whole page rather than one per section. It goes through
/// `NoopAnimatedTimeline`, so it rests with the page, off screen, and with quiet motion.
private struct NoopJiggleTicker: View {
    let clock: NoopJiggleClock

    var body: some View {
        NoopAnimatedTimeline(minimumInterval: 1.0 / 60.0) { context in
            Color.clear
                .onChange(of: context.date, initial: true) { _, date in clock.time = date.timeIntervalSinceReferenceDate }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A section being carried out of the Add sheet: where the finger is on screen, and what landed.
@Observable
final class NoopIncomingDrag {
    var point: CGPoint?
    /// Read only when the sheet closes, never while drawing.
    @ObservationIgnored var landed: String?
}

/// A section carried out of the Add sheet, under the finger. Only this view reads the finger.
private struct NoopLiftedSection<Content: View>: View {
    var drag: NoopIncomingDrag
    let origin: CGPoint
    @ViewBuilder let content: () -> Content

    var body: some View {
        let finger = drag.point ?? .zero
        content().position(x: finger.x - origin.x, y: finger.y - origin.y)
    }
}

/// Follows the finger for the page without redrawing the page.
private struct NoopIncomingObserver: View {
    var drag: NoopIncomingDrag
    let moved: (CGPoint) -> Void

    var body: some View {
        Color.clear
            .onChange(of: drag.point) { _, point in if let point { moved(point) } }
    }
}

/// Hears the `--noop-auto-edit` path's steps (`NoopAutoScroll.pageEditStep`).
private struct NoopAutoEditListener: View {
    let step: (String) -> Void

    var body: some View {
        Color.clear
            .onReceive(NotificationCenter.default.publisher(for: NoopAutoScroll.pageEditStep)) { note in
                if let name = note.object as? String { step(name) }
            }
    }
}

/// Cancel and Save, floating at the top of a page while it is being edited.
struct NoopEditBar: ViewModifier {
    @Binding var editing: NoopPageEditing
    let layout: NoopPageLayout
    /// Opens this page's own Settings (26 Oct 2026). The arrangement is kept, as Save would.
    var settings: (() -> Void)? = nil
    /// The Add sheet is up. Its panel starts just under the bar, and the bar stayed drawn over the page's top above
    /// it, its buttons looking live while the sheet's dim takes every touch there. The bar fades out while the sheet
    /// is up and back when it has gone.
    @State private var galleryUp = false

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if editing.active {
                HStack {
                    NoopActionButton(title: "Cancel", variant: .secondary, size: .small, fullWidth: false) {
                        NoopHaptics.play(.cancel)
                        withAnimation(NoopMotion.swap) { editing.active = false }
                    }
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: NoopControlSize.small.height / 2, style: .continuous))
                    Spacer()
                    if let settings {
                        Button {
                            layout.saveEdited(editing.draft)
                            withAnimation(NoopMotion.swap) { editing.active = false }
                            editing.saves += 1
                            NoopHaptics.play(.tick)
                            settings()
                        } label: {
                            NoopIconDiscShape(size: .small) {
                                Image(systemName: "gearshape").font(.system(size: NoopControlSize.small.icon, weight: .medium))
                            }
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                        .accessibilityLabel("Page settings")
                        .accessibilityHint("Keeps this arrangement and opens the page's settings")
                        Spacer()
                    }
                    NoopActionButton(title: "Save", size: .small, fullWidth: false) {
                        layout.saveEdited(editing.draft)
                        withAnimation(NoopMotion.swap) { editing.active = false }
                        editing.saves += 1
                        NoopHaptics.play(.save)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 14)
                .background {
                    // Solid behind the buttons, fading out under them, so the page reads as passing beneath.
                    LinearGradient(stops: [.init(color: NoopHTMLColor.canvas, location: 0),
                                           .init(color: NoopHTMLColor.canvas, location: 0.7),
                                           .init(color: NoopHTMLColor.canvas.opacity(0), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea(edges: .top)
                }
                .safeAreaPadding(.top, NoopWindow.statusInset)
                .opacity(galleryUp ? 0 : 1)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        // Read here, after the sheet's own change: the sheet comes and goes without animation, the bar fades.
        .onChange(of: editing.adding) { _, adding in withAnimation(NoopMotion.fade) { galleryUp = adding } }
        // On every page that holds a layout, its sections drawn or still loading: from the first time the page
        // shows, the layout follows a reset, a `place` and another copy's save.
        .onAppear { layout.listen() }
    }
}

extension View {
    func noopEditBar(_ editing: Binding<NoopPageEditing>, layout: NoopPageLayout,
                     settings: (() -> Void)? = nil) -> some View {
        modifier(NoopEditBar(editing: editing, layout: layout, settings: settings))
    }
}

/// A blank gap or a thin line the wearer placed between sections. While editing, a faint outline shows
/// where an empty space is, so it can be held and moved.
struct NoopLayoutSpacer: View {
    let divider: Bool
    var height: CGFloat = 28
    var editing = false

    var body: some View {
        Group {
            if divider {
                Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
            } else {
                Color.clear.frame(height: height)
            }
        }
        .frame(maxWidth: .infinity)
        .overlay {
            if editing {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
        .accessibilityHidden(!editing)
    }
}


/// A soft ring of the section's accent that brightens once and fades, around a section just added.
private struct NoopJustAddedGlow: View {
    @Environment(\.noopAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lit = false

    var body: some View {
        RoundedRectangle(cornerRadius: NoopRadius.card + 2, style: .continuous)
            .strokeBorder(accent.fill.opacity(lit ? 0.9 : 0), lineWidth: 2)
            .shadow(color: accent.fill.opacity(lit ? 0.55 : 0), radius: 14)
            .padding(-3)
            .task {
                try? await Task.sleep(for: .milliseconds(450))
                withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeOut(duration: 0.45)) { lit = true }
                try? await Task.sleep(for: .milliseconds(1100))
                withAnimation(.easeIn(duration: 0.6)) { lit = false }
            }
    }
}
