import XCTest
import WhoopStore
@testable import StrandAnalytics

final class TravelZonesTests: XCTestCase {
    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .gmt
        return cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func row(_ id: String, _ date: Date?) -> TimeZoneRow {
        let since = date.map { Int64($0.timeIntervalSince1970) } ?? 0
        let offset = TimeZone(identifier: id)!.secondsFromGMT(for: date ?? Date(timeIntervalSince1970: 0))
        return TimeZoneRow(since: since, identifier: id, offsetSeconds: offset)
    }

    // MARK: Zone at a time

    func testZoneAtATimeAcrossSeveralChanges() {
        let history = [row("Europe/Athens", nil), row("Asia/Tokyo", at(2026, 12, 3)),
                       row("America/New_York", at(2026, 12, 10)), row("Europe/Athens", at(2026, 12, 20))]
        XCTAssertEqual(TravelZones.zone(at: at(2020, 1, 1), in: history)?.identifier, "Europe/Athens", "older nights read as the first zone")
        XCTAssertEqual(TravelZones.zone(at: at(2026, 12, 3), in: history)?.identifier, "Asia/Tokyo", "a change counts from its own second")
        XCTAssertEqual(TravelZones.zone(at: at(2026, 12, 9), in: history)?.identifier, "Asia/Tokyo")
        XCTAssertEqual(TravelZones.zone(at: at(2026, 12, 15), in: history)?.identifier, "America/New_York")
        XCTAssertEqual(TravelZones.zone(at: at(2027, 1, 1), in: history)?.identifier, "Europe/Athens")
        XCTAssertNil(TravelZones.zone(at: Date(), in: []))
        // A night is read in the zone of its wake: slept on the plane into Tokyo, woke there.
        XCTAssertEqual(TravelZones.zone(ofNightEndingAt: at(2026, 12, 3, 22), in: history)?.identifier, "Asia/Tokyo")
        XCTAssertEqual(TravelZones.zone(ofNightEndingAt: at(2026, 12, 2, 5), in: history)?.identifier, "Europe/Athens")
    }

    // MARK: The 3 h rule

    /// The model skips the store when the history it holds ends in the phone's zone: the same test the store
    /// makes (identifier only, the newest row), so the skip never misses a row the store would add.
    func testHistoryEndsInTheSameZoneOnlyByItsNewestIdentifier() {
        let history = [row("Europe/Athens", nil), row("Asia/Tokyo", at(2026, 12, 3))]
        XCTAssertTrue(TravelZones.endsIn(history, identifier: "Asia/Tokyo"))
        XCTAssertFalse(TravelZones.endsIn(history, identifier: "Europe/Athens"), "an older row is not the newest")
        XCTAssertFalse(TravelZones.endsIn([], identifier: "Asia/Tokyo"), "nothing held yet: the store is read")
        var moved = history
        moved[1].offsetSeconds += 3600
        XCTAssertTrue(TravelZones.endsIn(moved, identifier: "Asia/Tokyo"), "the offset is not compared, as in the store")
    }

    func testThreeHoursOrMoreIsATripAndLessIsNothing() {
        let home = row("Europe/Athens", nil)
        let tokyo = TravelZones.latestChange([home, row("Asia/Tokyo", at(2026, 12, 3))])
        XCTAssertEqual(tokyo?.hours ?? 0, 7, accuracy: 0.01)
        let ny = TravelZones.latestChange([home, row("America/New_York", at(2026, 12, 3))])
        XCTAssertEqual(ny?.hours ?? 0, -7, accuracy: 0.01)
        XCTAssertNil(TravelZones.latestChange([home, row("Europe/Paris", at(2026, 12, 3))]), "1 h: nothing")
        XCTAssertNil(TravelZones.latestChange([home, row("Asia/Dubai", at(2026, 12, 3))]), "2 h: nothing")
        XCTAssertNotNil(TravelZones.latestChange([home, row("Asia/Karachi", at(2026, 12, 3))]), "exactly 3 h")
        XCTAssertNil(TravelZones.latestChange([home]))
    }

