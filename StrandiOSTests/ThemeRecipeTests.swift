import StrandAnalytics
import SwiftUI
import WhoopStore
import XCTest
@testable import NOOP_Staging

/// Every theme written as a recipe, and the cards themes bring. A new recipe is checked by being in the list.
@MainActor
final class ThemeRecipeTests: XCTestCase {
    /// The example in docs/fork/adding-a-theme.md: a name, and Aura's look for the rest.
    private let smallest = NoopThemeRecipe(id: "example", name: .init(en: "Example", de: "Beispiel", es: "Ejemplo", ka: "მაგალითი", ru: "Пример"))
    private var recipes: [NoopThemeRecipe] { NoopThemeRecipe.all + [.glance, smallest] }

    /// Two families are compared by their stored names, so reading a name must not compare.
    func testEveryThemeIsFoundByItsStoredName() {
        XCTAssertEqual(NoopHeroFamily.allCases.map(\.rawValue).prefix(7), ["noop", "dials", "donut", "glance", "glow", "outline", "neon"])
        for family in NoopHeroFamily.allCases { XCTAssertEqual(NoopHeroFamily(rawValue: family.rawValue), family) }
        XCTAssertEqual(Set(NoopHeroFamily.allCases).count, NoopHeroFamily.allCases.count)
    }

    private var keys: [String] { BackupAuraState.pageLayoutKeys + BackupAuraState.themeKeys + [NoopTheme.cardSeenKey] }
    private var before: [String: Any] = [:]

