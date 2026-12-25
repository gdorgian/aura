import XCTest
import WhoopStore
@testable import StrandAnalytics

/// Reading nights against the schedule, the item to act on now, the meter and the homecoming rule, on the same
/// synthetic Athens wearer as `JetLagScheduleTests` (usual sleep 23:00 to 07:00).
final class JetLagReadingTests: XCTestCase {
    typealias C = JetLagCoach
    private let h = 3600.0
    private let athens = TimeZone(identifier: "Europe/Athens")!

    private var base: C.Baseline {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = athens
        let last = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 7))!
        let nights = (0..<14).reversed().map { back -> C.Night in
            let end = cal.date(byAdding: .day, value: -back, to: last)!
            return .init(start: end.addingTimeInterval(-8 * h), end: end, efficiency: 0.9)
        }
        return C.baseline(nights: nights, home: athens)!
    }

    private func trip(to zone: String, flight: Double) -> C.Trip {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = athens
        let dep = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 10))!
        return .init(homeZone: "Europe/Athens", destZone: zone, destName: zone, departure: dep, arrival: dep.addingTimeInterval(flight * h),
                     destBedMinute: 23 * 60, destWakeMinute: 7 * 60, pace: .balanced, preDays: 0)
    }

    private func row(_ id: String, _ date: Date?) -> TimeZoneRow {
        let since = date.map { Int64($0.timeIntervalSince1970) } ?? 0
        return TimeZoneRow(since: since, identifier: id, offsetSeconds: TimeZone(identifier: id)!.secondsFromGMT(for: date ?? Date(timeIntervalSince1970: 0)))
    }

    private func day(_ d: Int, _ hour: Int = 12) -> Date {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .gmt
        return cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: hour))!
    }

    // MARK: Nights in

    func testASleepCutAtLandingIsReadAsOneSpan() {
        // Fiji goes the long way, later, and lands late on day 1: its sleep is cut at landing.
        let s = C.schedule(trip: trip(to: "Pacific/Fiji", flight: 20), baseline: base)
        let cut = s.days.first { d in d.items.filter { $0.kind == .sleep }.count > 1 }
        let d = try? XCTUnwrap(cut, "a sleep cut in pieces")
        guard let d else { return }
        let span = C.sleepSpan(d)!
        let pieces = d.items.filter { $0.kind == .sleep }
        XCTAssertEqual(span.start, pieces.map(\.start).min())
        XCTAssertEqual(span.end, pieces.map(\.end).max())
    }

    func testNightsAreReadAgainstTheScheduleAsTheyCome() {
        let t = trip(to: "Asia/Tokyo", flight: 13)
        // Sleep exactly as asked, one night after another, the way the engine's own tests do.
        var nights: [C.Night] = []
        var reports: [C.NightReport] = []
        for i in 0..<5 {
            let span = C.sleepSpan(C.schedule(trip: t, baseline: base, reports: reports).days[i])!
            let n = C.Night(start: span.start, end: span.end, efficiency: 0.9)
            nights.append(n); reports.append(.init(night: n))
        }
        let lastWake = nights.last!.end
        var asked: [(Date, Date)] = []
        let read = C.readNights(trip: t, baseline: base, nights: nights.reversed(), now: lastWake.addingTimeInterval(7 * h)) { planned, _ in
            asked.append(planned); return (false, false)
        }
        XCTAssertEqual(read, reports)
        XCTAssertEqual(asked.count, 5)
        // Not read until six hours after the planned wake.
        XCTAssertEqual(C.readNights(trip: t, baseline: base, nights: nights, now: lastWake.addingTimeInterval(5 * h)) { _, _ in (false, false) }.count, 4)
    }

    func testAMissingNightIsNotFilledByItsNeighbour() {
        let t = trip(to: "Asia/Tokyo", flight: 13)
        var reports: [C.NightReport] = []
        var nights: [C.Night] = []
        for i in 0..<4 {
            let span = C.sleepSpan(C.schedule(trip: t, baseline: base, reports: reports).days[i])!
            let n = C.Night(start: span.start, end: span.end, efficiency: 0.9)
            reports.append(.init(night: n))
            nights.append(n)
        }
        // Night 2 was not worn: nights 1 and 3 must not be used twice.
        nights.remove(at: 2)
        let read = C.readNights(trip: t, baseline: base, nights: nights, now: nights.last!.end.addingTimeInterval(7 * h)) { _, _ in (false, false) }
        let used = read.compactMap(\.night)
        XCTAssertEqual(used.count, Set(used.map(\.start)).count, "each recorded night once")
        XCTAssertNil(read[2].night)
    }

    func testTheContextIsPassedThrough() {
        let t = trip(to: "Asia/Tokyo", flight: 13)
        let read = C.readNights(trip: t, baseline: base, nights: [], now: t.arrival.addingTimeInterval(5 * 86_400)) { _, n in
            XCTAssertNil(n); return (true, true)
        }
        XCTAssertFalse(read.isEmpty)
        XCTAssertTrue(read.allSatisfy { $0.night == nil && $0.confounded && $0.recoveryLow })
    }

    // MARK: Now

    func testSleepLeadsAndLightNeverHidesBehindCoffee() {
        let s = C.schedule(trip: trip(to: "Asia/Tokyo", flight: 13), baseline: base)
        for d in s.days {
            if let sleep = d.items.first(where: { $0.kind == .sleep && $0.end.timeIntervalSince($0.start) > 600 }) {
                let mid = sleep.start.addingTimeInterval(sleep.end.timeIntervalSince(sleep.start) / 2)
                let c = C.current(s, at: mid)
                XCTAssertEqual(c?.item.kind, .sleep); XCTAssertEqual(c?.running, true)
            }
            for seek in d.items where seek.kind == .seekLight {
                XCTAssertEqual(C.current(s, at: seek.start.addingTimeInterval(60))?.item.kind, .seekLight)
            }
            // Coffee leads only within three hours of its cut-off.
            if let coffee = d.items.first(where: { $0.kind == .caffeine }), coffee.end.timeIntervalSince(coffee.start) > 4 * h {
                let early = C.current(s, at: coffee.end.addingTimeInterval(-3.5 * h))
                XCTAssertNotEqual(early?.item.kind, .caffeine)
            }
        }
        // Before the plan: the next thing to do, not under way.
        let before = C.current(s, at: s.days[0].start.addingTimeInterval(-86_400))
        XCTAssertEqual(before?.running, false)
        // After it: nothing.
        XCTAssertNil(C.current(s, at: s.days.last!.start.addingTimeInterval(3 * 86_400)))
    }

    // MARK: Meter

    func testTheMeterCountsAlongTheChosenWay() {
        // 10 h east goes the long way: 14 h later, never "14 h behind".
        let fiji = C.schedule(trip: trip(to: "Pacific/Fiji", flight: 20), baseline: base)
        let m = C.meter(fiji, at: fiji.days[0].start.addingTimeInterval(h))!
        XCTAssertEqual(m.direction, .delay)
        XCTAssertEqual(m.toGo, 14, accuracy: 0.01)
        XCTAssertEqual(m.legHours, 14, accuracy: 0.01)
        // Later in the trip, what the last night slept left: an hour after day 3 begins at its wake (the clock runs
        // so late that day 2's sleep ends in the evening of day 3's date).
        let wake2 = C.sleepSpan(fiji.days[2])!.end
        XCTAssertEqual(C.livingDay(fiji, at: fiji.days[3].start.addingTimeInterval(h)), 2)
        let d3 = C.meter(fiji, at: wake2.addingTimeInterval(h))!
        XCTAssertEqual(d3.toGo, fiji.days[2].toGo, accuracy: 0.001)
        XCTAssertLessThan(d3.toGo, 14)
    }

    func testTheMeterSaysTheMorningOfLocalTime() {
        let s = C.schedule(trip: trip(to: "Asia/Tokyo", flight: 13), baseline: base)
        let e = try! XCTUnwrap(s.expectedOnLocalDay)
        let m = C.meter(s, at: s.days[0].start)!
        XCTAssertEqual(m.onLocalBy, s.days[e + 1].start, "the morning after the night that closes the gap")
        XCTAssertEqual(m.onLocalZone, "Asia/Tokyo")
        XCTAssertFalse(m.reached)
        XCTAssertGreaterThanOrEqual(m.spreadDays, 1)
        // A short stay keeps home time: no meter.
        var short = trip(to: "Asia/Tokyo", flight: 13); short.returnAt = short.arrival.addingTimeInterval(2 * 86_400)
        XCTAssertNil(C.meter(C.schedule(trip: short, baseline: base), at: short.arrival))
    }

    // MARK: Homecoming

    func testTheZoneTheWearerLivesIn() {
        let back = [row("Europe/Athens", nil), row("Asia/Tokyo", day(3)), row("Europe/Athens", day(12))]
        XCTAssertEqual(TravelZones.livesIn(back)?.identifier, "Europe/Athens")
        XCTAssertTrue(TravelZones.comesHome(TravelZones.latestChange(back)!, history: back))

        let twoStops = [row("Europe/Athens", nil), row("Asia/Tokyo", day(3)), row("Asia/Seoul", day(6)), row("Europe/Athens", day(12))]
        XCTAssertTrue(TravelZones.comesHome(TravelZones.latestChange(twoStops)!, history: twoStops))

        // The first trip out is not a homecoming, however long the stay there.
        let out = [row("Europe/Athens", day(1)), row("Asia/Tokyo", day(3))]
        XCTAssertEqual(TravelZones.livesIn(out)?.identifier, "Europe/Athens")
        XCTAssertFalse(TravelZones.comesHome(TravelZones.latestChange(out)!, history: out))
        XCTAssertNil(TravelZones.livesIn([row("Europe/Athens", nil)]))
    }

    func testAHomecomingWithNoTripBuiltPlansTheWayBack() {
        let history = [row("Europe/Athens", nil), row("Asia/Tokyo", day(3)), row("Europe/Athens", day(12))]
        let change = TravelZones.latestChange(history)!
        let out = C.impliedTrip(home: "Europe/Athens", homecoming: change, baseline: base)
        XCTAssertEqual(out.homeZone, "Europe/Athens"); XCTAssertEqual(out.destZone, "Asia/Tokyo")
        XCTAssertEqual(out.arrival, change.from.since == 0 ? out.arrival : Date(timeIntervalSince1970: TimeInterval(change.from.since)))
        XCTAssertLessThan(out.departure, out.arrival)
        XCTAssertEqual(out.destWakeMinute, 7 * 60); XCTAssertEqual(out.destBedMinute, 23 * 60)
        let s = C.schedule(trip: out, baseline: base)
        let leg = C.returnLeg(outbound: out, homeBaseline: base, schedule: s, at: change.at)
        XCTAssertEqual(leg.trip.destZone, "Europe/Athens")
        XCTAssertEqual(leg.trip.homeward, true)
        // Nine days in Tokyo moved the clock all the way: the plan back is the 7 h back, later.
        let home = C.schedule(trip: leg.trip, baseline: leg.baseline)
        XCTAssertEqual(home.legs.first?.direction, .delay)
        XCTAssertEqual(home.legs.first?.hours ?? 0, 7, accuracy: 0.01)
    }
    // MARK: Pace and days before the flight

    /// The fastest pace is identical to the middle one only for a wearer
    /// with a full, regular baseline: with fewer than 14 nights or a wandering sleep the middle pace is slowed
    /// (`personal`) and the fastest one is not, as long as it stays under the daily limit.
    func testTheFastestPaceEqualsTheMiddleOneOnlyWithAFullRegularBaseline() {
        for zone in ["Asia/Tokyo", "America/New_York"] {
            let mid = trip(to: zone, flight: 12)
            var fast = mid
            fast.pace = .aggressive
            XCTAssertEqual(C.schedule(trip: mid, baseline: base), C.schedule(trip: fast, baseline: base), zone)
            // Ten nights: the middle pace is slowed by 0.9, the fastest is not.
            var short = base; short.nights = 10
            XCTAssertNotEqual(C.schedule(trip: mid, baseline: short), C.schedule(trip: fast, baseline: short), zone)
            XCTAssertLessThan(C.step(.balanced, zone == "Asia/Tokyo" ? .advance : .delay, short),
                              C.step(.aggressive, zone == "Asia/Tokyo" ? .advance : .delay, short), zone)
        }
    }

    func testDaysBeforeTheFlightShiftAtHome() {
        var t = trip(to: "Asia/Tokyo", flight: 13); t.preDays = 2
        let s = C.schedule(trip: t, baseline: base)
        let before = s.days.filter { $0.start.addingTimeInterval(86_400) <= t.departure }
        XCTAssertEqual(before.count, 2)
        XCTAssertTrue(before.allSatisfy { $0.zone == "Europe/Athens" && $0.direction == .advance })
        XCTAssertTrue(before.allSatisfy { d in d.items.contains { $0.kind == .seekLight } && d.items.contains { $0.kind == .sleep } })
        // At home the clock moves at most the daily limit each day.
        XCTAssertEqual(s.legs[0].hours - before[0].toGo, C.advanceLimit, accuracy: 0.01)
        XCTAssertEqual(before[0].toGo - before[1].toGo, C.advanceLimit, accuracy: 0.01)
        // Reminders fire for them.
        let early = C.reminders(s, now: s.days[0].start.addingTimeInterval(-86_400))
        // Day 0's first light block is the plan-start reminder (one reminder per 15 minutes).
        XCTAssertTrue(early.contains { $0.day == 0 && $0.kind == .planStart && $0.itemID.hasPrefix("seekLight") })
        XCTAssertTrue(early.contains { $0.day == 1 && $0.kind == .seekLight })
    }
    // MARK: Arrive adjusted

    func testDaysToShiftAtTheDailyLimits() {
        XCTAssertEqual(C.daysToShift(hours: 7, direction: .advance), 7)
        XCTAssertEqual(C.daysToShift(hours: 2, direction: .advance), 2)
        XCTAssertEqual(C.daysToShift(hours: 7, direction: .delay), 5, "1.5 h a day later")
        XCTAssertEqual(C.daysToShift(hours: 14, direction: .delay), 10, "the long way round from 10 h east")
        XCTAssertEqual(C.daysToShift(hours: 0, direction: .none), 0)
    }

    private func far(_ zone: String, flight: Double, daysAway: Int) -> C.Trip {
        var t = trip(to: zone, flight: flight)
        t.departure = t.departure.addingTimeInterval(Double(daysAway) * 86_400)
        t.arrival = t.arrival.addingTimeInterval(Double(daysAway) * 86_400)
        return t
    }

    func testArriveAdjustedWhenTheDaysFit() {
        // 2 h east (Tbilisi), five days away: two days before and the wearer lands on local time.
        let tbilisi = far("Asia/Tbilisi", flight: 3, daysAway: 5)
        XCTAssertEqual(C.arriveAdjusted(trip: tbilisi, baseline: base, daysBefore: 5), .init(days: 2, full: true, hoursCloser: 2))
        // 6 h west, ten days away: fits.
        let west = C.arriveAdjusted(trip: far("America/Santo_Domingo", flight: 11, daysAway: 10), baseline: base, daysBefore: 10)
        XCTAssertEqual(west?.full, true)
        XCTAssertEqual(west?.days, C.daysToShift(hours: 6, direction: .delay))
        // 7 h east overnight: the flight's own night counts, six days are enough.
        XCTAssertEqual(C.arriveAdjusted(trip: far("Asia/Tokyo", flight: 13, daysAway: 9), baseline: base, daysBefore: 9)?.days, 6)
    }

    func testArriveAdjustedOffersTheMostThatFitsAndTheCap() {
        // 7 h east, four days away: four days, landing 5 h closer.
        let tokyo = C.arriveAdjusted(trip: far("Asia/Tokyo", flight: 13, daysAway: 4), baseline: base, daysBefore: 4)
        XCTAssertEqual(tokyo?.days, 4); XCTAssertEqual(tokyo?.full, false)
        XCTAssertEqual(tokyo?.hoursCloser ?? 0, 5, accuracy: 0.01)
        // 10 h east goes 14 h the long way: never more than seven days before.
        let fiji = C.arriveAdjusted(trip: far("Pacific/Fiji", flight: 20, daysAway: 20), baseline: base, daysBefore: 20)
        XCTAssertEqual(fiji?.days, C.maxPreDays); XCTAssertEqual(fiji?.full, false)
        // Nothing to offer: no days left, no shift, a short stay on home time.
        XCTAssertNil(C.arriveAdjusted(trip: far("Asia/Tokyo", flight: 13, daysAway: 4), baseline: base, daysBefore: 0))
        XCTAssertNil(C.arriveAdjusted(trip: far("Africa/Cairo", flight: 2, daysAway: 5), baseline: base, daysBefore: 5))
        var short = far("Asia/Tokyo", flight: 13, daysAway: 5); short.returnAt = short.arrival.addingTimeInterval(2 * 86_400)
        XCTAssertNil(C.arriveAdjusted(trip: short, baseline: base, daysBefore: 5))
    }

    func testPartWayAtHomeTheRestAtTheDestination() {
        for (zone, flight) in [("Asia/Tokyo", 13.0), ("America/New_York", 11.0)] {
            var t = far(zone, flight: flight, daysAway: 5); t.preDays = 3
            let s = C.schedule(trip: t, baseline: base)
            let landing = C.meter(s, at: t.arrival)!
            XCTAssertGreaterThan(landing.toGo, 0.25, zone)
            XCTAssertLessThan(landing.toGo, s.legs[0].hours, zone)
            // The days after the landing finish it.
            XCTAssertEqual(s.days.last!.toGo, 0, accuracy: 0.01, zone)
            XCTAssertTrue(s.days.filter { $0.start > t.arrival }.contains { $0.direction != .none }, zone)
        }
    }

    func testAFullyAdjustedArrivalOnlyHoldsTheNewTimes() {
        var t = far("Asia/Tokyo", flight: 13, daysAway: 9)
        t.preDays = C.arriveAdjusted(trip: t, baseline: base, daysBefore: 9)!.days
        let s = C.schedule(trip: t, baseline: base)
        // The flight's own night is the last move: once it ends, nothing is left.
        let flightNight = C.sleepSpan(s.days[C.livingDay(s, at: t.arrival)!])!.end
        XCTAssertEqual(C.meter(s, at: flightNight.addingTimeInterval(60))!.toGo, 0, accuracy: 0.01)
        let after = s.days.filter { $0.start > t.departure }
        XCTAssertFalse(after.isEmpty)
        XCTAssertTrue(after.allSatisfy { $0.direction == .none && $0.toGo <= 0.25 })
        XCTAssertTrue(after.allSatisfy { d in d.items.contains { $0.kind == .sleep } })
    }
}
