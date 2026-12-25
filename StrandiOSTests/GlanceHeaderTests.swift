import XCTest
@testable import NOOP_Staging

/// The dotted header: which pages take it, and the bands its colours come from.
@MainActor
final class GlanceHeaderTests: XCTestCase {
    private var saved: String?

    override func setUp() { saved = UserDefaults.standard.string(forKey: NoopTheme.key) }
    override func tearDown() { UserDefaults.standard.set(saved, forKey: NoopTheme.key) }

    func testAPagesOwnHeaderLeadsOverTheTheme() {
        UserDefaults.standard.set("glance", forKey: NoopTheme.key)
        XCTAssertEqual(NoopHeroFamily.forPage(["hero", "tiles"]), .glance)
        XCTAssertEqual(NoopHeroFamily.forPage(["night"]), .glance)
        XCTAssertEqual(NoopHeroFamily.forPage(["hero-donut"]), .donut)
        XCTAssertEqual(NoopHeroFamily.forPage(["hero-sphere"]), .noop)
        UserDefaults.standard.set("dials", forKey: NoopTheme.key)
        XCTAssertEqual(NoopHeroFamily.forPage(["tiles", "hero-glance", "hero"]), .glance)
    }

    func testEveryScorePageOffersItOffByDefault() {
        for catalog in [NoopRecoveryPage.sections, NoopStrainPage.sections, NoopAct1Screens.restSections] {
            let header = catalog.first { $0.id == "hero-glance" }
            XCTAssertEqual(header?.topic, .headers)
            XCTAssertEqual(header?.onByDefault, false)
        }
    }

    func testSleepBandsAtTheirEdges() {
        XCTAssertEqual([0, 69.9, 70, 84.9, 85, 100].map { NoopSleepBand($0) },
                       [.poor, .poor, .sufficient, .sufficient, .optimal, .optimal])
    }

    func testStrainBandsAtTheirEdges() {
        // The limits are WHOOP's 6, 10, 14 and 18 of 21 on the stored 0–100.
        for (limit, below, from) in [(6.0, NoopStrainBand.light, NoopStrainBand.moderate), (10, .moderate, .strenuous),
                                     (14, .strenuous, .high), (18, .high, .allOut)] {
            XCTAssertEqual(NoopStrainBand(limit / 21 * 100 - 0.1), below)
            XCTAssertEqual(NoopStrainBand(limit / 21 * 100 + 0.1), from)
        }
        XCTAssertEqual(NoopStrainBand(0), .light)
        XCTAssertEqual(NoopStrainBand(100), .allOut)
    }

    func testTheNightsMeter() {
        let short = NoopGlanceNight(asleepMin: 300, needMin: 480)
        XCTAssertLessThan(short.fill, short.needAt ?? 0)
        let long = NoopGlanceNight(asleepMin: 600, needMin: 480)
        XCTAssertEqual(long.fill, 1)
        XCTAssertEqual(long.needAt ?? 0, 0.8, accuracy: 0.001)
    }

    func testANightNotMeasuredFillsNothing() {
        let none = NoopGlanceNight(asleepMin: nil, needMin: 480)
        XCTAssertEqual(none.fill, 0)
        XCTAssertNotNil(none.needAt)
        XCTAssertEqual(NoopGlanceHero(score: NoopHeroScore(kind: .sleep, fill: 0, text: nil), night: none).level, 0)
        XCTAssertEqual(NoopGlanceHero(score: NoopHeroScore(kind: .strain, fill: 0.4, text: "8.4")).level, 0.4)
        XCTAssertEqual(NoopGlanceHero(score: NoopHeroScore(kind: .recovery, fill: 0.4, text: "40")).level, 1)
    }
}
