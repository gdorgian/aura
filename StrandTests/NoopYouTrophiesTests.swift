#if os(iOS)
import StrandFitness
import UIKit
import XCTest
@testable import NOOP_Staging

@MainActor final class NoopYouTrophiesTests: XCTestCase {
    private func date(_ day: Int) -> Date { Date(timeIntervalSince1970: 1_780_000_000 + Double(day) * 86_400) }
    private func trophy(_ where_: (Trophy) -> Bool) throws -> Trophy { try XCTUnwrap(TrophyCatalog.all.first(where: where_)) }

    func testNothingWonYet() {
        let list = NoopYouTrophies(trophies: [], sports: [])
        XCTAssertTrue(list.isEmpty)
        XCTAssertTrue(list.newest.isEmpty)
        XCTAssertEqual(list.sports.count, AuraSportMedals.catalog.filter { !$0.isPrivate }.count)
        XCTAssertEqual(list.areas, [.all, .sports])
    }

    func testTrophiesAndSportsAreOneListNewestFirst() throws {
        let tiered = try trophy { $0.isTiered && !$0.isPrivate && $0.family == .rest }
        let sports = AuraSportMedals.catalog.filter { !$0.isPrivate }
        let list = NoopYouTrophies(
            trophies: [TrophyProgress(trophy: tiered, value: tiered.thresholds[1], crossed: [date(1), date(5)])],
            sports: [.init(sport: sports[0], activeDays: 5, crossed: [date(2), date(9)]), .init(sport: sports[1], activeDays: 1, crossed: [date(3)])])
        // Two tiers of one design are one medal.
        XCTAssertEqual(list.held.count, 3)
        XCTAssertEqual(list.held.map(\.tier), [2, 2, 1])
        XCTAssertEqual(list.held.map(\.earned), [date(9), date(5), date(3)])
        XCTAssertEqual(list.items(.sports).held.count, 2)
        XCTAssertEqual(list.items(.family(.rest)).held.count, 1)
        XCTAssertFalse(list.sports.contains(sports[0]))
    }

    func testPrivateOnesCountButStayOffYou() throws {
        let sober = try trophy { $0.isPrivate }
        let hidden = try XCTUnwrap(AuraSportMedals.catalog.first(where: \.isPrivate))
        let list = NoopYouTrophies(trophies: [TrophyProgress(trophy: sober, value: sober.thresholds[0], crossed: [date(1)])],
                                   sports: [.init(sport: hidden, activeDays: 1, crossed: [date(2)])])
        XCTAssertEqual(list.held.count, 2)
        XCTAssertTrue(list.newest.isEmpty)
    }

    func testRareOnesHideUntilEarnedAndBackAtItWaitsForABreak() throws {
        let rare = try trophy { $0.family == .rare }
        let none = NoopYouTrophies(trophies: [TrophyProgress(trophy: rare, value: 0, crossed: []),
                                              TrophyProgress(trophy: TrophyCatalog.backAtIt, value: 0, crossed: [])], sports: [])
        XCTAssertEqual(none.ahead.map(\.id), [rare.id])
        XCTAssertTrue(none.ahead[0].hidden)
        XCTAssertEqual(none.rare, 0)
        let won = NoopYouTrophies(trophies: [TrophyProgress(trophy: rare, value: 1, crossed: [date(1)]),
                                             TrophyProgress(trophy: TrophyCatalog.backAtIt, value: 1, crossed: [])], sports: [])
        XCTAssertEqual(won.rare, 1)
        XCTAssertFalse(won.held[0].hidden)
        XCTAssertEqual(won.ahead.map(\.id), [TrophyCatalog.backAtIt.id])
    }
}
#endif
