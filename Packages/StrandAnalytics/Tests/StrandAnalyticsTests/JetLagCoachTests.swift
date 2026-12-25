import XCTest
@testable import StrandAnalytics

final class JetLagCoachTests: XCTestCase {
    private let athens = TimeZone(identifier: "Europe/Athens")!

    /// Usual sleep in Athens, 23:00 to 07:00 local, for `count` nights ending on 1 Dec 2026.
    private func nights(_ count: Int = 14, bed: Int = 23, wake: Int = 7) -> [JetLagCoach.Night] {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = athens
        let last = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: wake))!
        return (0..<count).reversed().map { back in
            let end = cal.date(byAdding: .day, value: -back, to: last)!
            return .init(start: end.addingTimeInterval(-Double((wake - bed + 24) % 24) * 3600), end: end, efficiency: 0.9)
        }
    }

    private func trip(to zone: String, depart: DateComponents, hours: Double, pace: JetLagCoach.Pace = .balanced,
                      pre: Int = 0) -> JetLagCoach.Trip {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = athens
        let dep = cal.date(from: depart)!
        return .init(homeZone: "Europe/Athens", destZone: zone, destName: zone, departure: dep,
                     arrival: dep.addingTimeInterval(hours * 3600), destBedMinute: 23 * 60, destWakeMinute: 7 * 60,
                     pace: pace, preDays: pre)
    }

    private var base: JetLagCoach.Baseline { JetLagCoach.baseline(nights: nights(), home: athens)! }

    func testBaselineNeedsSevenNightsAndReadsTheUsualSleep() {
        XCTAssertNil(JetLagCoach.baseline(nights: nights(6), home: athens))
        let b = base
        XCTAssertEqual(b.usualMinutes, 480, accuracy: 1)
        // 07:00 Athens in December is 05:00 UTC; Tmin 2.5 h before.
        XCTAssertEqual(b.tminUTC, 2.5, accuracy: 0.01)
        XCTAssertEqual(b.chronotype, .balanced)
    }

    func testEastIsAnAdvanceWestADelayAndALongEastTripGoesTheOtherWay() {
        let d = DateComponents(year: 2026, month: 12, day: 3, hour: 10)
        let tokyo = JetLagCoach.shift(trip: trip(to: "Asia/Tokyo", depart: d, hours: 13), baseline: base)
        XCTAssertEqual(tokyo.direction, .advance); XCTAssertEqual(tokyo.hours, 7, accuracy: 0.01)
        let ny = JetLagCoach.shift(trip: trip(to: "America/New_York", depart: d, hours: 11), baseline: base)
        XCTAssertEqual(ny.direction, .delay); XCTAssertEqual(ny.hours, 7, accuracy: 0.01)
        // Sydney in December is 9 h ahead of Athens: 9 days at 1 h a day earlier beat 10 days at 1.5 h later.
        let sydney = JetLagCoach.shift(trip: trip(to: "Australia/Sydney", depart: d, hours: 20), baseline: base)
        XCTAssertEqual(sydney.direction, .advance); XCTAssertEqual(sydney.hours, 9, accuracy: 0.01)
        // Ten hours ahead (Fiji): 10 days either way, and a tie goes the long way round, 14 h later.
        let fiji = JetLagCoach.shift(trip: trip(to: "Pacific/Fiji", depart: d, hours: 20), baseline: base)
        XCTAssertEqual(fiji.direction, .delay); XCTAssertEqual(fiji.hours, 14, accuracy: 0.01)
    }
}
