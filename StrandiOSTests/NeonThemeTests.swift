import StrandAnalytics
import SwiftUI
import XCTest
@testable import NOOP_Staging

/// Neon: its headers, which drawing a card gets, its rings and the store of its stills.
@MainActor
final class NeonThemeTests: XCTestCase {
    func testNeonIsAHeaderToAddAndNeverThereByDefault() {
        for catalog in [NoopRecoveryPage.sections, NoopStrainPage.sections, NoopAct1Screens.restSections] {
            XCTAssertEqual(catalog.first { $0.id == "hero-neon" }?.onByDefault, false)
        }
        XCTAssertEqual(NoopAct2Screens.todaySections.first { $0.id == "rings-neon" }?.onByDefault, false)
        XCTAssertTrue(NoopAgesPlanTodayCard.heroes.contains("rings-neon"))
    }

    // MARK: Drawings

    /// Every card of the four pages has its own answer; only what is no card (a header, Svea, the page's own words, a
    /// list whose rows choose for themselves) takes the page's.
    func testEveryCardHasADrawingOfItsOwn() {
        // Cards about the page itself wear its drawing; a card from another page brings its own (`NoopBorrowedCard`).
        let open: Set<String> = ["breathe", "coach", "tiles", "trends", "about", "year-bar", "score-calendar", "why-score"]
        for catalog in [NoopAct2Screens.todaySections, NoopRecoveryPage.sections, NoopStrainPage.sections, NoopAct1Screens.restSections] {
            for section in catalog where section.topic != .headers && !open.contains(section.id) && !section.id.hasPrefix("from.") {
                XCTAssertEqual(NeonTopic.of(section.id, page: .weight), NeonTopic.of(section.id, page: .sober), section.id)
            }
        }
    }

    /// Two cards one under the other share a drawing only when both are about the night.
    func testNeighboursOnTheStandardTodayDiffer() {
        let ids = NoopPageLayout.standardOrder(page: "today", catalog: NoopAct2Screens.todaySections).dropFirst()
        for (a, b) in zip(ids, ids.dropFirst()) where NeonTopic.of(a) != .sleep {
            XCTAssertNotEqual(NeonTopic.of(a), NeonTopic.of(b), "\(a), \(b)")
        }
    }

    func testNeighbouringMeasuresDiffer() {
        for ids in [noopRecoveryIDs, noopStrainIDs, noopSleepTrendIDs] {
            let looks = ids.map { NeonTopic.of(measure: String($0.split(separator: ":").last ?? "")) }
            for i in looks.indices.dropFirst() {
                XCTAssertFalse(looks[i] == looks[i - 1], "\(ids[i - 1]), \(ids[i])")
                // The tiles stand in twos, so the one above is two back.
                if i > 1 { XCTAssertFalse(looks[i] == looks[i - 2], "\(ids[i - 2]), \(ids[i])") }
            }
        }
    }

    // MARK: Rings

    /// Sleep and strain keep their colours whatever the score; recovery wears its band's over the whole ring.
    func testOnlyRecoveryChangesItsColours() {
        XCTAssertEqual(NeonRing.of(.sleep, fill: 0.2).hues, NeonRing.of(.sleep, fill: 0.95).hues)
        XCTAssertEqual(NeonRing.of(.strain, fill: 0.05).hues, NeonRing.of(.strain, fill: 1).hues)
        XCTAssertEqual(NeonRing.of(.recovery, fill: 0.67).hues, NeonRing.recovery(0.67, .high).hues)
        XCTAssertEqual(NeonRing.of(.recovery, fill: 0.66).hues, NeonRing.recovery(0.66, .middle).hues)
        XCTAssertEqual(NeonRing.of(.recovery, fill: 0.34).hues, NeonRing.recovery(0.34, .middle).hues)
        XCTAssertEqual(NeonRing.of(.recovery, fill: 0.33).hues, NeonRing.recovery(0.33, .low).hues)
    }

    /// The ring and the calendar agree on a score just short of its next band, whatever the arc is rounded to.
    func testARoundedArcKeepsTheScoresBand() {
        XCTAssertEqual(NeonRing.of(.recovery, fill: 0.668).hues, NeonRing.recovery(0.67, .middle).hues)
        XCTAssertEqual(NeonRing.of(.recovery, fill: 0.338).hues, NeonRing.recovery(0.34, .low).hues)
        XCTAssertNotEqual(NeonRing.recovery(0.67, .middle).hues, NeonRing.recovery(0.67, .high).hues)
    }

    func testNoGreenInSleep() {
        for hue in NeonRing.of(.sleep, fill: 0.9).hues {
            let r = hue >> 16 & 255, g = hue >> 8 & 255, b = hue & 255
            XCTAssertFalse(g > b || (g > r && g > 190 && b < 230), String(hue, radix: 16))
        }
    }

    func testARingWithoutAScoreIsEmptyAndAnotherFigureSeldomANewPicture() {
        XCTAssertNil(NeonRing.of(.sleep, fill: nil).fill)
        XCTAssertEqual(NeonRing.of(.strain, fill: 0.5401), NeonRing.of(.strain, fill: 0.5410))
        XCTAssertEqual(NeonRing.of(.strain, fill: 1.4).fill, 1)
    }

    /// The edge starts before the arc's round start and ends past its tip, and in full nothing is hidden.
    func testTheRingDrawsItselfInAndEndsWhole() {
        for fill in [0.12, 0.5, 0.91, 1] {
            let hidden = NoopNeonRingView.edge(1, fill).filter { $0.color == .clear }.map(\.location)
            XCTAssertEqual(hidden.first ?? 0, NoopNeonRingView.edge(1, fill)[3].location, accuracy: 1e-9)
        }
        XCTAssertEqual(NoopNeonRingView.lead(0.5), 20)
        XCTAssertEqual(NoopNeonRingView.lead(1), 0)
        for reveal in stride(from: 0, through: 1, by: 0.05) {
            for fill in [0.12, 0.5, 0.9, 1] {
                let at = NoopNeonRingView.edge(reveal, fill).map(\.location)
                XCTAssertEqual(at, at.sorted(), "\(reveal) \(fill)")
                XCTAssertLessThanOrEqual(at.last ?? 0, 1)
            }
        }
    }

