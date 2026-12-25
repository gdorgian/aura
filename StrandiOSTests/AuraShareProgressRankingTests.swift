#if os(iOS)
import XCTest
import StrandAnalytics
import StrandFitness
import SwiftUI
@testable import NOOP_Staging

/// The Trophy, Record and Streak cards in the share sheet: where they sit, and which leads right after an event.
final class AuraShareProgressRankingTests: XCTestCase {
    private let trophy: AuraShareTrophy = {
        let t = TrophyCatalog.named("full-nights")!
        let p = TrophyProgress(trophy: t, value: 160, crossed: [Date(timeIntervalSince1970: 0), Date(timeIntervalSince1970: 1)])
        return AuraShareTrophy(progress: p, tier: 2, earned: Date(timeIntervalSince1970: 1))
    }()
    private let record = AuraShareRecord(what: "Bench press", kind: "Heaviest lift", value: "100 kg · +5 kg")
    private let session = NoopShareContent(symbol: "figure.strengthtraining.traditional", tint: .green, ink: .black,
                                           kind: "Strength training", title: "A lift", when: "Today", figures: [])

    private func subject(_ origin: AuraShareOrigin, lead: AuraShareTemplate? = nil, session: NoopShareContent? = nil) -> AuraShareSubject {
        AuraShareSubject(origin: origin, day: nil, session: session, streak: AuraShareStreak(days: 12, week: Array(repeating: true, count: 7)),
                         trophy: trophy, record: session == nil ? nil : record, lead: lead)
    }

    func testWithoutAnEventTheTrophyFollowsTheStreak() {
        let order = AuraShareRanking.rank(subject(.streak))
        XCTAssertEqual(Array(order.prefix(2)), [.streak, .trophy])
    }

    func testATierJustEarnedLeads() {
        XCTAssertEqual(AuraShareRanking.rank(subject(.today, lead: .trophy)).first, .trophy)
    }

    func testARungJustReachedLeads() {
        XCTAssertEqual(AuraShareRanking.rank(subject(.today, lead: .streak)).first, .streak)
    }

    func testASessionKeepsItsCardsAheadOfATier() {
        let s = subject(.session, lead: .trophy, session: session)
        XCTAssertNil(AuraShareRanking.leading(s))
        XCTAssertEqual(AuraShareRanking.rank(s).first, .session)
    }

    func testASessionsRecordLeads() {
        let order = AuraShareRanking.rank(subject(.session, lead: .record, session: session))
        XCTAssertEqual(Array(order.prefix(2)), [.record, .session])
    }

    func testASharedChipLeadsAndIsNowhereElse() {
        var s = subject(.today, lead: .chip)
        XCTAssertFalse(AuraShareRanking.rank(s).contains(.chip))
        s.chip = AuraShareChip(chip: SoberChip(days: 30), tint: .orange)
        XCTAssertEqual(AuraShareRanking.rank(s).first, .chip)
    }

    func testCardsNeedTheirData() {
        let empty = AuraShareSubject(origin: .today, day: nil, session: nil, streak: nil)
        XCTAssertFalse(AuraShareTemplate.trophy.available(for: empty))
        XCTAssertFalse(AuraShareTemplate.record.available(for: empty))
    }
}
#endif
