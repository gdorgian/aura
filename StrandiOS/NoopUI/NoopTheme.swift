import Foundation

// MARK: - Themes
//
// One look for the app: Settings › Look and feel › Theme. The theme is one stored value, and only
// the picker (there, or in setup) changes it. It says how things are drawn, and may bring a card of its own or start a page in its own order (`NoopThemeCards`). A
// page the wearer arranged keeps its cards. The surfaces
// and the background always follow it, and so does a page's header until the wearer puts another one there.

struct NoopTheme: Identifiable, Equatable {
    let family: NoopHeroFamily
    let title: String
    /// Its header on Today.
    let header: String

    var id: String { family.rawValue }

    /// The picker's list, in its order: Aura's own seven, then the themes written as recipes (`NoopThemeRecipe.all`).
    static let all: [NoopTheme] = [
        NoopTheme(family: .noop, title: "Aura", header: "breathe"),
        NoopTheme(family: .dials, title: "Dials", header: "rings-dials"),
        NoopTheme(family: .donut, title: "Donuts", header: "rings-donuts"),
        NoopTheme(family: .glance, title: "Glance", header: "rings-glance"),
        NoopTheme(family: .glow, title: "Glow", header: "rings-glow"),
        NoopTheme(family: .outline, title: "Outline", header: "rings-outline"),
        NoopTheme(family: .neon, title: "Neon", header: "rings-neon")
    ] + NoopThemeRecipe.all.map { NoopTheme(family: .kit($0.id), title: $0.name.en, header: $0.headerID) }

    /// A recipe brings its own name in every language.
    var shownTitle: String { family.recipe?.shownName ?? title.noopLocalized }

    static func of(_ family: NoopHeroFamily) -> NoopTheme { all.first { $0.family == family } ?? all[0] }

    /// The theme's stored value, a `NoopHeroFamily`.
    static let key = "noop.theme"
    /// The header Aura had on Today when "Change everything" took it. It comes back with Aura.
    static let auraHeaderKey = "noop.theme.auraHeader"
    /// The looks "Change everything" took from the pages, by page. They come back with Aura.
    static let replacedKey = "noop.theme.replaced"
    /// Today's "Aura now has themes" card was opened or closed, or a theme was picked.
    static let cardSeenKey = "noop.theme.cardSeen"

    // MARK: The first launch

    /// Before themes had a value of their own, Today's first header was the theme: take it from there once, so
    /// nobody's app looks different after the update, or after restoring a backup from before it.
    @MainActor static func start() {
        guard UserDefaults.standard.object(forKey: key) == nil else { return }
        // An order from before the current layout version is dropped when Today opens.
        let current = UserDefaults.standard.integer(forKey: "noop.layout.today.version") >= NoopPageLayout.version
        let found = family(ofToday: current ? NoopPageLayout.savedOrder("today") ?? [] : [])
        UserDefaults.standard.set(found.rawValue, forKey: key)
        // Nobody picked this theme now, so the weather sky stays as it was.
        if !found.wearsSky { UserDefaults.standard.set(UserDefaults.standard.bool(forKey: DaySky.enabledKey), forKey: DaySky.themedKey) }
        if found == .noop { UserDefaults.standard.removeObject(forKey: auraHeaderKey) }
    }

    /// The theme of a Today order from then: its first `rings…` header decides. No order, or a header this build does
    /// not know, is Aura.
    static func family(ofToday order: [String]) -> NoopHeroFamily {
        let first = order.first { $0.hasPrefix("rings") }
        return all.first { $0.header == first }?.family ?? .noop
    }

    // MARK: Looks of a page's own

    struct Page {
        let id: String
        let title: String
        let catalog: [NoopPageSection]
    }