    // MARK: Cards

    /// Only judged signals count: a resting heart rate without a baseline of its own is in neither number.
    func testVitalsAsOneFigure() throws {
        func vital(_ key: String, _ value: Double, _ band: VitalBands.Band) throws -> NoopVital {
            try XCTUnwrap(NoopVital(reading: BodyVitalReading(key: key, label: key, unit: "", value: value, format: { "\($0)" },
                                                              banding: .init(band: band, basis: .population, nights: 0), metricColor: .clear,
                                                              day: nil, source: nil, missingCaption: "")))
        }
        let inside = try vital("spo2", 97, .inRange), outside = try vital("spo2", 90, .outOfRange), learning = try vital("rhr", 55, .inRange)
        XCTAssertNil(NoopNeonVitalsCard.figure([]))
        XCTAssertNil(NoopNeonVitalsCard.figure([learning]))
        XCTAssertEqual(NoopNeonVitalsCard.figure([inside, outside, learning]), "1/2")
        XCTAssertEqual(NoopNeonVitalsCard.figure([inside, inside]), "2/2")
    }

    /// Every ring and hero of the catalogs keeps its own look; every card wears Neon's.
    func testOnlyHeadersKeepTheirOwnLook() {
        for catalog in [NoopAct2Screens.todaySections, NoopRecoveryPage.sections, NoopStrainPage.sections, NoopAct1Screens.restSections] {
            for section in catalog where !["heart-big", "heart-zones"].contains(section.id) {
                XCTAssertEqual(NeonTopic.isHeader(section.id), section.topic == .headers, section.id)
            }
        }
    }

    /// Neon's quiet greys are the lighter one; every other theme keeps Aura's.
    func testQuietGreysAreLighterOnlyInNeon() {
        var page = EnvironmentValues()
        XCTAssertEqual(NoopCardFaint().resolve(in: page), NoopHTMLColor.faint)
        XCTAssertEqual(NoopCardMuted().resolve(in: page), NoopHTMLColor.muted)
        page.noopNeon = .day
        XCTAssertEqual(NoopCardFaint().resolve(in: page), NoopHTMLColor.copy)
        XCTAssertEqual(NoopCardMuted().resolve(in: page), NoopHTMLColor.copy)
    }

    func testStagesInSlicesBecomeRuns() {
        XCTAssertEqual(NoopNeonStageBars.runs([1, 1, 3, 3]), [.init(stage: 1, from: 0, to: 0.5), .init(stage: 3, from: 0.5, to: 1)])
        XCTAssertEqual(NoopNeonStageBars.runs([]), [])
    }

    /// One line more in a calm card seldom needs a new picture; a drawn card's is as large as the card.
    func testCalmCardsShareTheirPictureOverALine() {
        XCTAssertEqual(NoopNeonGround.size(CGSize(width: 380, height: 201), calm: true), NoopNeonGround.size(CGSize(width: 380, height: 239), calm: true))
        XCTAssertEqual(NoopNeonGround.size(CGSize(width: 380, height: 201), calm: false).height, 201)
    }

    // MARK: Store

    private func still(_ width: CGFloat) -> NoopNeonStill {
        .card(NeonPicture(topic: .water, size: CGSize(width: width, height: 20)), lit: true, pixels: 1)
    }

    func testAPictureIsPaintedOnceAndKept() async {
        let store = NoopNeonStore()
        XCTAssertNil(store.ready(still(20)))
        let first = await store.image(still(20))
        let again = await store.image(still(20))
        XCTAssertNotNil(first)
        XCTAssertTrue(first === again)
        XCTAssertEqual(store.count, 1)
        store.empty()
        XCTAssertEqual(store.count, 0)
        XCTAssertEqual(store.cost, 0)
        XCTAssertNil(store.ready(still(20)))
    }

    /// Two cards that ask at once share one painting.
    func testTwoCardsShareOnePainting() async {
        let store = NoopNeonStore()
        async let first = store.image(still(40))
        async let second = store.image(still(40))
        let (a, b) = await (first, second)
        XCTAssertNotNil(a)
        XCTAssertTrue(a === b)
        XCTAssertEqual(store.begun, 1)
        XCTAssertEqual(store.count, 1)
    }

    /// A picture that was being painted when the store was emptied is shown, but never kept.
    func testAPictureFinishedAfterEmptyingIsNotKept() async {
        let store = NoopNeonStore()
        let asked = Task { await store.image(still(60)) }
        for _ in 0..<1000 where !store.isPainting { await Task.yield() }
        XCTAssertTrue(store.isPainting)
        store.empty()
        let image = await asked.value
        XCTAssertNotNil(image)
        XCTAssertEqual(store.count, 0)
    }

    /// Past its limit the store lets the least used pictures go.
    func testTheStoreStaysUnderItsLimit() throws {
        let store = NoopNeonStore()
        // 20 MB each, never drawn into.
        let context = try XCTUnwrap(CGContext(data: nil, width: 2560, height: 2048, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        for width in 1...6 { store.keep(image, for: still(CGFloat(width))) }
        XCTAssertLessThanOrEqual(store.cost, NoopNeonStore.limit)
        XCTAssertEqual(store.count, 3)
        XCTAssertNil(store.ready(still(1)))
        XCTAssertNotNil(store.ready(still(6)))
    }
}