    /// Offsets are compared at the same instant. London's row was written in winter (GMT+0); in July London is
    /// GMT+1, so Moscow (GMT+3 all year) is 2 h ahead, not the 3 h the stored winter offset would say.
    func testDaylightSavingOnEitherSideNeverMakesATrip() {
        let winterLondon = row("Europe/London", at(2026, 1, 15))
        XCTAssertEqual(winterLondon.offsetSeconds, 0)
        XCTAssertNil(TravelZones.latestChange([winterLondon, row("Europe/Moscow", at(2026, 7, 15))]))
        // In January the same pair is 3 h apart: a trip.
        XCTAssertEqual(TravelZones.latestChange([winterLondon, row("Europe/Moscow", at(2026, 1, 20))])?.hours ?? 0, 3, accuracy: 0.01)
        // Daylight saving on the far side: Sydney is 9 h ahead of Athens in December, 7 h in July.
        let athens = row("Europe/Athens", nil)
        XCTAssertEqual(TravelZones.latestChange([athens, row("Australia/Sydney", at(2026, 12, 1))])?.hours ?? 0, 9, accuracy: 0.01)
        XCTAssertEqual(TravelZones.latestChange([athens, row("Australia/Sydney", at(2026, 7, 1))])?.hours ?? 0, 7, accuracy: 0.01)
        // A zone the system no longer knows falls back to its stored offset.
        let unknown = TimeZoneRow(since: 0, identifier: "Nowhere/Gone", offsetSeconds: 0)
        XCTAssertEqual(TravelZones.latestChange([unknown, row("Asia/Tokyo", at(2026, 12, 3))])?.hours ?? 0, 9, accuracy: 0.01)
    }

    // MARK: Coming home

    func testReturnHomeIsTheNewestRowBackOnTheHomeClock() {
        let departure = at(2026, 12, 3, 8)
        let out = [row("Europe/Athens", nil), row("Asia/Tokyo", at(2026, 12, 3, 20))]
        XCTAssertFalse(TravelZones.returnedHome(out, homeZone: "Europe/Athens", after: departure), "still away")
        let back = out + [row("Europe/Athens", at(2026, 12, 12))]
        XCTAssertTrue(TravelZones.returnedHome(back, homeZone: "Europe/Athens", after: departure))
        // Another identifier on the home clock counts as home: Helsinki keeps Athens' clock all year.
        let helsinki = out + [row("Europe/Helsinki", at(2026, 12, 12))]
        XCTAssertTrue(TravelZones.returnedHome(helsinki, homeZone: "Europe/Athens", after: departure))
        // Before the trip's departure, a change is not its return.
        XCTAssertFalse(TravelZones.returnedHome(back, homeZone: "Europe/Athens", after: at(2026, 12, 13)))
        // Two home-clock rows in a row are no return.
        let still = [row("Europe/Athens", nil), row("Europe/Helsinki", at(2026, 12, 12))]
        XCTAssertFalse(TravelZones.returnedHome(still, homeZone: "Europe/Athens", after: departure))
    }

    // MARK: Which nights make the baseline

    func testBaselineCutoffStopsAtTheFlight() {
        let now = at(2026, 12, 6)
        let history = [row("Europe/Athens", nil), row("Asia/Tokyo", at(2026, 12, 3, 20))]
        // Set up in Tokyo three days after landing: the nights before the change, not the travel nights.
        let arrived = TravelZones.arrived(at: "Asia/Tokyo", history: history, now: now)
        XCTAssertNotNil(arrived)
        XCTAssertEqual(TravelZones.baselineCutoff(now: now, departure: nil, arrived: arrived), at(2026, 12, 3, 20))
        // A departure the wearer entered before the change moves the cutoff earlier still.
        XCTAssertEqual(TravelZones.baselineCutoff(now: now, departure: at(2026, 12, 3, 8), arrived: arrived), at(2026, 12, 3, 8))
        // A trip to somewhere else, still to come: the present behaviour, nights before now.
        XCTAssertNil(TravelZones.arrived(at: "America/New_York", history: history, now: now))
        XCTAssertEqual(TravelZones.baselineCutoff(now: now, departure: at(2026, 12, 9), arrived: nil), now)
        // A change older than three weeks is home now.
        XCTAssertNil(TravelZones.arrived(at: "Asia/Tokyo", history: history, now: at(2027, 1, 30)))

        // The nights the cutoff keeps: those that woke before it.
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .gmt
        let nights = (0..<20).map { back -> JetLagCoach.Night in
            let end = cal.date(byAdding: .day, value: -back, to: at(2026, 12, 6, 5))!
            return .init(start: end.addingTimeInterval(-8 * 3600), end: end)
        }
        let cut = TravelZones.baselineCutoff(now: now, departure: nil, arrived: arrived)
        let kept = nights.filter { $0.end < cut }
        XCTAssertEqual(kept.map(\.end).max(), at(2026, 12, 3, 5), "the last home morning")
        XCTAssertEqual(kept.count, 17)
    }

    /// A trip stored before `homeward` existed still loads, as a trip out.
    func testATripStoredBeforeTheReturnLegStillLoads() throws {
        let old = #"{"homeZone":"Europe/Athens","destZone":"Asia/Tokyo","destName":"Tokyo","departure":786362400,"#
            + #""arrival":786409200,"destBedMinute":1380,"destWakeMinute":420,"pace":"balanced","preDays":0,"extraDays":1}"#
        let trip = try JSONDecoder().decode(JetLagCoach.Trip.self, from: Data(old.utf8))
        XCTAssertEqual(trip.destZone, "Asia/Tokyo")
        XCTAssertEqual(trip.extraDays, 1)
        XCTAssertNil(trip.homeward)
        let again = try JSONDecoder().decode(JetLagCoach.Trip.self, from: JSONEncoder().encode(trip))
        XCTAssertEqual(again, trip)
    }