    override func setUp() {
        for key in keys {
            before[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
        for page in NoopTheme.pages { UserDefaults.standard.set(NoopPageLayout.version, forKey: "noop.layout.\(page.id).version") }
    }

    override func tearDown() {
        for key in keys { UserDefaults.standard.set(before[key], forKey: key) }
        before = [:]
    }

    // MARK: Every recipe

    func testEveryIDIsItsOwnAndPlain() {
        let ids = NoopHeroFamily.allCases.map(\.rawValue)
        XCTAssertEqual(Set(ids).count, ids.count)
        for recipe in recipes {
            XCTAssertNotNil(recipe.id.range(of: "^[a-z][a-z0-9-]*$", options: .regularExpression), recipe.id)
        }
        for recipe in NoopThemeRecipe.all { XCTAssertEqual(NoopHeroFamily(rawValue: recipe.id)?.recipe, recipe) }
        // Stored in settings and backups: once a build had one, it never changes.
        XCTAssertTrue(Set(ids).isSuperset(of: ["halo", "forest", "volt", "clay", "flare", "grain", "summit"]))
    }

    func testEveryNameIsThereInFiveLanguages() {
        for recipe in recipes {
            for language in ["en", "de", "es", "ka", "ru"] {
                let name = recipe.name.text(language)
                XCTAssertEqual(name, name.trimmingCharacters(in: .whitespacesAndNewlines))
                XCTAssertTrue((1...14).contains(name.count), "\(recipe.id) \(language)")
            }
        }
        let names = NoopTheme.all.map { $0.title.lowercased() }
        XCTAssertEqual(Set(names).count, names.count)
    }

    func testTheSmallWordsCanBeReadOnTheCard() {
        for recipe in recipes {
            let card = recipe.card, tones = recipe.tones, scores = recipe.scores
            var words: [String: NoopKitColor] = ["Aura's white": 0xEDF1EF, "Aura's soft grey": 0xC6CEC9, "Aura's copy": 0xABB3AE, "card.quiet": card.quiet]
            if recipe.titles == .toned || tones.figures != .none {
                words.merge(["night": tones.night, "energy": tones.energy, "heart": tones.heart, "breath": tones.breath,
                             "move": tones.move, "body": tones.body, "neutral": tones.neutral]) { $1 }
            }
            words.merge(["low": scores.low, "medium": scores.medium, "high": scores.high, "sleep score": scores.sleep, "strain": scores.strain]) { $1 }
            for (name, color) in words {
                XCTAssertGreaterThanOrEqual(contrast(color, card.fill), 4.5, "\(recipe.id): \(name) on the card")
            }
            for (name, page) in ["today": recipe.page.today, "sleep": recipe.page.sleep, "recovery": recipe.page.recovery, "strain": recipe.page.strain,
                                 "other": recipe.page.other, "foot": recipe.page.foot, "panel": recipe.page.panel ?? recipe.page.foot] {
                XCTAssertGreaterThanOrEqual(contrast(0xC6CEC9, page), 4.5, "\(recipe.id): Aura's soft grey on page.\(name)")
            }
            for ink in [recipe.page.red, recipe.page.blue].compactMap({ $0 }) {
                XCTAssertGreaterThanOrEqual(contrast(ink, recipe.page.other), 4.5, "\(recipe.id): a red or blue word on the page")
            }
            // The large figure in the ring.
            for color in [scores.low, scores.medium, scores.high] {
                XCTAssertGreaterThanOrEqual(contrast(color, recipe.page.recovery), 3, "\(recipe.id): a recovery figure on its page")
            }
            // White on the filled button.
            if let button = recipe.button { XCTAssertGreaterThanOrEqual(contrast(0xFFFFFF, button), 4.5, recipe.id) }
            if let pill = recipe.tabPill, let selected = recipe.selected { XCTAssertGreaterThanOrEqual(contrast(selected, pill), 4.5, recipe.id) }
            if let selected = recipe.selected { XCTAssertGreaterThanOrEqual(contrast(selected, recipe.page.foot), 4.5, recipe.id) }
        }
    }

    /// A word always stands beside recovery; the colours differ as well, for everyone.
    func testLowMediumAndHighCanBeToldApart() {
        XCTAssertEqual(Set([20, 50, 80].map { NoopThemeRecipe.band($0) }).count, 3)
        for recipe in recipes {
            let bands = [recipe.scores.low, recipe.scores.medium, recipe.scores.high]
            for sight in Sight.allCases {
                for (a, b) in [(0, 1), (1, 2), (0, 2)] {
                    XCTAssertGreaterThan(distance(bands[a], bands[b], sight), 10, "\(recipe.id) \(sight): bands \(a) and \(b)")
                }
            }
        }
    }

    func testNumbersAreInTheKitsReach() {
        for recipe in recipes {
            XCTAssertTrue((0.04...0.16).contains(recipe.ring.width), recipe.id)
            XCTAssertTrue((160...260).contains(recipe.ring.page), recipe.id)
            XCTAssertTrue((0...1).contains(recipe.ring.glow), recipe.id)
            XCTAssertTrue((0.25...2).contains(recipe.ring.reach), recipe.id)
            XCTAssertTrue((0...0.4).contains(recipe.card.rim), recipe.id)
            XCTAssertTrue((0...0.4).contains(recipe.card.wash), recipe.id)
            XCTAssertTrue((0...32).contains(recipe.card.corner), recipe.id)
            XCTAssertTrue((3...14).contains(recipe.bars.height), recipe.id)
            XCTAssertTrue(recipe.bars.marker == 0 || (recipe.bars.height...30).contains(recipe.bars.marker), recipe.id)
            XCTAssertTrue((0.6...1).contains(recipe.ring.large), recipe.id)
            // A bar across the screen has a colour of its own to be drawn in.
            XCTAssertTrue(!recipe.barWide || recipe.bar != nil, recipe.id)
            XCTAssertTrue((0...12).contains(recipe.ring.bar), recipe.id)
        }
    }

    /// Choices the kit got later are off unless a recipe names them, so the themes before them stay as they were.
    func testLaterChoicesAreOffByDefault() {
        for recipe in [NoopThemeRecipe.aura, .halo, .forest, smallest] {
            XCTAssertNil(recipe.page.light, recipe.id)
            XCTAssertEqual(recipe.ring.large, 0.8, recipe.id)
            XCTAssertFalse(recipe.ring.inside || recipe.ring.label || recipe.ring.white || recipe.lit || recipe.barWide, recipe.id)
            XCTAssertEqual(recipe.ring.glow, 0, recipe.id)
            XCTAssertNil(recipe.bars.zone, recipe.id)
            XCTAssertEqual(recipe.bars.marker, 12, recipe.id)
            XCTAssertNotEqual(recipe.titles, .white, recipe.id)
            XCTAssertTrue(recipe.ring.outer && recipe.ring.scale, recipe.id)
            XCTAssertEqual(recipe.ages, .lines, recipe.id)
            XCTAssertEqual(recipe.bars.halo, 0, recipe.id)
            XCTAssertNil(recipe.bars.normal, recipe.id)
            XCTAssertNil(recipe.stress, recipe.id)
            XCTAssertNil(recipe.pageTitle, recipe.id)
            XCTAssertNil(NoopThemeCards.starts[recipe.id], recipe.id)
            XCTAssertFalse(recipe.titles == .page || recipe.tab.writes || recipe.night == .tracks || recipe.figures == .condensed, recipe.id)
        }
        // Aura's own themes by name: a new theme may use everything the kit has.
        let own: [NoopThemeRecipe] = [.halo, .forest, .volt, .clay, .flare, .grain, .summit]
        for recipe in own.filter({ $0 != .grain }) + [.aura, .glance, smallest] {
            XCTAssertTrue(recipe.sand == nil && recipe.controlFill == nil && recipe.page.top == nil, recipe.id)
            XCTAssertFalse(recipe.card.open || recipe.header == .sentence || recipe.night == .stream || recipe.tab == .apart || recipe.figures == .rounded || recipe.ages == .band, recipe.id)
        }
        for recipe in own.filter({ $0 != .flare }) + [.aura, smallest] {
            XCTAssertNotEqual(recipe.ring.style, .threads, recipe.id)
            XCTAssertNotEqual(recipe.page.scene, .lake, recipe.id)
            XCTAssertNil(recipe.button, recipe.id)
            XCTAssertNil(recipe.tabPill, recipe.id)
            XCTAssertNil(recipe.tones.signal, recipe.id)
            XCTAssertNil(recipe.intake, recipe.id)
            XCTAssertFalse(recipe.header == .panel || recipe.titles == .signed || recipe.figures == .plain || recipe.trends == .lines || recipe.night == .joined && recipe != .summit, recipe.id)
        }
    }

    /// Orange is for what can be pressed: no reading, score or verdict wears it.
    func testClayKeepsItsOrangeForButtons() {
        let clay = NoopThemeRecipe.clay, t = clay.tones, s = clay.scores
        let readings = [t.night, t.energy, t.heart, t.breath, t.move, t.body, t.neutral, s.low, s.medium, s.high, s.sleep, s.strain,
                        clay.bars.normal!, clay.stress!.low, clay.stress!.medium, clay.stress!.high]
        XCTAssertFalse(readings.contains(clay.selected!))
        // Asleep behind the stress of the day is not the workout's blue.
        XCTAssertNotEqual(t.night, t.move)
    }

    /// Blue is for what can be pressed: no reading, score or verdict wears it.
    func testFlareKeepsItsBlueForButtons() {
        let flare = NoopThemeRecipe.flare, t = flare.tones, s = flare.scores
        let readings = [t.night, t.energy, t.heart, t.breath, t.move, t.body, t.neutral, t.signal!, s.low, s.medium, s.high, s.sleep, s.strain,
                        flare.intake!.water, flare.intake!.protein]
        XCTAssertFalse(readings.contains(flare.selected!) || readings.contains(flare.button!))
        pick("flare")
        for key in ["hrv", "resp_rate", "spo2"] { XCTAssertEqual(NoopGlowTopic.of(measure: key), .breath, key) }
        pick("noop")
        XCTAssertEqual(NoopGlowTopic.of(measure: "hrv"), .night)
    }

    // MARK: The ring of threads and the lake

    private func ring(_ life: Double, _ color: Color = .green, radius: CGFloat = 54, seed: Double = NoopThreadSeed.recovery) -> NoopThreadPress.Key {
        NoopThreadPress.Key(life: life, color: color, radius: radius, seed: seed, scale: 3)
    }

    func testARingIsDrawnOnceForItsScoreSizeAndColour() throws {
        XCTAssertEqual(ring(0.781), ring(0.784))
        XCTAssertNotEqual(ring(0.78), ring(0.79))
        XCTAssertNotEqual(ring(0.78), ring(0.78, .red))
        XCTAssertNotEqual(ring(0.78), ring(0.78, radius: 76))
        XCTAssertNotEqual(ring(0.78), ring(0.78, seed: NoopThreadSeed.sleep))
        XCTAssertEqual(ring(1.4), ring(1))
        XCTAssertEqual(ring(.nan), ring(0))
        let first = try XCTUnwrap(NoopThreadPress.draw(ring(0.78)))
        XCTAssertTrue(first === NoopThreadPress.draw(ring(0.784)))
        XCTAssertTrue(first === NoopThreadPress.kept(ring(0.78)))
    }

    /// Today's three rings and a page's one fit many times over, and the largest ring is still under the limit.
    func testTheRingsKeepWithinTheirLimit() {
        let today = ring(1), largest = ring(1, radius: 900)
        XCTAssertEqual(today.side % 2, 0)
        XCTAssertLessThan(3 * today.side * today.side * 4, NoopThreadPress.megabytes << 20 / 3)
        XCTAssertLessThan(largest.side * largest.side * 4, NoopThreadPress.megabytes << 20)
    }

    func testTheLakeFollowsTheTimeOfDay() {
        XCTAssertEqual(DaySky.Light.allCases.map(NoopLake.of), [.dawn, .day, .day, .day, .evening, .night, .night])
        for lake in NoopLake.allCases {
            XCTAssertNotNil(lake.picture(.full), lake.rawValue)
            XCTAssertNotNil(lake.picture(.soft), lake.rawValue)
        }
        XCTAssertNotNil(NoopLake.day.picture(.small))
    }

    /// The lake is there while the weather is off, which it is until the wearer turns it on; then the live sky shows.
    func testTheLakeStepsAsideForTheWeather() {
        let flare = NoopHeroFamily(rawValue: "flare")!, land = UserDefaults.standard.object(forKey: DaySky.landKey)
        defer { UserDefaults.standard.set(land, forKey: DaySky.landKey) }
        XCTAssertFalse(flare.wearsSky)
        // A landscape belongs to the live sky.
        for scene in [DaySky.Land.none, .sea] {
            UserDefaults.standard.set(scene.rawValue, forKey: DaySky.landKey)
            XCTAssertTrue(NoopLake.isBehindToday(weather: false, theme: flare))
            XCTAssertFalse(NoopLake.isBehindToday(weather: true, theme: flare))
        }
        XCTAssertFalse(NoopLake.isBehindToday(weather: false, theme: NoopHeroFamily(rawValue: "volt")!))
        XCTAssertFalse(NoopLake.isBehindToday(weather: false, theme: .noop))
    }

    /// A bar between your own low and high: 0 and 1 are its ends, and a reading past them says so.
    func testABarRunsFromYourLowToYourHigh() throws {
        let reach = try XCTUnwrap(NoopOutlineReach(66, usual: 51...71) { "\(Int($0))" })
        XCTAssertEqual(NoopKitBar.within(reach.fill, reach.aim!), 0.75, accuracy: 1e-9)
        XCTAssertEqual(reach.ends, .init(low: "51", high: "71"))
        XCTAssertTrue(reach.usual)
        let above = try XCTUnwrap(NoopOutlineReach(80, usual: 51...71))
        XCTAssertGreaterThan(NoopKitBar.within(above.fill, above.aim!), 1)
        XCTAssertNil(above.ends)
    }

    func testAVitalSaysWhereItStands() {
        func vital(_ at: CGFloat, outside: Bool = false, baseline: CGFloat = 0.5, key: String = "hrv") -> Act2Vital {
            Act2Vital(key: key, name: "", value: "", unit: "", window: "", delta: "", plain: "", lowLabel: "", baselineLabel: "", highLabel: "",
                      bandStart: 0.3, bandWidth: 0.4, baseline: baseline, position: at, outside: outside)
        }
        XCTAssertEqual(NoopKitVitalRow.word(vital(0.5)), String(localized: "Normal"))
        XCTAssertEqual(NoopKitVitalRow.word(vital(0.9, outside: true)), String(localized: "Above normal"))
        XCTAssertEqual(NoopKitVitalRow.word(vital(0.1, outside: true)), String(localized: "Below normal"))
        XCTAssertNil(NoopKitVitalRow.word(vital(0.5, baseline: -1)))
        XCTAssertNotNil(NoopKitVitalRow.word(vital(0.5, baseline: -1, key: "spo2")))
    }

    func testVolt() {
        let volt = NoopThemeRecipe.volt
        XCTAssertEqual(volt.ring.glow, 1)
        XCTAssertTrue(volt.ring.inside && volt.ages == .ring && volt.lit && volt.barWide)
        // On the ring of body age: younger is green, older yellow, and your own age is not older.
        XCTAssertFalse(NoopKitAgeRing.isOlder(0.5))
        XCTAssertEqual(NoopKitAgeRing.color(volt, 0.34), Color(hex: volt.scores.high))
        XCTAssertEqual(NoopKitAgeRing.color(volt, 0.66), Color(hex: volt.scores.medium))
    }

    /// Plain values and the kit's own choices, so no picture, file or address can come with a theme.
    func testARecipeHoldsNothingButPlainValues() {
        func check(_ value: Any, _ path: String) {
            let mirror = Mirror(reflecting: value)
            if mirror.displayStyle == .struct || mirror.displayStyle == .optional {
                for child in mirror.children { check(child.value, path + "." + (child.label ?? "")) }
            } else if mirror.displayStyle != .enum {
                XCTAssertTrue(value is NoopKitColor || value is Double || value is Bool || value is String, path)
                if value is String { XCTAssertTrue(path.hasSuffix(".id") || path.contains(".name."), path) }
            }
        }
        for recipe in recipes { check(recipe, recipe.id) }
    }

    func testEveryRecipeDrawsItsPreview() {
        for recipe in recipes {
            XCTAssertNotNil(ImageRenderer(content: NoopKitMiniature(recipe: recipe).frame(width: 150)).uiImage, recipe.id)
        }
    }

    // MARK: A theme this build does not know

    func testAnUnknownThemeIsDrawnAsAuraAndStaysStored() {
        UserDefaults.standard.set("not-in-this-build", forKey: NoopTheme.key)
        XCTAssertEqual(NoopHeroFamily.current, .noop)
        XCTAssertNil(NoopHeroFamily(rawValue: "not-in-this-build"))
        XCTAssertEqual(UserDefaults.standard.string(forKey: NoopTheme.key), "not-in-this-build")
        // Its header on Today gives way to Aura's; the cards stay.
        UserDefaults.standard.set("day,rings-not-in-this-build,logged", forKey: NoopPageLayout.orderKey("today"))
        XCTAssertEqual(today().order, ["day", "breathe", "logged"])
        XCTAssertEqual(NoopPageLayout.savedOrder("today"), ["day", "rings-not-in-this-build", "logged"])
    }

    // MARK: Cards of a theme

    private let card = NoopStoodOutCard.section.id
    private func today() -> NoopPageLayout {
        let layout = NoopPageLayout(page: "today", catalog: NoopAct2Screens.todaySections)
        layout.listen()
        return layout
    }
    private func pick(_ id: String) { NoopTheme.choose(.of(NoopHeroFamily(rawValue: id)!), everything: false) }

    func testEveryThemeCardNamesAThemeThatExists() {
        for card in NoopThemeCards.all {
            XCTAssertEqual(NoopAct2Screens.todaySections.filter { $0.id == card.id }.count, 1)
            if let theme = card.theme { XCTAssertNotNil(NoopHeroFamily(rawValue: theme), card.id) }
        }
    }

    func testAPageNeverArrangedHasTheCardOnlyInItsTheme() {
        let page = today(), aura = page.order
        XCTAssertFalse(aura.contains(card))
        pick("halo")
        XCTAssertTrue(page.order.contains(card))
        XCTAssertEqual(page.order.filter { $0 != card }.dropFirst(), aura.dropFirst())
        pick("forest")
        XCTAssertFalse(page.order.contains(card))
        pick("noop")
        XCTAssertEqual(page.order, aura)
        XCTAssertNil(NoopPageLayout.savedOrder("today"))
    }

    func testAnArrangedPageIsLeftAloneAndOnlyOffersTheCard() {
        today().save(["breathe", "logged", "day"])
        // As an earlier build left it: the card is unknown there.
        UserDefaults.standard.set("breathe,logged,day", forKey: "noop.layout.today.known")
        pick("halo")
        let opened = today()
        XCTAssertEqual(opened.order, ["rings-halo", "logged", "day"])
        XCTAssertFalse(opened.suggestions.contains(card))
        XCTAssertFalse(NoopPageLayout.withdrawn(card))
        pick("noop")
        XCTAssertTrue(NoopPageLayout.withdrawn(card))
        XCTAssertEqual(NoopPageLayout.savedOrder("today"), ["breathe", "logged", "day"])
    }

    func testTheCardKeepsItsPlaceWhileAnotherThemeIsOn() {
        pick("halo")
        let page = today()
        page.save(["rings-halo", "day", card, "logged"])
        pick("noop")
        XCTAssertEqual(page.editableOrder, ["breathe", "day", "logged"])
        // Arranged meanwhile, without the card in sight.
        page.saveEdited(["breathe", "logged", "day"])
        pick("halo")
        XCTAssertEqual(page.order, ["rings-halo", "logged", card, "day"])
    }

    func testACardOnlyAnotherBuildKnowsIsNotDrawnAndNotLost() {
        UserDefaults.standard.set("breathe,later-card,day,logged", forKey: NoopPageLayout.orderKey("today"))
        let page = today()
        XCTAssertEqual(page.order, ["breathe", "day", "logged"])
        page.save(["breathe", "logged", "day"])
        XCTAssertEqual(page.order, ["breathe", "logged", "day"])
        XCTAssertEqual(NoopPageLayout.savedOrder("today"), ["breathe", "later-card", "logged", "day"])
        // Reset is the wearer's own word for starting over.
        page.save(page.defaultOrder)
        XCTAssertFalse(NoopPageLayout.savedOrder("today")!.contains("later-card"))
    }

    // MARK: Where a theme starts a page

    private let grain = "rings-grain", soFar = NoopSoFarCard.section.id
    private func show(_ circle: NoopCircle, in place: NoopRingMetric) {
        var circles = NoopTodayCircles.standard
        circles[place] = circle
        UserDefaults.standard.set(circles.rawValue, forKey: NoopTodayCircles.key)
    }

    func testAnUntouchedPageStartsAsItsThemeSays() {
        let page = today(), aura = page.order
        pick("grain")
        XCTAssertEqual(page.order.first, grain)
        XCTAssertTrue(page.order.contains(soFar))
        XCTAssertFalse(page.order.contains("tile-effort"))
        XCTAssertEqual(Set(page.order).count, page.order.count)
        // Only read, so another theme has the usual cards.
        XCTAssertNil(NoopPageLayout.savedOrder("today"))
        pick("noop")
        XCTAssertEqual(page.order, aura)
        XCTAssertNil(NoopPageLayout.savedOrder("today"))
    }

    func testAnArrangedPageKeepsItsCards() {
        today().save(["breathe", "tile-effort", "logged", "day"])
        pick("grain")
        XCTAssertEqual(today().order, [grain, "tile-effort", "logged", "day"])
        pick("noop")
        XCTAssertEqual(today().order, ["breathe", "tile-effort", "logged", "day"])
    }

    func testAnEditStartsFromWhatIsOnScreenAndLosesNothing() {
        pick("grain")
        let page = today()
        var edited = page.editableOrder
        edited.swapAt(1, 2)
        page.saveEdited(edited)
        XCTAssertEqual(page.order, edited)
        XCTAssertEqual(Set(page.order).count, page.order.count)
        pick("noop")
        let after = today()
        XCTAssertEqual(after.editableOrder, ["breathe"] + edited.dropFirst().filter { $0 != soFar })
        // The tile the header had taken the place of was never declined: Aura offers it.
        XCTAssertTrue(after.suggestions.contains("tile-effort"))
        XCTAssertFalse(NoopPageLayout.withdrawn("tile-effort"))
        pick("grain")
        XCTAssertEqual(today().order, edited)
        // The header still says it, so here the tile is not on offer.
        XCTAssertFalse(today().suggestions.contains("tile-effort"))
    }

    func testResetInTheThemeFollowsTheThemeAgain() {
        let aura = today().order
        pick("grain")
        let page = today()
        page.save([grain, "logged"])
        page.save(page.defaultOrder)
        XCTAssertNil(NoopPageLayout.savedOrder("today"))
        pick("noop")
        XCTAssertEqual(today().order, aura)
    }

    func testAurasOwnOrderMadeByHandInTheThemeIsKept() {
        let aura = today().order
        pick("grain")
        today().save([grain] + aura.dropFirst())
        XCTAssertNotNil(NoopPageLayout.savedOrder("today"))
        XCTAssertEqual(today().order, [grain] + aura.dropFirst())
    }

    func testTheStrainTileIsBackWhenTheTallBarShowsAnotherReading() {
        let before = UserDefaults.standard.string(forKey: NoopTodayCircles.key)
        defer { UserDefaults.standard.set(before, forKey: NoopTodayCircles.key) }
        UserDefaults.standard.removeObject(forKey: NoopTodayCircles.key)
        pick("grain")
        let page = today()
        XCTAssertFalse(page.order.contains("tile-effort"))
        show(.energy, in: .strain)
        page.follow()
        XCTAssertEqual(page.order.filter { $0 == "tile-effort" }.count, 1)
        // A page the wearer arranged does not follow.
        page.save([grain, "day"])
        show(.strain, in: .strain)
        page.follow()
        XCTAssertEqual(page.order, [grain, "day"])
    }

    func testACardThatIsSwitchedOffStaysOutOfTheStart() {
        let water = UserDefaults.standard.object(forKey: NoopHydration.key)
        defer { UserDefaults.standard.set(water, forKey: NoopHydration.key) }
        UserDefaults.standard.set(false, forKey: NoopHydration.key)
        pick("grain")
        let page = today()
        XCTAssertFalse(page.editableOrder.contains("water-glass"))
        page.saveEdited(page.editableOrder)
        UserDefaults.standard.set(true, forKey: NoopHydration.key)
        XCTAssertTrue(page.editableOrder.contains("water-glass"))
    }

    func testAThemeStartsEachPageOnlyUntilItIsArranged() {
        for theme in ["flare", "summit"] { for (id, start) in NoopThemeCards.starts[theme]! {
            let catalog = NoopTheme.pages.first { $0.id == id }!.catalog
            pick("noop")
            NoopPageLayout.arrange(nil, page: id, catalog: catalog)
            let page = NoopPageLayout(page: id, catalog: catalog), usual = page.order
            page.listen()
            pick(theme)
            XCTAssertEqual(page.order, start.cards.map { $0 == "breathe" ? "rings-\(theme)" : $0 }, id)
            XCTAssertNil(NoopPageLayout.savedOrder(id), id)
            pick("noop")
            XCTAssertEqual(page.order, usual, id)
            // Arranged by the wearer, with a card less.
            let mine = Array(usual.dropLast())
            page.save(mine)
            pick(theme)
            XCTAssertEqual(page.order, mine.map { $0 == "breathe" ? "rings-\(theme)" : $0 }, id)
            pick("noop")
            XCTAssertEqual(page.order, mine, id)
        } }
    }

    func testAThemeLeavesOutNoCardThatAsksForSomething() {
        for theme in ["flare", "summit"] { for (id, start) in NoopThemeCards.starts[theme]! {
            pick(theme)
            let catalog = NoopTheme.pages.first { $0.id == id }!.catalog
            let usual = NoopPageLayout.standardOrders[id] ?? catalog.filter { $0.onByDefault && !NoopThemeCards.hides($0.id) }.map(\.id)
            let out = usual.filter { !start.cards.contains($0) && !NoopThemeCards.hides($0) }
            XCTAssertEqual(out, id == "rest" ? ["trophies"] : [], id)
        } }
    }

    func testEveryStartNamesCardsThePageHas() {
        for (theme, pages) in NoopThemeCards.starts {
            XCTAssertNotNil(NoopThemeRecipe.all.first { $0.id == theme }, theme)
            for (page, start) in pages {
                let known = Set(NoopTheme.pages.first { $0.id == page }!.catalog.map(\.id))
                XCTAssertEqual(Set(start.cards).count, start.cards.count)
                XCTAssertTrue(known.isSuperset(of: start.cards), theme)
                XCTAssertTrue(Set(start.cards).isSuperset(of: start.said.keys), theme)
            }
        }
    }

    // MARK: So far today

    func testAFigureWithoutASourceIsNoZero() {
        XCTAssertNil(NoopSoFarCard.Figures.exercise(0, recorded: false))
        XCTAssertEqual(NoopSoFarCard.Figures.exercise(0, recorded: true), 0)
        XCTAssertEqual(NoopSoFarCard.Figures.exercise(48, recorded: false), 48)
        for figures in [NoopSoFarCard.Figures(), .init(steps: 6240), .init(steps: 6240, exercise: 48, energy: 1840)] {
            XCTAssertNotNil(ImageRenderer(content: NoopSoFarCard(figures: figures) { _ in }.frame(width: 360)).uiImage)
        }
    }

    // MARK: What stood out

    private func vital(_ key: String, _ value: Double, own: Bool = true, out: Bool = false) throws -> NoopVital {
        try XCTUnwrap(NoopVital(reading: BodyVitalReading(
            key: key, label: key, unit: "", value: value, format: { "\($0)" },
            banding: VitalBands.Result(band: out ? .outOfRange : .inRange, basis: own ? .personal : .population, nights: 20),
            metricColor: .clear, day: "2026-12-24", source: nil, missingCaption: "",
            personal: own ? BaselineState(baseline: 60, spread: 2, nValid: 20, nightsSinceUpdate: 0, status: .trusted) : nil)))
    }

    func testTheSentenceSaysWhatStoodOut() throws {
        let calm = [try vital("rhr", 60), try vital("hrv", 60)]
        XCTAssertEqual(NoopStoodOutCard.sentence(calm), "Nothing stood out")
        XCTAssertEqual(NoopStoodOutCard.sentence([]), "Your five overnight signals appear here after a recorded night.")
        XCTAssertEqual(NoopStoodOutCard.sentence([try vital("rhr", 90, out: true), calm[1]]), "Resting heart rate: above your usual range")
        XCTAssertEqual(NoopStoodOutCard.sentence([calm[0], try vital("hrv", 20, out: true)]), "HRV: below your usual range")
        XCTAssertEqual(NoopStoodOutCard.sentence([try vital("rhr", 90, out: true), try vital("hrv", 20, out: true)]),
                       "Outside your usual range: Resting heart rate and HRV")
        // Too few nights for a range of their own; blood oxygen has one for everyone.
        let early = [try vital("rhr", 60, own: false), try vital("hrv", 60, own: false), try vital("spo2", 97, own: false)]
        XCTAssertEqual(NoopStoodOutCard.sentence(early), "Too few nights for your usual range yet")
        XCTAssertEqual(NoopStoodOutCard.sentence([early[0], try vital("spo2", 88, own: false, out: true)]), "Blood oxygen: below your usual range")
    }

    // MARK: Colour

    private func linear(_ color: NoopKitColor) -> [Double] {
        [16, 8, 0].map { shift in
            let v = Double(color >> UInt32(shift) & 255) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
    }

    private func mixed(_ rows: [[Double]], _ v: [Double]) -> [Double] { rows.map { zip($0, v).map(*).reduce(0, +) } }

    /// WCAG's contrast ratio.
    private func contrast(_ a: NoopKitColor, _ b: NoopKitColor) -> Double {
        let light = [a, b].map { mixed([[0.2126, 0.7152, 0.0722]], linear($0))[0] }
        return (light.max()! + 0.05) / (light.min()! + 0.05)
    }

    /// Full colour sight, and the two common kinds of red-green blindness (Machado, Oliveira and Fernandes, 2009).
    private enum Sight: CaseIterable {
        case full, protan, deutan
        var matrix: [[Double]] {
            switch self {
            case .full: [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
            case .protan: [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]]
            case .deutan: [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.011820, 0.042940, 0.968881]]
            }
        }
    }

    private func lab(_ color: NoopKitColor, _ sight: Sight) -> [Double] {
        let rgb = mixed(sight.matrix, linear(color)).map { min(1, max(0, $0)) }
        let xyz = mixed([[0.4124, 0.3576, 0.1805], [0.2126, 0.7152, 0.0722], [0.0193, 0.1192, 0.9505]], rgb)
        let f: [Double] = zip(xyz, [0.9505, 1, 1.089]).map { v, white in
            let part = v / white
            return part > 0.008856 ? cbrt(part) : 7.787 * part + 16 / 116
        }
        return [116 * f[1] - 16, 500 * (f[0] - f[1]), 200 * (f[1] - f[2])]
    }

    /// How far apart two colours look, in CIE Lab; about 2 is the least an eye can see side by side.
    private func distance(_ a: NoopKitColor, _ b: NoopKitColor, _ sight: Sight) -> Double {
        zip(lab(a, sight), lab(b, sight)).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot()
    }
}
