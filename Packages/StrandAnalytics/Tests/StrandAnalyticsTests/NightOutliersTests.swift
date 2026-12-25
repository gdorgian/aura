import XCTest
@testable import StrandAnalytics

final class NightOutliersTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Athens")!
        return c
    }()

    /// Unix seconds of `day` at `hour`:`minute` local.
    private func at(_ day: String, _ hour: Int, _ minute: Int = 0) -> Int {
        let p = day.split(separator: "-").map { Int($0)! }
        return Int(cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: hour, minute: minute))!
            .timeIntervalSince1970)
    }

    // MARK: The wake-day trap

    /// The night that ended on 12 Mar answers to the evening of 11 Mar: a drink at 23:00 on the 11th counts,
    /// a drink on the evening of the 12th belongs to the next night.
    func testEventsComeFromTheEveningBeforeTheWakeDay() {
        let e = NightEvidence(events: [
            .init(cause: .alcohol, day: "2026-03-11", time: at("2026-03-11", 23)),
            .init(cause: .lateCaffeine, day: "2026-03-12", time: at("2026-03-12", 19)),
        ], bedtimes: ["2026-03-11": at("2026-03-12", 0, 30)])
        let found = NightOutliers.happened(wakeDay: "2026-03-12", evidence: e, calendar: cal).map(\.cause)
        XCTAssertEqual(found, [.alcohol])
        // The coffee on the 12th shows on the night that woke on the 13th.
        XCTAssertEqual(NightOutliers.happened(wakeDay: "2026-03-13", evidence: e, calendar: cal).map(\.cause), [.lateCaffeine])
    }

    /// The morning of the evening day is outside the window (noon onwards), and nothing after sleep onset counts.
    func testWindowRunsFromNoonToSleepOnset() {
        let e = NightEvidence(events: [
            .init(cause: .lateCaffeine, day: "2026-03-11", time: at("2026-03-11", 9)),
            .init(cause: .lateMeal, day: "2026-03-12", time: at("2026-03-12", 1, 0)),
        ], bedtimes: ["2026-03-11": at("2026-03-12", 0, 30)])
        XCTAssertTrue(NightOutliers.happened(wakeDay: "2026-03-12", evidence: e, calendar: cal).isEmpty)
    }

    /// An answer with no time counts for the evening it was given on; Effort and bedtime by the evening's day,
    /// skin temperature by the night itself.
    func testDayKeyedEvidence() {
        let e = NightEvidence(events: [.init(cause: .alcohol, day: "2026-03-11")],
                              bedtimes: ["2026-03-11": at("2026-03-12", 1, 50)],
                              bedLateMin: ["2026-03-11": 75, "2026-03-12": 120],
                              hardDays: ["2026-03-11"], warmNights: ["2026-03-12"])
        let found = NightOutliers.happened(wakeDay: "2026-03-12", evidence: e, calendar: cal)
        XCTAssertEqual(Set(found.map(\.cause)), [.alcohol, .lateBedtime, .hardDay, .warmSkin])
        XCTAssertEqual(found.first { $0.cause == .lateBedtime }?.lateMin, 75)
        XCTAssertEqual(found.first { $0.cause == .lateBedtime }?.time, at("2026-03-12", 1, 50))
        // The day after: the 12th's late bedtime and nothing else.
        XCTAssertEqual(NightOutliers.happened(wakeDay: "2026-03-13", evidence: e, calendar: cal).map(\.cause), [.lateBedtime])
    }

    func testBedtimeUnderAnHourLateIsNotLate() {
        let e = NightEvidence(bedLateMin: ["2026-03-11": 59])
        XCTAssertTrue(NightOutliers.happened(wakeDay: "2026-03-12", evidence: e, calendar: cal).isEmpty)
    }

    // MARK: Ranking

    func testPhysiologyRanksOnlyTheReadingsDirection() {
        let found = [NightFinding(cause: .lateBedtime), NightFinding(cause: .hardDay), NightFinding(cause: .lateCaffeine)]
        // Deep sleep below normal: caffeine and a late bedtime do not raise it; a hard day raises it.
        let low = NightOutliers.rank(found, measure: .deep, above: false)
        XCTAssertEqual(low.likely.map(\.cause), [.lateCaffeine])
        XCTAssertEqual(Set(low.also.map(\.cause)), [.lateBedtime, .hardDay])
        let high = NightOutliers.rank(found, measure: .deep, above: true)
        XCTAssertEqual(high.likely.map(\.cause), [.hardDay])
    }

    func testOwnLinkOutranksPhysiologyOnlyInTheReadingsDirection() {
        let found = [NightFinding(cause: .alcohol), NightFinding(cause: .lateMeal)]
        // Resting pulse above normal; the wearer's own days link late meals to a higher pulse.
        let r = NightOutliers.rank(found, measure: .restingPulse, above: true, links: [.lateMeal: 0.6])
        XCTAssertEqual(r.likely.map(\.cause), [.lateMeal, .alcohol])
        // A link the other way does not count; physiology order stands.
        let other = NightOutliers.rank(found, measure: .restingPulse, above: true, links: [.lateMeal: -0.6])
        XCTAssertEqual(other.likely.map(\.cause), [.alcohol, .lateMeal])
    }

    func testAnswerWins() {
        let found = [NightFinding(cause: .alcohol), NightFinding(cause: .travel)]
        let confirmed = NightOutliers.rank(found, measure: .hrv, above: false, answer: NightAnswer(confirmed: .travel))
        XCTAssertEqual(confirmed.likely.first?.cause, .travel)
        let rejected = NightOutliers.rank(found, measure: .hrv, above: false, answer: NightAnswer(rejected: [.alcohol]))
        XCTAssertEqual(rejected.likely.map(\.cause), [.travel])
        XCTAssertEqual(rejected.also.map(\.cause), [.alcohol])
    }

    func testNothingMatchingLeavesNoLikelyCause() {
        let r = NightOutliers.rank([NightFinding(cause: .lateBedtime)], measure: .hrv, above: true)
        XCTAssertTrue(r.likely.isEmpty)
        XCTAssertEqual(r.also.map(\.cause), [.lateBedtime])
        XCTAssertTrue(NightOutliers.rank([], measure: .hrv, above: false).likely.isEmpty)
    }

    func testSkinTemperatureIsNotItsOwnCause() {
        let r = NightOutliers.rank([NightFinding(cause: .warmSkin)], measure: .skinTemp, above: true)
        XCTAssertTrue(r.likely.isEmpty && r.also.isEmpty)
    }

    // MARK: Picking and the normal

    func testPickKeepsTheMostUnusualAndCaps() {
        let n = PersonalNormal([50, 55, 60, 65, 70])!   // 60 ± 7.9
        let points: [(value: Double, normal: PersonalNormal?)] = [
            (60, n), (40, n), (90, n), (66, n), (75, n), (29, n), (52, nil),
        ]
        XCTAssertEqual(NightOutliers.pick(points), [5, 2, 1])
        XCTAssertEqual(NightOutliers.pick(points, cap: 10), [5, 2, 1, 4])
        XCTAssertTrue(NightOutliers.pick([]).isEmpty)
    }

    func testRollingNormalMatchesTheThirtyDaysUpToEachReading() {
        let start = cal.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12))!
        let dates = (0..<60).map { cal.date(byAdding: .day, value: $0, to: start)! }
        let values = (0..<60).map { Double(($0 * 7) % 13) }
        let rolled = PersonalNormal.rolling(dates: dates, values: values, calendar: cal)
        for i in dates.indices {
            let cutoff = cal.date(byAdding: .day, value: -30, to: dates[i])!
            let direct = PersonalNormal(zip(dates, values).filter { $0.0 > cutoff && $0.0 <= dates[i] }.map(\.1))
            XCTAssertEqual(rolled[i]?.mean ?? -1, direct?.mean ?? -1, accuracy: 1e-9)
            XCTAssertEqual(rolled[i]?.high ?? -1, direct?.high ?? -1, accuracy: 1e-9)
        }
        XCTAssertNil(rolled[3])   // fewer than five readings
    }

    func testBedtimeLatenessFromTheMedian() {
        // 23:00, 23:30, 00:00, 01:30: median 23:45; 01:30 is 105 minutes late, measured across midnight.
        let late = PersonalInsights.bedtimeLateness(["a": 1380, "b": 1410, "c": 0, "d": 90])!
        XCTAssertEqual(late["d"]!, 105, accuracy: 0.001)
        XCTAssertEqual(late["a"]!, -45, accuracy: 0.001)
    }
}