    /// The card asks for three weeks after a change, the notification only within a day: a change found late
    /// (Aura not opened, or brought by a backup) never announces a trip long over.
    func testOldChangesAreNotOfferedOrAnnounced() {
        let change = TravelZones.latestChange([row("Europe/Athens", nil), row("Asia/Tokyo", at(2026, 12, 3))])!
        XCTAssertTrue(TravelZones.announces(change, now: at(2026, 12, 3, 20)))
        XCTAssertFalse(TravelZones.announces(change, now: at(2026, 12, 5)))
        XCTAssertTrue(TravelZones.offers(change, now: at(2026, 12, 20)))
        XCTAssertFalse(TravelZones.offers(change, now: at(2026, 12, 25)))
        // The setup reads the same window, so a card it offers always opens with the home zone known.
        XCTAssertNotNil(TravelZones.arrived(at: "Asia/Tokyo", history: [change.from, change.to], now: at(2026, 12, 20)))
        XCTAssertNil(TravelZones.arrived(at: "Asia/Tokyo", history: [change.from, change.to], now: at(2026, 12, 25)))
    }

    func testCityFromAZoneIdentifier() {
        XCTAssertEqual(TravelZones.city("America/New_York"), "New York")
        XCTAssertEqual(TravelZones.city("America/Argentina/Buenos_Aires"), "Buenos Aires")
        XCTAssertEqual(TravelZones.city("UTC"), "UTC")
    }

    // MARK: The plan home

    private let athens = TimeZone(identifier: "Europe/Athens")!

    private var homeBaseline: JetLagCoach.Baseline {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = athens
        let last = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 7))!
        let nights = (0..<14).map { back -> JetLagCoach.Night in
            let end = cal.date(byAdding: .day, value: -back, to: last)!
            return .init(start: end.addingTimeInterval(-8 * 3600), end: end, efficiency: 0.9)
        }
        return JetLagCoach.baseline(nights: nights, home: athens)!
    }

    private var tokyoTrip: JetLagCoach.Trip {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = athens
        let dep = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 10))!
        return .init(homeZone: "Europe/Athens", destZone: "Asia/Tokyo", destName: "Tokyo", departure: dep,
                     arrival: dep.addingTimeInterval(13 * 3600), destBedMinute: 23 * 60, destWakeMinute: 7 * 60,
                     pace: .balanced, preDays: 0)
    }

    /// After a full 7 h shift east, the way home is 7 h back west (later); after two days away it is short.
    func testReturnLegStartsFromWhereTheClockIsAndAimsForHome() {
        let base = homeBaseline
        func moved(_ h: Double) -> Double { JetLagCoach.wrap24(base.tminUTC - h) }
        let home = at(2026, 12, 14, 18)

        let full = JetLagCoach.returnLeg(outbound: tokyoTrip, homeBaseline: base, bodyTminUTC: moved(7), at: home)
        XCTAssertEqual(full.trip.homeZone, "Asia/Tokyo")
        XCTAssertEqual(full.trip.destZone, "Europe/Athens")
        XCTAssertEqual(full.trip.destName, "Athens")
        XCTAssertEqual(full.trip.homeward, true)
        XCTAssertEqual(full.trip.destWakeMinute, 7 * 60, "the usual home wake")
        XCTAssertEqual(full.trip.destBedMinute, 23 * 60)
        let back = JetLagCoach.shift(trip: full.trip, baseline: full.baseline)
        XCTAssertEqual(back.direction, .delay)
        XCTAssertEqual(back.hours, 7, accuracy: 0.01)
        XCTAssertFalse(JetLagCoach.schedule(trip: full.trip, baseline: full.baseline).days.isEmpty)

        let short = JetLagCoach.returnLeg(outbound: tokyoTrip, homeBaseline: base, bodyTminUTC: moved(2), at: home)
        let shortBack = JetLagCoach.shift(trip: short.trip, baseline: short.baseline)
        XCTAssertEqual(shortBack.direction, .delay)
        XCTAssertEqual(shortBack.hours, 2, accuracy: 0.01)

        // Nothing moved: the clock is still home, nothing to undo.
        let none = JetLagCoach.returnLeg(outbound: tokyoTrip, homeBaseline: base, bodyTminUTC: moved(0), at: home)
        XCTAssertEqual(JetLagCoach.shift(trip: none.trip, baseline: none.baseline).direction, .none)
    }
}
