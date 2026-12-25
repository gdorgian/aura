import XCTest
import StrandAnalytics
import WhoopStore
@testable import NOOP_Staging

/// The theme: one stored value the picker changes, beside pages with a header or card look of their own.
@MainActor
final class ThemeTests: XCTestCase {
    private var keys: [String] {
        BackupAuraState.pageLayoutKeys + BackupAuraState.themeKeys + [NoopTheme.cardSeenKey, DaySky.enabledKey]
    }
    private var before: [String: Any] = [:]

    override func setUp() {
        for key in keys {
            before[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
        // Without it an opened page starts over.
        for page in NoopTheme.pages { UserDefaults.standard.set(NoopPageLayout.version, forKey: "noop.layout.\(page.id).version") }
    }

    override func tearDown() {
        for key in keys { UserDefaults.standard.set(before[key], forKey: key) }
        before = [:]
    }

    private func pick(_ family: NoopHeroFamily, everything: Bool = false) { NoopTheme.choose(.of(family), everything: everything) }
    private func asks(_ family: NoopHeroFamily) -> [String] { NoopTheme.customizedPages(for: .of(family)) }
    private func set(_ page: String, _ order: String) { UserDefaults.standard.set(order, forKey: NoopPageLayout.orderKey(page)) }
    private func order(_ page: String) -> String? { NoopPageLayout.savedOrder(page)?.joined(separator: ",") }
    private var standard: [String] { NoopPageLayout.standardOrder(page: "today", catalog: NoopAct2Screens.todaySections) }
    private func open(_ page: String) -> NoopPageLayout {
        let layout = NoopPageLayout(page: page, catalog: NoopTheme.pages.first { $0.id == page }!.catalog)
        layout.listen()
        return layout
    }

    func testEveryFamilyIsInThePickerWithARealHeader() {
        XCTAssertEqual(NoopTheme.all.map(\.family), NoopHeroFamily.allCases)
        let headers = Set(NoopAct2Screens.todaySections.filter { $0.topic == .headers }.map(\.id))
        XCTAssertTrue(NoopTheme.all.map(\.header).allSatisfy(headers.contains))
        XCTAssertEqual(NoopTheme.all.first?.header, NoopPageLayout.standardOrders["today"]?.first)
    }

    func testEverythingAlsoTakesTheHeadersOfTrendsAndNutrition() {
        set("trends", "changes,hero-rings,markers")
        set("nutrition", "hero-tide,rings")
        XCTAssertEqual(asks(.neon), ["Trends", "Nutrition"])
        pick(.neon)
        XCTAssertEqual(order("trends"), "changes,hero-rings,markers")
        pick(.neon, everything: true)
        XCTAssertEqual(order("trends"), "changes,hero,markers")
        XCTAssertEqual(order("nutrition"), "hero-ring,rings")
        pick(.noop)
        XCTAssertEqual(order("trends"), "changes,hero-rings,markers")
        XCTAssertEqual(order("nutrition"), "hero-tide,rings")
    }

    // MARK: The weather sky

    func testTheWeatherSkyGoesWithAThemeOfItsOwnAndComesBackWithAura() {
        for theme in NoopTheme.all {
            DaySky.enabled = true
            pick(theme.family == .noop ? .neon : .noop)
            DaySky.enabled = true
            pick(theme.family)
            XCTAssertEqual(DaySky.enabled, [.noop, .dials, .donut].contains(theme.family), theme.title)
            pick(.noop)
            XCTAssertTrue(DaySky.enabled, "back from \(theme.title)")
        }
        // Switched off in Aura, it stays off there.
        DaySky.enabled = false
        pick(.glow)
        DaySky.enabled = true
        pick(.donut)
        XCTAssertFalse(DaySky.enabled)
    }

    func testTheWeatherSkyTurnedOnInAThemeStaysUntilTheNextOne() {
        pick(.neon)
        DaySky.enabled = true
        pick(.neon, everything: true)
        XCTAssertTrue(DaySky.enabled)
        pick(.glow)
        XCTAssertFalse(DaySky.enabled)
    }

    func testAnUpdateKeepsTheSkyOfAHeaderThatBecameItsTheme() {
        for on in [true, false] {
            UserDefaults.standard.removeObject(forKey: NoopTheme.key)
            UserDefaults.standard.set(on, forKey: DaySky.enabledKey)
            set("today", "rings-glance,day")
            NoopTheme.start()
            XCTAssertEqual(NoopHeroFamily.current, .glance)
            XCTAssertEqual(DaySky.enabled, on)
        }
    }

    // MARK: The first launch after the update

    func testTheFirstLaunchTakesTheThemeFromToday() {
        for (header, family) in [("breathe", NoopHeroFamily.noop), ("rings-gyro", .noop), ("rings-dials", .dials), ("rings-donuts", .donut),
                                 ("rings-glance", .glance), ("rings-glow", .glow), ("rings-outline", .outline), ("rings-neon", .neon), ("tile-sleep", .noop), ("rings-of-another-build", .noop)] {
            UserDefaults.standard.removeObject(forKey: NoopTheme.key)
            set("today", "\(header),day")
            NoopTheme.start()
            XCTAssertEqual(UserDefaults.standard.string(forKey: NoopTheme.key), family.rawValue, header)
            XCTAssertEqual(order("today"), "\(header),day")
        }
    }

    func testAFreshInstallIsAuraAndTheThemeIsReadOnce() {
        NoopTheme.start()
        XCTAssertEqual(NoopHeroFamily.current, .noop)
        set("today", "rings-glow,day")
        NoopTheme.start()
        XCTAssertEqual(NoopHeroFamily.current, .noop)
        // One from a later build is drawn as Aura and left as it is.
        UserDefaults.standard.set("later", forKey: NoopTheme.key)
        NoopTheme.start()
        XCTAssertEqual(NoopHeroFamily.current, .noop)
        XCTAssertEqual(UserDefaults.standard.string(forKey: NoopTheme.key), "later")
    }

    // MARK: Editing a page never changes the theme

    func testAHeaderChangedOnAnyPageChangesOnlyThatHeader() {
        pick(.glow)
        for (page, header) in [("today", "rings-dials"), ("rest", "hero-ring"), ("recovery", "hero-bloom"), ("strain", "hero-gauge")] {
            let layout = open(page)
            layout.save(layout.adding(header, to: layout.order))
            XCTAssertTrue(layout.order.contains(header))
            XCTAssertEqual(NoopHeroFamily.current, .glow, page)
        }
        // The header keeps its own colours; a plain one is the theme's.
        XCTAssertEqual(NoopHeroFamily.forPage(["hero-dials", "tiles"]), .dials)
        XCTAssertEqual(NoopHeroFamily.forPage(["hero-outline", "tiles"]), .outline)
        XCTAssertEqual(NoopHeroFamily.forPage(["hero-neon", "tiles"]), .neon)
        XCTAssertEqual(NoopHeroFamily.forPage(["hero-bloom"]), .noop)
        XCTAssertEqual(NoopHeroFamily.forPage(["hero", "tiles"]), .glow)
        XCTAssertEqual(NoopHeroFamily.forPage(["night"]), .glow)
        // Taken off: no header, the same theme.
        let today = open("today")
        today.save(today.order.filter { $0 != "rings-dials" })
        XCTAssertNil(NoopTheme.header(of: today.order))
        XCTAssertEqual(NoopHeroFamily.current, .glow)
        XCTAssertEqual(asks(.dials), ["Sleep", "Recovery", "Strain"])
        // A page left without a header stays without one.
        pick(.dials, everything: true)
        XCTAssertNil(NoopTheme.header(of: NoopPageLayout.savedOrder("today") ?? []))
    }

    func testResetGivesTheStandardCardsWithTheThemesHeader() {
        pick(.glow)
        set("today", "rings-gyro,day")
        set("recovery", "hero-bloom,tiles")
        let today = open("today"), recovery = open("recovery")
        XCTAssertEqual(today.defaultOrder, ["rings-glow"] + (NoopPageLayout.standardOrders["today"] ?? []).dropFirst().filter { id in
            NoopAct2Screens.todaySections.contains { $0.id == id } && !NoopThemeCards.hides(id) })
        today.save(today.defaultOrder)
        XCTAssertEqual(today.order.first, "rings-glow")
        recovery.save(recovery.defaultOrder)
        XCTAssertEqual(recovery.order.first, "hero")
        XCTAssertEqual(NoopHeroFamily.current, .glow)
        // All pages at once.
        set("today", "rings-gyro,day")
        NoopPageLayout.resetAllToDefault(pages: ["today", "recovery"])
        XCTAssertNil(order("today"))
        XCTAssertEqual(today.order.first, "rings-glow")
        XCTAssertEqual(NoopHeroFamily.current, .glow)
        XCTAssertEqual(asks(.glow), [])
    }

    func testTheThemesHeaderIsNeverOfferedAsNew() {
        pick(.glow)
        set("today", "breathe,day")
        UserDefaults.standard.set("breathe,day", forKey: "noop.layout.today.known")
        XCTAssertFalse(open("today").suggestions.contains("rings-glow"))
    }

    // MARK: Picking a theme

    func testEveryThemeReachesOpenPagesAtOnceAndAuraIsAsBefore() {
        let today = open("today")
        for theme in NoopTheme.all {
            XCTAssertEqual(asks(theme.family), [])
            NoopTheme.choose(theme, everything: false)
            XCTAssertEqual(NoopHeroFamily.current, theme.family)
            XCTAssertEqual(today.order.first, theme.header)
            XCTAssertNil(order("today"))
        }
        pick(.noop)
        XCTAssertEqual(today.order, standard)
        XCTAssertEqual(today.order.first, "breathe")
    }

    func testCardsMovedAddedOrRemovedAskNothing() {
        set("today", "day,breathe,noop.space.s.1,later-section,tile-sleep")
        set("rest", "seven,night")
        set("recovery", "tiles,hero")
        set("strain", "trends")
        XCTAssertEqual(asks(.glow), [])
        pick(.glow)
        XCTAssertEqual(order("today"), "day,rings-glow,noop.space.s.1,later-section,tile-sleep")
        XCTAssertEqual(order("strain"), "trends")
        // The plain card beside another drawing of it: an extra card, not the page's look.
        set("today", "rings-glow,sleep,sleep-tide")
        XCTAssertEqual(asks(.dials), [])
    }

    /// Dials, Donuts or Glance put on Today before the update are the theme, not a look of Today's own.
    func testTheThemesHeaderOnTodayIsNotAskedAbout() {
        set("today", "rings-dials,day")
        NoopTheme.start()
        XCTAssertEqual(asks(.glow), [])
        pick(.glow)
        XCTAssertEqual(order("today"), "rings-glow,day")
    }

    private func customize() {
        set("today", "rings-gyro,sleep-tide,water-line,vitals,vitals-constellation")
        set("rest", "seven,hero-glance,night-dial,shape")
        set("recovery", "tiles,hero-bloom,trends")
        set("strain", "hero-day,tiles")
    }

    func testKeepLeavesOwnLooksAlone() {
        customize()
        XCTAssertEqual(asks(.glow), ["Today", "Sleep", "Recovery", "Strain"])
        pick(.glow)
        XCTAssertEqual(NoopHeroFamily.current, .glow)
        XCTAssertEqual(order("today"), "rings-gyro,sleep-tide,water-line,vitals,vitals-constellation")
        XCTAssertEqual(order("rest"), "seven,hero-glance,night-dial,shape")
        XCTAssertEqual(order("recovery"), "tiles,hero-bloom,trends")
        XCTAssertEqual(order("strain"), "hero-day,tiles")
        // The theme that is on still asks.
        XCTAssertEqual(asks(.glow), ["Today", "Sleep", "Recovery", "Strain"])
    }

    func testChangeEverythingChangesLooksOnlyAndAuraBringsThemBack() {
        customize()
        let recovery = open("recovery")
        pick(.glow, everything: true)
        XCTAssertEqual(order("today"), "rings-glow,sleep,water-line,vitals,vitals-constellation")
        XCTAssertEqual(order("rest"), "seven,night,shape")
        XCTAssertEqual(recovery.order, ["tiles", "hero", "trends"])
        XCTAssertEqual(order("strain"), "hero,tiles")
        XCTAssertEqual(asks(.glow), [])
        // Over another theme, and with a card moved meanwhile.
        pick(.dials)
        XCTAssertEqual(order("today"), "rings-dials,sleep,water-line,vitals,vitals-constellation")
        set("recovery", "hero,trends,tiles")
        pick(.noop)
        XCTAssertEqual(order("today"), "rings-gyro,sleep-tide,water-line,vitals,vitals-constellation")
        XCTAssertEqual(order("rest"), "seven,hero-glance,night-dial,shape")
        XCTAssertEqual(order("recovery"), "hero-bloom,trends,tiles")
        XCTAssertEqual(order("strain"), "hero-day,tiles")
        XCTAssertNil(UserDefaults.standard.object(forKey: NoopTheme.replacedKey))
        XCTAssertNil(UserDefaults.standard.object(forKey: NoopTheme.auraHeaderKey))
    }

    func testChangeEverythingOnTheThemeThatIsOn() {
        customize()
        pick(.glow)
        pick(.glow, everything: true)
        XCTAssertEqual(order("today"), "rings-glow,sleep,water-line,vitals,vitals-constellation")
        pick(.noop)
        XCTAssertEqual(order("today"), "rings-gyro,sleep-tide,water-line,vitals,vitals-constellation")
    }

    func testAPageResetInAThemeStaysResetInAura() {
        customize()
        pick(.glow, everything: true)
        for page in ["today", "recovery"] {
            let layout = open(page)
            layout.save(layout.defaultOrder)
        }
        pick(.noop)
        XCTAssertEqual(order("today"), standard.joined(separator: ","))
        XCTAssertEqual(open("recovery").order.first, "hero")
        XCTAssertEqual(order("rest"), "seven,hero-glance,night-dial,shape")
    }

    func testAHeaderFurtherDownChangesPlaces() {
        set("today", "rings-gyro,day,rings-glow")
        pick(.glow, everything: true)
        XCTAssertEqual(order("today"), "rings-glow,day,rings-gyro")
        pick(.noop)
        XCTAssertEqual(order("today"), "rings-gyro,day,rings-glow")
    }

    func testSleepWithOnlyItsOwnHeaderGetsTheThemesNight() {
        set("rest", "hero-ring,seven")
        pick(.glow, everything: true)
        XCTAssertEqual(order("rest"), "night,seven")
        pick(.noop)
        XCTAssertEqual(order("rest"), "hero-ring,seven")
    }

    func testAHeaderOfAnotherBuildGivesWayUnasked() {
        set("today", "rings-of-another-build,day")
        XCTAssertEqual(asks(.glow), [])
        pick(.glow)
        XCTAssertEqual(order("today"), "rings-glow,day")
    }

    // MARK: Backup

    private func restored(_ write: (UserDefaults) -> Void, onto phone: [String: Any] = [:]) throws -> UserDefaults {
        let names = ["theme.backup.from", "theme.backup.to"]
        let suites = try names.map { name in
            let suite = try XCTUnwrap(UserDefaults(suiteName: name))
            suite.removePersistentDomain(forName: name)
            return suite
        }
        write(suites[0])
        for (key, value) in phone { suites[1].set(value, forKey: key) }
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: suites[0])), to: suites[1])
        addTeardownBlock { for (name, suite) in zip(names, suites) { suite.removePersistentDomain(forName: name) } }
        return suites[1]
    }

    func testABackupCarriesTheThemeAndWhatAuraGetsBack() throws {
        customize()
        pick(.glow, everything: true)
        let keys = self.keys
        let phone = try restored { file in for key in keys { file.set(UserDefaults.standard.object(forKey: key), forKey: key) } }
        XCTAssertEqual(phone.string(forKey: NoopTheme.key), "glow")
        XCTAssertEqual(phone.string(forKey: NoopTheme.auraHeaderKey), "rings-gyro")
        XCTAssertNotNil(phone.data(forKey: NoopTheme.replacedKey))
        XCTAssertNil(phone.object(forKey: NoopTheme.cardSeenKey))
    }

    func testAnOldBackupsThemeComesFromItsToday() throws {
        let phone = try restored({
            $0.set("rings-dials,day", forKey: "noop.layout.today")
            $0.set(2, forKey: "noop.layout.today.version")
        }, onto: [NoopTheme.key: "glow"])
        for key in keys { UserDefaults.standard.set(phone.object(forKey: key), forKey: key) }
        NoopTheme.start()
        XCTAssertEqual(NoopHeroFamily.current, .dials)
        XCTAssertEqual(order("today"), "rings-dials,day")
    }

    // MARK: Today's card

    func testTheCardIsShownOnceAndNotAfterAPick() {
        XCTAssertTrue(NoopThemesCard.isDue)
        NoopTheme.start()
        XCTAssertTrue(NoopThemesCard.isDue)
        NoopThemesCard.handled(true)
        XCTAssertFalse(NoopThemesCard.isDue)
        // Swiped away and brought back with Undo.
        NoopThemesCard.handled(false)
        XCTAssertTrue(NoopThemesCard.isDue)
        // Setup's step, or Settings, picks a theme, Aura too.
        UserDefaults.standard.removeObject(forKey: NoopTheme.cardSeenKey)
        pick(.noop)
        XCTAssertFalse(NoopThemesCard.isDue)
    }

    func testOnlyScorePagesAndTodayOfferGlowAndNoneHasItByDefault() {
        for catalog in [NoopRecoveryPage.sections, NoopStrainPage.sections, NoopAct1Screens.restSections] {
            XCTAssertEqual(catalog.first { $0.id == "hero-glow" }?.onByDefault, false)
        }
        XCTAssertEqual(NoopAct2Screens.todaySections.first { $0.id == "rings-glow" }?.onByDefault, false)
        XCTAssertTrue(NoopAgesPlanTodayCard.heroes.contains("rings-glow"))
    }

    // MARK: Glow's drawing

    /// Titles stand in dots in English, German, Spanish and Russian; Georgian has none and uses Aura's font.
    func testPageTitlesHaveTheirDots() {
        for title in ["Today, December 24", "Recovery", "Strain", "Sleep", "Heute, 24. Dezember", "Erholung", "Belastung", "Schlaf",
                      "Hoy, 24 de diciembre", "Recuperación", "Esfuerzo", "Sueño", "Сегодня, 24 декабря", "Восстановление", "Нагрузка", "Сон"] {
            XCTAssertTrue(NoopDotGlyphs.draws(title), title)
        }
        for title in ["აღდგენა", "დატვირთვა", "ძილი"] { XCTAssertFalse(NoopDotGlyphs.draws(title), title) }
    }

    func testOnlyTheFiguresOfATextAreDots() {
        XCTAssertEqual(NoopDotFigure.parts("7h 12m"), [.dots("7"), .words("h"), .dots("12"), .words("m")])
        XCTAssertEqual(NoopDotFigure.parts("62 bpm"), [.dots("62"), .words("bpm")])
        XCTAssertEqual(NoopDotFigure.parts("8,984"), [.dots("8,984")])
        XCTAssertEqual(NoopDotFigure.parts("-0.3 °C"), [.dots("-0.3"), .words("°C")])
        XCTAssertEqual(NoopDotFigure.parts("Log a weight"), [.words("Log a weight")])
        XCTAssertEqual(NoopDotFigure.parts("—"), [.words("—")])
    }

    func testADayWithoutAReadingIsEmptyAndOnlyTodayIsNow() {
        let now = Date(timeIntervalSince1970: 1_798_113_600), calendar = Calendar.current
        let points = [6, 2, 1].map { NoopMetricPoint(date: calendar.date(byAdding: .day, value: -$0, to: now)!, value: Double($0)) }
        let week = NoopGlowReadings.week(points, labels: true, now: now)
        XCTAssertEqual(week.map(\.value), [6, nil, nil, nil, 2, 1, nil])
        XCTAssertEqual(week.map(\.isNow), [false, false, false, false, false, false, true])
        let months = NoopGlowReadings.months([], now: now) { "\($0)" }
        XCTAssertEqual(months.map(\.value), [nil, nil, nil, nil])
        XCTAssertEqual(months.map(\.figure), ["", "", "", ""])
    }

    func testTrendTilesKeepTheOrderOfTheRows() {
        let ids = ["my-whoop:recovery", "a", "b", "c", "my-whoop:strain", "d"]
        XCTAssertEqual(NoopGlowTrends.rows(ids), [["my-whoop:recovery"], ["a", "b"], ["c"], ["my-whoop:strain"], ["d"]])
        XCTAssertEqual(NoopGlowTrends.rows(ids, single: true).flatMap { $0 }, ids)
    }

    // MARK: Outline

    func testOutlineIsAHeaderToAddAndNeverThereByDefault() {
        for catalog in [NoopRecoveryPage.sections, NoopStrainPage.sections, NoopAct1Screens.restSections] {
            XCTAssertEqual(catalog.first { $0.id == "hero-outline" }?.onByDefault, false)
        }
        XCTAssertEqual(NoopAct2Screens.todaySections.first { $0.id == "rings-outline" }?.onByDefault, false)
        XCTAssertTrue(NoopAgesPlanTodayCard.heroes.contains("rings-outline"))
    }

    /// Only the themes with cards of their own change a card; of them only Glance has a share drawing.
    func testOnlyGlanceGlowOutlineNeonAndTheRecipesDrawTheCards() {
        XCTAssertEqual(NoopHeroFamily.allCases.filter(\.lightsCards), [.glance, .glow, .outline, .neon] + NoopThemeRecipe.all.map { .kit($0.id) })
        XCTAssertEqual(NoopHeroFamily.shareLooks, [.noop, .dials, .donut, .glance])
    }

    func testNeonAndBackLeavesEveryPageAsItWas() {
        set("today", "breathe,vitals,energy-level,day")
        set("recovery", "hero,trends,tiles")
        pick(.neon)
        XCTAssertEqual(order("today"), "rings-neon,vitals,energy-level,day")
        XCTAssertEqual(order("recovery"), "hero,trends,tiles")
        pick(.noop)
        XCTAssertEqual(order("today"), "breathe,vitals,energy-level,day")
        XCTAssertEqual(order("recovery"), "hero,trends,tiles")
    }

    /// The pictures go when no page shows them any more.
    func testLeavingNeonEmptiesTheStore() async {
        pick(.neon)
        _ = await NoopNeonStore.shared.image(.card(NeonPicture(topic: .water, size: CGSize(width: 24, height: 20)), lit: true, pixels: 1))
        XCTAssertGreaterThan(NoopNeonStore.shared.count, 0)
        pick(.noop)
        XCTAssertEqual(NoopNeonStore.shared.count, 0)
    }

    func testOutlineAndBackLeavesEveryPageAsItWas() {
        set("today", "breathe,vitals,energy-level,day")
        set("recovery", "hero,trends,tiles")
        pick(.outline)
        XCTAssertEqual(order("today"), "rings-outline,vitals,energy-level,day")
        XCTAssertEqual(order("recovery"), "hero,trends,tiles")
        pick(.noop)
        XCTAssertEqual(order("today"), "breathe,vitals,energy-level,day")
        XCTAssertEqual(order("recovery"), "hero,trends,tiles")
    }

    /// A signal's own baseline is 60 and its zone about five to either side; without one it is judged by the fixed range.
    private func mark(_ key: String, _ value: Double, own: Bool = true, _ band: VitalBands.Band = .inRange) throws -> NoopOutlineHealthCard.Mark {
        let reading = BodyVitalReading(
            key: key, label: key, unit: "", value: value, format: { "\($0)" },
            banding: VitalBands.Result(band: band, basis: own ? .personal : .population, nights: 20),
            metricColor: .clear, day: "2026-12-24", source: nil, missingCaption: "",
            personal: own ? BaselineState(baseline: 60, spread: 2, nValid: 20, nightsSinceUpdate: 0, status: .trusted) : nil)
        return NoopOutlineHealthCard.mark(try XCTUnwrap(NoopVital(reading: reading)))
    }

    /// "!" is Aura's own call and nothing else, and it always stands past the edge; a tick always stands inside.
    func testTheHealthBandMarksOnlyWhatAuraCallsOutside() throws {
        for value in [55.5, 60, 64.5] {
            guard case .inside(let at) = try mark("rhr", value) else { return XCTFail("\(value)") }
            XCTAssertTrue((0.1...0.9).contains(at), "\(value)")
        }
        guard case .outside(let high) = try mark("rhr", 90, .outOfRange), case .outside(let low) = try mark("hrv", 20, .outOfRange),
              case .outside(let near) = try mark("rhr", 61, .outOfRange) else { return XCTFail() }
        XCTAssertGreaterThan(high, 1)
        XCTAssertLessThan(low, 0)
        XCTAssertGreaterThan(near, 1)
    }

    func testASignalWithoutABaselineIsGreyWithoutAMark() throws {
        XCTAssertEqual(NoopOutlineHealthCard.mark(nil), .missing)
        XCTAssertEqual(try mark("hrv", 35, own: false, .outOfRange), .noBaseline)
        XCTAssertEqual(try mark("resp", 15, own: false), .noBaseline)
        // Blood oxygen has one fixed range for everyone and never a baseline.
        guard case .inside = try mark("spo2", 97, own: false) else { return XCTFail() }
        guard case .outside(let at) = try mark("spo2", 91, own: false, .outOfRange) else { return XCTFail() }
        XCTAssertLessThan(at, 0)
    }

    func testABarHasTicksOnlyWithAUsualRange() throws {
        XCTAssertNil(NoopOutlineReach(50, usual: nil))
        XCTAssertNil(NoopOutlineReach(nil, usual: 40...60))
        let inside = try XCTUnwrap(NoopOutlineReach(50, usual: 40...60)), over = try XCTUnwrap(NoopOutlineReach(400, usual: 40...60))
        XCTAssertTrue(try XCTUnwrap(inside.aim).contains(inside.fill))
        XCTAssertGreaterThan(over.fill, try XCTUnwrap(over.aim).upperBound)
        XCTAssertLessThan(over.fill, 1)
    }

    func testNoRecoveryNoTargetArc() {
        XCTAssertNil(NoopRingValues(recovery: nil, strain: 40).strainTarget)
        XCTAssertNotNil(NoopRingValues(recovery: 70, strain: 40).strainTarget)
    }

    /// The night is shaded before waking and after bedtime only.
    func testTheEnergyLineShowsANightOnlyWhereOneIsKnown() {
        let wake = Date(timeIntervalSince1970: 1_798_095_600), now = wake.addingTimeInterval(6 * 3600)
        func hours(_ bedtime: Date?) -> ClosedRange<Date> {
            NoopOutlineEnergyLine.hours(EnergyLevel.day(EnergyLevel.Input(
                wake: wake, now: now, bedtime: bedtime, morningCharge: 74, restingHR: 54, maxHR: 186, female: false,
                heart: stride(from: 0.0, to: 6, by: 0.25).map { EnergyLevel.HeartPoint(time: wake.addingTimeInterval($0 * 3600), bpm: 68) },
                stress: [], sessions: [], naps: [], caffeineLead: 8 * 3600)))
        }
        let bed = wake.addingTimeInterval(16 * 3600)
        XCTAssertLessThan(hours(bed).lowerBound, wake)
        XCTAssertGreaterThan(hours(bed).upperBound, bed)
        XCTAssertLessThan(hours(nil).upperBound, bed)
    }
}

final class StrainScaleTests: XCTestCase {
    /// The Strain trend and its sheet read on the scale the wearer chose, like the Strain page.
    func testStrainMeasureFollowsTheChosenScale() throws {
        let defaults = UserDefaults.standard, was = defaults.string(forKey: UnitPrefs.effortScaleKey)
        defer { defaults.set(was, forKey: UnitPrefs.effortScaleKey) }
        let strain = try XCTUnwrap(MetricCatalog.all.first { $0.id == "my-whoop:strain" })
        defaults.set(EffortScale.whoop.rawValue, forKey: UnitPrefs.effortScaleKey)
        XCTAssertEqual(NoopMetric(marker: strain).unit, "/21")
        XCTAssertEqual(NoopMetric(marker: strain).series?.transform(100) ?? 0, 21, accuracy: 0.001)
        defaults.set(EffortScale.hundred.rawValue, forKey: UnitPrefs.effortScaleKey)
        XCTAssertEqual(NoopMetric(marker: strain).unit, "/100")
        XCTAssertEqual(NoopMetric(marker: strain).series?.transform(16.1) ?? 0, 16.1, accuracy: 0.001)
    }
}
