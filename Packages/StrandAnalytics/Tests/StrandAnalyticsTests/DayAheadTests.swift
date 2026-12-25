import XCTest
@testable import StrandAnalytics

final class DayAheadTests: XCTestCase {
    /// Midnight UTC; hours may be fractions or run past 24.
    private func at(_ h: Double) -> Date { Date(timeIntervalSince1970: 1_797_984_000 + h * 3600) }

    private func ahead(wake: Double = 7, asleep: Double = 300, napped: Double = 0, bed: Double? = 23, usualWake: Double? = 7,
                       usualBed: Double? = 23, now: Double = 9) -> DayAhead {
        DayAhead(wake: at(wake), asleepMin: asleep, needMin: 480, nappedMin: napped, bedtime: bed.map(at),
                 usualWake: usualWake.map(at), usualBed: usualBed.map(at), now: at(now))
    }

    func testGrogginessLastsLongerAfterAShortNight() {
        XCTAssertEqual(ahead(asleep: 470).groggyUntil, at(7.5))
        XCTAssertEqual(ahead(asleep: 421).groggyUntil, at(7.5), "59 minutes short is a normal night")
        XCTAssertEqual(ahead(asleep: 420).groggyUntil, at(8.5))
    }

    func testPeaksAndDipSitWhereTheModelsAuthorPutsThem() throws {
        let r = try XCTUnwrap(ahead().rhythm)
        XCTAssertEqual(r.morningPeak.timeIntervalSince(at(10)), 0, accuracy: 3600)
        XCTAssertEqual(r.dip.timeIntervalSince(at(14)), 0, accuracy: 3600)
        XCTAssertEqual(r.eveningPeak.timeIntervalSince(at(20)), 0, accuracy: 3600)
        for t in [r.morningPeak, r.dip, r.eveningPeak] { XCTAssertEqual(t.timeIntervalSince1970.truncatingRemainder(dividingBy: 900), 0) }
    }

    func testTheyFollowTheUsualSleepNotLastNights() {
        XCTAssertEqual(ahead(wake: 5).rhythm, ahead().rhythm)
        XCTAssertEqual(ahead(usualWake: 9, usualBed: 25).rhythm?.dip, ahead().rhythm?.dip.addingTimeInterval(7200))
    }

    func testEveryPlausibleDayHasThem() {
        for awake in stride(from: 12.0, through: 20, by: 0.25) {
            let r = ahead(usualBed: 7 + awake).rhythm
            XCTAssertNotNil(r, "\(awake) h awake")
            if let r { XCTAssertTrue(r.morningPeak < r.dip && r.dip < r.eveningPeak && r.eveningPeak < at(7 + awake), "\(awake)") }
        }
        XCTAssertNil(ahead(usualBed: 18).rhythm)
        XCTAssertNil(ahead(usualWake: nil).rhythm)
    }

    func testAShortNightGetsANapInTheDip() throws {
        let nap = try XCTUnwrap(ahead().nap)
        XCTAssertEqual(nap.at, ahead().rhythm?.dip)
        XCTAssertEqual(nap.latest, at(15))
        XCTAssertNil(ahead(now: 14.9).nap?.at, "the time has come: now")
        XCTAssertNotNil(ahead(now: 14.9).nap)
    }

    func testNoNapWhenItWouldNotHelp() {
        XCTAssertNil(ahead(asleep: 460).nap, "a normal night")
        XCTAssertNil(ahead(now: 15).nap, "too close to bedtime")
        XCTAssertNil(ahead(now: 18).nap)
        XCTAssertNil(ahead(napped: 15).nap, "already napped")
        XCTAssertNil(ahead(bed: nil).nap)
        XCTAssertNil(ahead(usualWake: nil).nap, "a jet lag plan has its own naps")
        XCTAssertNil(ahead(bed: 18).nap, "10:00 is three hours after waking")
    }

    func testAnEarlyBedtimeTonightBringsTheNapForward() {
        XCTAssertEqual(ahead(bed: 21).nap?.at, at(13))
    }
}