    @MainActor static var pages: [Page] {
        [Page(id: "today", title: "Today", catalog: NoopAct2Screens.todaySections),
         Page(id: "rest", title: "Sleep", catalog: NoopAct1Screens.restSections),
         Page(id: "recovery", title: "Recovery", catalog: NoopRecoveryPage.sections),
         Page(id: "strain", title: "Strain", catalog: NoopStrainPage.sections),
         Page(id: "trends", title: "Trends", catalog: NoopTrendsCatalog.sections),
         Page(id: "nutrition", title: "Nutrition", catalog: NoopNutritionScreen.sections),
         Page(id: "fitness", title: "Fitness", catalog: NoopFitnessHome.pageSections)]
    }

    /// A look of a page's own and the one that follows the theme in its place; no `now` where the page only loses it.
    struct Swap: Codable, Equatable {
        let was: String
        var now: String?
        var at: Int
    }

    /// Cards that are a drawing of their own of a card the themes draw.
    private static let plain = ["sleep-tide": "sleep", "vitals-constellation": "vitals",
                                "night-glass": "night", "night-aurora": "night", "night-dial": "night",
                                "night-performance": "night", "night-ledger": "night"]

    /// The looks of its own that `order` wears, Today's header aside (`header(of:)`). A page whose cards were only
    /// moved, added or removed has none.
    static func ownLooks(_ order: [String], page: String) -> [Swap] {
        var found: [Swap] = []
        // The page's first header is the one it wears. Sleep's cards bring the theme's own (`night`), so there an own
        // header only goes, unless the page has no such card.
        if page == "rest" {
            let headers = order.indices.filter { order[$0].hasPrefix("hero") }
            let hasNight = order.contains { $0.hasPrefix("night") }
            for (n, at) in headers.enumerated() {
                found.append(Swap(was: order[at], now: hasNight || n > 0 ? nil : "night", at: at))
            }
        } else if page != "today", let at = order.firstIndex(where: { $0.hasPrefix("hero") }) {
            let follows = page == "nutrition" ? "hero-ring" : "hero"
            if order[at] != follows { found.append(Swap(was: order[at], now: follows, at: at)) }
        }
        for (at, id) in order.enumerated() {
            // With the plain card on the page too, this one is an extra card, not the page's look.
            guard let follows = plain[id], !order.contains(follows), !found.contains(where: { $0.now == follows }) else { continue }
            found.append(Swap(was: id, now: follows, at: at))
        }
        return found
    }

    /// `order` with each `swap` made: every other card keeps its place.
    static func applying(_ swaps: [Swap], to order: [String]) -> [String] {
        var ids = order
        for swap in swaps {
            if let now = swap.now { put(now, for: swap.was, in: &ids) } else { ids.removeAll { $0 == swap.was } }
        }
        return ids
    }

    /// `order` with the looks `swaps` took from it back where they were, as far as the page still has their cards.
    static func restoring(_ swaps: [Swap], to order: [String], known: Set<String>) -> [String] {
        var ids = order
        let hasHeader = order.contains { $0.hasPrefix("hero") }
        for swap in swaps where known.contains(swap.was) {
            if let now = swap.now {
                put(swap.was, for: now, in: &ids)
            } else if !hasHeader, !ids.contains(swap.was) {
                ids.insert(swap.was, at: min(swap.at, ids.count))
            }
        }
        return ids
    }

    /// `new` in the place of `old`; if it is already on the page, the two change places, so nothing is lost and
    /// nothing is there twice.
    private static func put(_ new: String, for old: String, in ids: inout [String]) {
        guard let at = ids.firstIndex(of: old) else { return }
        if let other = ids.firstIndex(of: new) { ids.swapAt(at, other) } else { ids[at] = new }
    }

    /// The header `today` wears: its first orb, zones or rings, or the big heart rate at the very top. Nil when the
    /// wearer took it away.
    static func header(of today: [String]) -> String? {
        today.first { $0 == "breathe" || $0 == "heart-zones" || $0.hasPrefix("rings") } ?? today.first.flatMap { $0 == "heart-big" ? $0 : nil }
    }

    // MARK: Picking one

    /// The pages that would keep a look of their own beside `theme`: what the picker asks about, by name.
    @MainActor static func customizedPages(for theme: NoopTheme) -> [String] {
        pages.filter { page in
            guard let saved = NoopPageLayout.savedOrder(page.id) else { return false }
            if page.id == "today", let header = header(of: saved), page.catalog.contains(where: { $0.id == header }),
               header != of(.current).header, header != theme.header { return true }
            return !ownLooks(saved, page: page.id).isEmpty
        }.map(\.title)
    }

    /// Puts `theme` on, on every open page at once. `everything` also changes the headers and looks the pages have of
    /// their own; their cards and order stay either way. Back in Aura, the looks that were taken return.
    @MainActor static func choose(_ theme: NoopTheme, everything: Bool) {
        let defaults = UserDefaults.standard
        let from = of(.current), home = theme.family == .noop
        defaults.set(theme.id, forKey: key)
        defaults.set(true, forKey: cardSeenKey)
        if theme != from { defaults.removeObject(forKey: DaySky.themedKey) }
        let taken = replaced
        var kept = home ? [:] : taken
        for page in pages {
            guard let saved = NoopPageLayout.savedOrder(page.id) else {
                // Never arranged, so it follows by itself: the theme's header on Today, and its own cards.
                NoopPageLayout.arrange(nil, page: page.id, catalog: page.catalog)
                continue
            }
            var ids = saved
            if everything {
                let own = ownLooks(ids, page: page.id)
                ids = applying(own, to: ids)
                // A look taken earlier in its place is the one Aura had.
                let before = kept[page.id] ?? []
                if !home, !own.isEmpty {
                    kept[page.id] = before + own.filter { swap in !before.contains { $0.now == swap.now } }
                }
            }
            let known = Set(page.catalog.map(\.id))
            if home { ids = restoring(taken[page.id] ?? [], to: ids, known: known) }
            if page.id == "today" {
                ids = today(ids, from: from, to: theme, everything: everything, known: known)
            }
            if ids != saved { NoopPageLayout.arrange(ids, page: page.id, catalog: page.catalog) }
        }
        store(kept)
        if theme.family != .neon { NoopNeonStore.shared.empty() }
        if home { defaults.removeObject(forKey: auraHeaderKey) }
    }

    /// Today with its header changed with the theme: always when it wore the old theme's, and with `everything` when it
    /// wore one of its own. A Today without a header stays without.
    private static func today(_ order: [String], from: NoopTheme, to theme: NoopTheme, everything: Bool, known: Set<String>) -> [String] {
        guard let header = header(of: order) else { return order }
        let defaults = UserDefaults.standard
        // A header of a later build is not drawn here, so it is nobody's choice to keep.
        let own = header != from.header && known.contains(header)
        guard !own || (everything && header != theme.header) else { return order }
        let before = defaults.string(forKey: auraHeaderKey)
        if own, theme.family != .noop, before == nil { defaults.set(header, forKey: auraHeaderKey) }
        let new = theme.family == .noop ? before.flatMap { $0.isEmpty || known.contains($0) ? $0 : nil } ?? theme.header : theme.header
        var ids = order
        // "" is an earlier build's note that Today had no header.
        if new.isEmpty { ids.removeAll { $0 == header } } else { put(new, for: header, in: &ids) }
        return ids
    }

    /// What "Change everything" took, by page.
    private static var replaced: [String: [Swap]] {
        UserDefaults.standard.data(forKey: replacedKey).flatMap { try? JSONDecoder().decode([String: [Swap]].self, from: $0) } ?? [:]
    }

    private static func store(_ taken: [String: [Swap]]) {
        guard !taken.isEmpty, let data = try? JSONEncoder().encode(taken) else {
            UserDefaults.standard.removeObject(forKey: replacedKey)
            return
        }
        UserDefaults.standard.set(data, forKey: replacedKey)
    }

    /// A page put back on its default has nothing left to return with Aura. All of them without a `page`.
    static func forgetReplaced(page: String? = nil) {
        var taken = page == nil ? [:] : replaced
        if let page { taken[page] = nil }
        store(taken)
        if page == nil || page == "today" { UserDefaults.standard.removeObject(forKey: auraHeaderKey) }
    }
}
