import XCTest
@testable import StrandAnalytics

/// The day-by-day schedule on synthetic trips from Athens (usual sleep 23:00 to 07:00, so Tmin 02:30 UTC... in
/// December 04:30 local, 02:30 UTC). Every trip is checked against the same safety rules (`assertSafe`).
final class JetLagScheduleTests: XCTestCase {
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

    /// Leaves Athens on 3 Dec 2026 at 10:00 local.
    private func trip(to zone: String, flight: Double, stayDays: Double? = nil, stops: [C.Stop]? = nil,
                      melatonin: Bool? = nil, destPlace: C.Place? = nil, pre: Int = 0) -> C.Trip {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = athens
        let dep = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 10))!
        let arr = dep.addingTimeInterval(flight * h)
        return .init(homeZone: "Europe/Athens", destZone: zone, destName: zone, departure: dep, arrival: arr,
                     destBedMinute: 23 * 60, destWakeMinute: 7 * 60, pace: .balanced, preDays: pre,
                     destPlace: destPlace, stops: stops, returnAt: stayDays.map { arr.addingTimeInterval($0 * 86_400) },
                     melatonin: melatonin)
    }

    private var tokyo: C.Trip { trip(to: "Asia/Tokyo", flight: 13) }
    private var westSixHours: C.Trip { trip(to: "America/Santo_Domingo", flight: 11) }
    private var fiji: C.Trip { trip(to: "Pacific/Fiji", flight: 20) }
    private var dubai: C.Trip { trip(to: "Asia/Dubai", flight: 4.5) }
    private var shortTokyo: C.Trip { trip(to: "Asia/Tokyo", flight: 13, stayDays: 2) }
    private func viaDubai(stopHours: Double) -> C.Trip {
        var t = tokyo
        let land = t.departure.addingTimeInterval(4.5 * h)
        let off = land.addingTimeInterval(stopHours * h)
        t.stops = [.init(zone: "Asia/Dubai", arrival: land, departure: off)]
        t.arrival = off.addingTimeInterval(9.5 * h)
        return t
    }

    private func sleepOf(_ day: C.PlanDay) -> (Date, Date) {
        let s = day.items.filter { $0.kind == .sleep }
        return (s.map(\.start).min()!, s.map(\.end).max()!)
    }

    /// Reports built the way the app builds them: each night matched to the sleep the schedule asked for, slept
    /// `shift(i)` hours later (negative: earlier) than asked.
    private func lived(_ t: C.Trip, nights: Int, shift: (Int) -> Double = { _ in 0 }) -> [C.NightReport] {
        var reports: [C.NightReport] = []
        for i in 0..<nights {
            let s = C.schedule(trip: t, baseline: base, reports: reports)
            guard i < s.days.count else { break }
            let (bed, wake) = sleepOf(s.days[i])
            reports.append(.init(night: .init(start: bed.addingTimeInterval(shift(i) * h), end: wake.addingTimeInterval(shift(i) * h), efficiency: 0.9)))
        }
        return reports
    }

    /// The rules every schedule keeps, every day.
    private func assertSafe(_ s: C.Schedule, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let sleeps = s.days.flatMap { d in d.items.filter { $0.kind == .sleep } }
        for d in s.days {
            let prevUnc = d.index == 0 ? C.homeUncertainty : s.days[d.index - 1].uncertainty
            let middle = d.previousTmin.addingTimeInterval(d.tmin.timeIntervalSince(d.previousTmin) / 2)
            let low = d.tmin, prev = d.previousTmin, unc = d.uncertainty * h
            let tag = "\(label) day \(d.index)"
            // The clock moves no more than the daily limits, measured night or not.
            let move = d.settledTmin.timeIntervalSince(prev) / h - 24
            XCTAssertGreaterThanOrEqual(move, -C.advanceLimit - 1e-6, "\(tag): advanced past the limit", file: file, line: line)
            XCTAssertLessThanOrEqual(move, C.delayLimit + 1e-6, "\(tag): delayed past the limit", file: file, line: line)
            for item in d.items {
                // Nothing but sleep inside any sleep window.
                if item.kind != .sleep {
                    for z in sleeps where item.start < z.end && z.start < item.end {
                        XCTFail("\(tag): \(item.kind) inside sleep", file: file, line: line)
                    }
                }
                switch (item.kind, d.direction) {
                case (.seekLight, .advance):
                    // Light after the previous low point, with the margin, and before the halfway point.
                    XCTAssertGreaterThanOrEqual(item.start, prev.addingTimeInterval(prevUnc * h - 1), "\(tag): seek too early", file: file, line: line)
                    XCTAssertLessThanOrEqual(item.end, middle, "\(tag): seek past halfway", file: file, line: line)
                case (.seekLight, .delay):
                    XCTAssertLessThanOrEqual(item.end, low.addingTimeInterval(-unc + 1), "\(tag): seek too late", file: file, line: line)
                    XCTAssertGreaterThanOrEqual(item.start, middle, "\(tag): seek before halfway", file: file, line: line)
                case (.seekLight, .none):
                    XCTFail("\(tag): seek light on a day that does not shift", file: file, line: line)
                case (.avoidLight, .advance):
                    XCTAssertGreaterThanOrEqual(item.start, middle, file: file, line: line)
                    XCTAssertLessThanOrEqual(item.end, low.addingTimeInterval(unc + 1), file: file, line: line)
                case (.avoidLight, .delay):
                    XCTAssertGreaterThanOrEqual(item.start, prev.addingTimeInterval(-prevUnc * h - 1), file: file, line: line)
                    XCTAssertLessThanOrEqual(item.end, middle, file: file, line: line)
                case (.avoidLight, .none):
                    let near = C.nearLowPointHours * h + 1
                    XCTAssertTrue(abs(item.start.timeIntervalSince(low)) <= near && abs(item.end.timeIntervalSince(low)) <= near
                                  || abs(item.start.timeIntervalSince(prev)) <= near && abs(item.end.timeIntervalSince(prev)) <= near,
                                  "\(tag): avoid far from the low point", file: file, line: line)
                default: break
                }
            }
            assertTraining(s, d, sleeps: sleeps, tag: tag, file: file, line: line)
        }
    }

    /// Training: at most one window a day, 45 min to 3 h, awake, out of the wind-down and every sleep, off naps,
    /// dark-light blocks and the plane, on the side of the turn that pushes the day's way with the uncertainty
    /// margin; none on days that do not shift, in home-time mode, or once on local time held.
    private func assertTraining(_ s: C.Schedule, _ d: C.PlanDay, sleeps: [C.Item], tag: String, file: StaticString, line: UInt) {
        let train = d.items.filter { $0.kind == .training }
        XCTAssertLessThanOrEqual(train.count, 1, "\(tag): more than one training item", file: file, line: line)
        guard let t = train.first else { return }
        XCTAssertNotEqual(s.mode, .homeTime, "\(tag): training on a short stay", file: file, line: line)
        XCTAssertNotEqual(d.direction, .none, "\(tag): training on a day that does not shift", file: file, line: line)
        if let held = s.onLocalTimeDay { XCTAssertLessThan(d.index, held + 2, "\(tag): training on local time", file: file, line: line) }
        let length = t.end.timeIntervalSince(t.start)
        XCTAssertGreaterThanOrEqual(length, Double(C.trainingMinMinutes) * 60 - 1, "\(tag): training too short", file: file, line: line)
        XCTAssertLessThanOrEqual(length, C.trainingMaxHours * h + 1, "\(tag): training too long", file: file, line: line)
        XCTAssertFalse(t.inFlight, "\(tag): training on the plane", file: file, line: line)
        for z in sleeps {
            XCTAssertFalse(t.start < z.end && z.start.addingTimeInterval(-C.windDownLead) < t.end,
                           "\(tag): training in sleep or wind-down", file: file, line: line)
        }
        let blocked = d.items.filter { [.shortNap, .longNap, .avoidLight, .stayAwake].contains($0.kind) || $0.inFlight }
        for b in blocked where b.start < t.end && t.start < b.end {
            XCTFail("\(tag): training over \(b.kind)", file: file, line: line)
        }
        let prevUnc = d.index == 0 ? C.homeUncertainty : s.days[d.index - 1].uncertainty
        let u = max(prevUnc, d.uncertainty) * h
        let lows = [d.previousTmin, d.tmin.addingTimeInterval(-24 * h)]
        let middle = d.previousTmin.addingTimeInterval(d.tmin.timeIntervalSince(d.previousTmin) / 2)
        switch d.direction {
        case .advance:
            // After the previous low point, with its margin, and before the turn to delay, with the margin.
            XCTAssertGreaterThanOrEqual(t.start, d.previousTmin.addingTimeInterval(max(C.trainingAdvanceFrom, prevUnc) * h - 1), "\(tag): training too early", file: file, line: line)
            XCTAssertLessThanOrEqual(t.end, lows.min()!.addingTimeInterval(C.trainingAdvanceTurn * h - u + 1), "\(tag): training past the turn", file: file, line: line)
            XCTAssertLessThanOrEqual(t.end, middle, "\(tag): advancing training past halfway", file: file, line: line)
        case .delay:
            // After the first delay bout and the turn read late (the paper's table), with the margin.
            XCTAssertGreaterThanOrEqual(t.start, lows.max()!.addingTimeInterval(C.trainingDelayFrom * h - 1), "\(tag): training before the delay bouts", file: file, line: line)
            XCTAssertGreaterThanOrEqual(t.start, lows.max()!.addingTimeInterval(C.trainingDelayTurn * h + u - 1), "\(tag): training before the turn", file: file, line: line)
            XCTAssertLessThanOrEqual(t.end, d.tmin.addingTimeInterval(-(24 - C.trainingDelayTo) * h + 1), "\(tag): training too late", file: file, line: line)
            XCTAssertGreaterThanOrEqual(t.start, middle, "\(tag): delaying training before halfway", file: file, line: line)
        case .none:
            break
        }
    }

    func testTrainingIsPlacedByDirection() {
        var cal = Calendar(identifier: .gregorian)
        for (label, t) in [("7 h east", tokyo), ("6 h west", westSixHours), ("10 h east", fiji)] {
            let s = C.schedule(trip: t, baseline: base)
            let days = s.days.filter { d in d.items.contains { $0.kind == .training } }
            XCTAssertFalse(days.isEmpty, "\(label): no training at all")
            for d in days {
                let item = d.items.first { $0.kind == .training }!
                cal.timeZone = TimeZone(identifier: d.zone)!
                // East: morning to early afternoon on the shifting body clock; west and the long way: the evening.
                let tminHour = cal.component(.hour, from: d.previousTmin)
                let after = item.start.timeIntervalSince(d.previousTmin) / h
                if d.direction == .advance { XCTAssertLessThan(after, C.trainingAdvanceTurn, "\(label) day \(d.index)") }
                else { XCTAssertGreaterThan(after, C.trainingDelayTurn, "\(label) day \(d.index), Tmin \(tminHour)") }
            }
            let shifting = s.days.filter { $0.direction != .none }.count
            print("training \(label): \(days.count) of \(shifting) shifting days")
        }
        // West with an evening take-off and a day at home first: the flight cuts the evening, so the window's early
        // edge shows; it stays past the first delay bout and the late turn (checked in `assertSafe`).
        var evening = trip(to: "America/Santo_Domingo", flight: 11, pre: 1)
        evening.departure = evening.departure.addingTimeInterval(9 * h)
        evening.arrival = evening.departure.addingTimeInterval(11 * h)
        let eveningPlan = C.schedule(trip: evening, baseline: base)
        assertSafe(eveningPlan, "6 h west, evening take-off")
        XCTAssertTrue(eveningPlan.days.contains { d in d.items.contains { $0.kind == .training } })
        // No clock job: a short stay, a 2 h trip once done, and on local time held.
        XCTAssertFalse(C.schedule(trip: shortTokyo, baseline: base).days.contains { d in d.items.contains { $0.kind == .training } })
        XCTAssertFalse(C.schedule(trip: shortTokyo, baseline: base, reports: lived(shortTokyo, nights: 2) { _ in 2 })
            .days.contains { d in d.items.contains { $0.kind == .training } }, "home time pulls back with no training")
        let held = C.schedule(trip: tokyo, baseline: base, reports: lived(tokyo, nights: 10) { $0 >= 7 ? 2 : 0 })
        XCTAssertEqual(held.onLocalTimeDay, 5)
        XCTAssertTrue(held.days[9].direction == .advance)
        XCTAssertFalse(held.days.dropFirst(7).contains { d in d.items.contains { $0.kind == .training } })
        // Training never leads over sleep, staying awake or a light block, but over "light does not matter".
        let order = C.nowOrder
        for k in [C.ItemKind.sleep, .stayAwake, .seekLight, .avoidLight] {
            XCTAssertLessThan(order.firstIndex(of: k)!, order.firstIndex(of: .training)!)
        }
        XCTAssertLessThan(order.firstIndex(of: .training)!, order.firstIndex(of: .anyLight)!)
        // No reminder kind for it.
        XCTAssertFalse(C.reminders(C.schedule(trip: tokyo, baseline: base), now: tokyo.departure.addingTimeInterval(-86_400))
            .contains { r in r.itemID.hasPrefix("training") })
    }

    private var allTrips: [(String, C.Trip)] {
        [("7 h east", tokyo), ("6 h west", westSixHours), ("10 h east", fiji), ("2 h east", dubai),
         ("2-day stay", shortTokyo), ("30 h stop", viaDubai(stopHours: 30)), ("80 h stop", viaDubai(stopHours: 80))]
    }

    // MARK: The clock

    func testAnEarlyWakeOfFourHoursMovesTheClockOnlyUpToTheDailyLimit() {
        // At home both rules move the clock 1 h (the old one: half the error, capped at 2 h).
        let error = -3.9
        XCTAssertEqual(0 + max(-2, min(2, error)) / 2 + 0, -1, accuracy: 0.01)
        XCTAssertEqual(C.nightMove(planned: 0, error: error), -1, accuracy: 0.001)
        // On the way east the planned hour plus the old half-error made 2 h in one night; now the limit holds.
        let oldMove = -1 + max(-2, min(2, error + 1)) / 2
        XCTAssertEqual(oldMove, -2, accuracy: 0.01)
        let reports = lived(tokyo, nights: 3) { $0 == 1 ? -3.9 : 0 }
        let s = C.schedule(trip: tokyo, baseline: base, reports: reports)
        let day1 = s.days[1]
        XCTAssertEqual(day1.settledTmin.timeIntervalSince(day1.previousTmin) / h - 24, -1, accuracy: 0.01)
        XCTAssertEqual(s.days[2].reason, .wokeEarlier)
        // Westward the same wake only slows the delay (1.5 h planned, an hour taken back).
        let west = C.schedule(trip: westSixHours, baseline: base, reports: lived(westSixHours, nights: 2) { $0 == 1 ? -3.9 : 0 })
        XCTAssertEqual(west.days[1].settledTmin.timeIntervalSince(west.days[1].previousTmin) / h - 24, 0.5, accuracy: 0.01)
        assertSafe(s, "early wake east"); assertSafe(west, "early wake west")
    }

    func testANapNeverMovesTheClock() {
        let plain = C.schedule(trip: tokyo, baseline: base, reports: lived(tokyo, nights: 2))
        let window = plain.days[2].items.first { $0.kind == .shortNap }!
        let nap = C.Night(start: window.start, end: window.start.addingTimeInterval(90 * 60))
        let napped = C.schedule(trip: tokyo, baseline: base, reports: lived(tokyo, nights: 2), naps: [nap])
        XCTAssertEqual(plain.days.map(\.tmin), napped.days.map(\.tmin))
        XCTAssertEqual(plain.days.map(\.settledTmin), napped.days.map(\.settledTmin))
        // That day offers no second nap.
        XCTAssertFalse(napped.days[2].items.contains { $0.kind == .shortNap || $0.kind == .longNap })
    }

    func testLateNightsOnAShortStayArePulledBackToHomeTime() {
        let reports = lived(shortTokyo, nights: 2) { _ in 2 }
        let s = C.schedule(trip: shortTokyo, baseline: base, reports: reports)
        // The first late night drifts the clock 1 h later (the most a night counts). The plan then asks for an
        // hour earlier; the second late night cancels that, so the gap stays 1 h and the next day pulls back again.
        XCTAssertEqual(s.days[0].toGo, 1, accuracy: 0.01)
        XCTAssertEqual(s.days[1].direction, .advance)
        XCTAssertEqual(s.days[1].toGo, 1, accuracy: 0.01)
        XCTAssertEqual(s.days[2].direction, .advance)
        XCTAssertEqual(s.days[2].tmin.timeIntervalSince(s.days[1].settledTmin) / h, 23, accuracy: 0.01)
        assertSafe(s, "short stay, late nights")
    }

    func testLateNightsAfterTheShiftClosedKeepTheMeterHonest() {
        // On plan through day 6 (the shift closes), then three nights 2 h late.
        let reports = lived(tokyo, nights: 10) { $0 >= 7 ? 2 : 0 }
        let s = C.schedule(trip: tokyo, baseline: base, reports: reports)
        XCTAssertEqual(s.days[7].toGo, 1, accuracy: 0.01, "the meter shows the drift")
        XCTAssertEqual(s.days[8].toGo, 1, accuracy: 0.01)
        XCTAssertEqual(s.days[9].direction, .advance, "the plan pulls the clock back")
        // On local time was reached and held before the drift; the drift does not move that day.
        XCTAssertEqual(s.onLocalTimeDay, 5)
        let drifted = C.schedule(trip: tokyo, baseline: base, reports: lived(tokyo, nights: 10) { $0 >= 4 ? 2 : 0 })
        XCTAssertNil(drifted.onLocalTimeDay, "late nights from day 4 never reach local time")
        assertSafe(s, "after close"); assertSafe(drifted, "drifted")
    }

    // MARK: Trips

    func testSevenHoursEast() {
        let s = C.schedule(trip: tokyo, baseline: base)
        XCTAssertEqual(s.mode, .shift)
        XCTAssertEqual(s.legs.map(\.direction), [.advance]); XCTAssertEqual(s.legs[0].hours, 7, accuracy: 0.01)
        // One hour a day from the flight day: seven moves, one day to confirm.
        XCTAssertEqual(s.days.count, 8)
        XCTAssertEqual(s.days.map(\.toGo), [6, 5, 4, 3, 2, 1, 0, 0])
        XCTAssertEqual(s.days.map(\.zone), ["Europe/Athens"] + Array(repeating: "Asia/Tokyo", count: 7))
        XCTAssertEqual(s.expectedOnLocalDay, 5)
        // Widest on the flight day, back to the home figure once done.
        XCTAssertEqual(s.days[0].uncertainty, C.travelUncertainty, accuracy: 0.01)
        XCTAssertEqual(s.days.last!.uncertainty, C.homeUncertainty, accuracy: 0.01)
        // Seek light in the morning after the low point, avoid it before bed; the first mornings in Tokyo fall
        // before the low point, so they carry the dim-light guard.
        for d in s.days where d.direction == .advance {
            let seek = d.items.filter { $0.kind == .seekLight }.map { $0.end.timeIntervalSince($0.start) }.reduce(0, +)
            XCTAssertEqual(seek, C.lightHours * h, accuracy: 1, "day \(d.index): a full block from waking")
        }
        XCTAssertNotNil(s.days[1].darkUntil)
        XCTAssertNil(s.days.last!.darkUntil)
        // The last night sits on the Tokyo schedule: up at 07:00.
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertEqual(cal.component(.hour, from: sleepOf(s.days.last!).1), 7)
        assertSafe(s, "7 h east")
    }

    /// The app says "If you wake early, keep it dark until ...": the time must always follow the place's usual wake, and
    /// never run past the planned sleep, where that sentence would be wrong.
    func testTheDarkGuardAlwaysFollowsWaking() {
        var seen = 0
        for t in [tokyo, dubai] {
            var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: t.destZone)!
            for reports in [[], lived(t, nights: 3) { _ in 1 }] {
                for d in C.schedule(trip: t, baseline: base, reports: reports).days {
                    guard let dark = d.darkUntil else { continue }
                    seen += 1
                    let usualWake = cal.startOfDay(for: d.tmin).addingTimeInterval(Double(t.destWakeMinute) * 60)
                    let (bed, wake) = sleepOf(d)
                    XCTAssertGreaterThan(usualWake, bed, "\(t.destZone) day \(d.index)")
                    XCTAssertGreaterThan(dark, usualWake, "\(t.destZone) day \(d.index)")
                    XCTAssertLessThanOrEqual(dark, wake.addingTimeInterval(1), "\(t.destZone) day \(d.index)")
                }
            }
        }
        XCTAssertGreaterThan(seen, 0)
    }

    func testSixHoursWest() {
        let s = C.schedule(trip: westSixHours, baseline: base)
        XCTAssertEqual(s.legs.map(\.direction), [.delay]); XCTAssertEqual(s.legs[0].hours, 6, accuracy: 0.01)
        // 1.5 h a day: four moves, one day to confirm.
        XCTAssertEqual(s.days.map(\.toGo), [4.5, 3, 1.5, 0, 0])
        XCTAssertTrue(s.days[1].items.contains { $0.kind == .seekLight })
        XCTAssertTrue(s.days.allSatisfy { $0.darkUntil == nil })
        assertSafe(s, "6 h west")
    }

    func testTenHoursEastGoesTheLongWayRound() {
        let s = C.schedule(trip: fiji, baseline: base)
        // 10 days at 1 h earlier against 10 days at 1.5 h later: a tie goes later, 14 h.
        XCTAssertEqual(s.legs.map(\.direction), [.delay]); XCTAssertEqual(s.legs[0].hours, 14, accuracy: 0.01)
        XCTAssertEqual(s.days.count, 11)
        assertSafe(s, "10 h east")
    }

    func testTwoHoursEastIsPlannedThoughTheAppDoesNotOfferIt() {
        // Under the 3 h prompt threshold (`TravelZones.minimumHours`): the engine still plans it if asked,
        // two moves of an hour and a day to confirm.
        XCTAssertLessThan(2, TravelZones.minimumHours)
        let s = C.schedule(trip: dubai, baseline: base)
        XCTAssertEqual(s.legs.map(\.direction), [.advance]); XCTAssertEqual(s.legs[0].hours, 2, accuracy: 0.01)
        XCTAssertEqual(s.days.map(\.toGo), [1, 0, 0])
        assertSafe(s, "2 h east")
    }

    func testATwoDayStayKeepsHomeTime() {
        let s = C.schedule(trip: shortTokyo, baseline: base)
        XCTAssertEqual(s.mode, .homeTime)
        XCTAssertNil(s.expectedOnLocalDay)
        XCTAssertTrue(s.days.allSatisfy { $0.direction == .none && $0.toGo == 0 })
        // The clock stays on its home hour: Tmin 02:30 UTC every night.
        for d in s.days { XCTAssertEqual(C.utcHour(d.tmin), base.tminUTC, accuracy: 0.001) }
        // Days run to the flight home and no further.
        XCTAssertLessThanOrEqual(s.days.last!.start, shortTokyo.returnAt!)
        XCTAssertEqual(s.days.count, 4)
        // Advice for alertness: a coffee window and a short nap every day.
        XCTAssertTrue(s.days.allSatisfy { d in d.items.contains { $0.kind == .caffeine } })
        assertSafe(s, "2-day stay")
    }

    func testAShortStopIsPassedThroughAndALongOneIsALeg() {
        let short = C.schedule(trip: viaDubai(stopHours: 30), baseline: base)
        XCTAssertEqual(short.legs.map(\.zone), ["Asia/Tokyo"]); XCTAssertEqual(short.legs[0].hours, 7, accuracy: 0.01)
        XCTAssertEqual(short.days[1].zone, "Asia/Dubai", "the day of the stop is lived in Dubai")
        assertSafe(short, "30 h stop")

        let long = C.schedule(trip: viaDubai(stopHours: 80), baseline: base)
        XCTAssertEqual(long.legs.map(\.zone), ["Asia/Dubai", "Asia/Tokyo"])
        XCTAssertEqual(long.legs.map(\.direction), [.advance, .advance])
        XCTAssertEqual(long.legs[0].hours, 2, accuracy: 0.01)
        XCTAssertEqual(long.legs[1].hours, 5, accuracy: 0.01)
        // The second leg starts on the first day after leaving Dubai (late on day 3).
        XCTAssertEqual(long.legs[1].firstDay, 4)
        assertSafe(long, "80 h stop")
    }

    func testTheWayHomeAfterFiveAndAfterFourteenDays() {
        let out = tokyo
        let reports = lived(out, nights: 8)
        let s = C.schedule(trip: out, baseline: base, reports: reports)
        for (days, expected) in [(5.0, 5.0), (14.0, 7.0)] {
            let at = out.arrival.addingTimeInterval(days * 86_400)
            let leg = C.returnLeg(outbound: out, homeBaseline: base, schedule: s, at: at)
            XCTAssertEqual(leg.trip.destZone, "Europe/Athens")
            XCTAssertEqual(leg.trip.homeward, true)
            let home = C.schedule(trip: leg.trip, baseline: leg.baseline)
            // Back the way it came: later by what the trip out moved.
            XCTAssertEqual(home.legs.map(\.direction), [.delay], "after \(days) days")
            XCTAssertEqual(home.legs[0].hours, expected, accuracy: 0.01, "after \(days) days")
            assertSafe(home, "home after \(days) days")
        }
    }

    // MARK: Re-plan

    func testANightTwoHoursLateMovesTheRestOfThePlanAndRePlanningIsIdempotent() {
        for (label, t) in allTrips {
            let onPlan = lived(t, nights: 2)
            let late = lived(t, nights: 2) { $0 == 1 ? 2 : 0 }
            let a = C.schedule(trip: t, baseline: base, reports: onPlan)
            let b = C.schedule(trip: t, baseline: base, reports: late)
            // Same inputs, same schedule; the days before the night are untouched by it.
            XCTAssertEqual(b, C.schedule(trip: t, baseline: base, reports: late), label)
            // Day 1 as planned (its night is the one read) and day 0 do not depend on that night.
            let prefix = C.schedule(trip: t, baseline: base, reports: Array(late.prefix(1)))
            for x in [a, prefix] {
                XCTAssertEqual(x.days[0], b.days[0], label)
                XCTAssertEqual(x.days[1].tmin, b.days[1].tmin, label)
                XCTAssertEqual(x.days[1].items, b.days[1].items, label)
            }
            XCTAssertEqual(b.days[2].reason, .sleptLater, label)
            if b.days[1].direction == .delay {
                // Already moving later at the daily limit: a later night cannot move it faster.
                XCTAssertEqual(b.days[1].settledTmin, a.days[1].settledTmin, label)
                XCTAssertEqual(b.days[2].tmin, a.days[2].tmin, label)
            } else {
                // The clock is read later, and the rest of the plan follows (later, or longer to catch up).
                XCTAssertGreaterThan(b.days[1].settledTmin, a.days[1].settledTmin, label)
                XCTAssertNotEqual(Array(b.days.dropFirst(2)), Array(a.days.dropFirst(2)), label)
                XCTAssertGreaterThanOrEqual(sleepOf(b.days[2]).0, sleepOf(a.days[2]).0, label)
            }
            assertSafe(b, "\(label), late night")
            assertSafe(C.schedule(trip: t, baseline: base, reports: lived(t, nights: 4) { $0 == 1 ? -3.9 : $0 == 2 ? 4 : 0 }),
                       "\(label), bad nights")
        }
    }

    func testEveryTripKeepsTheSafetyRules() {
        for (label, t) in allTrips {
            assertSafe(C.schedule(trip: t, baseline: base), label)
            assertSafe(C.schedule(trip: t, baseline: base, reports: lived(t, nights: 6) { Double($0 % 3) - 1 }), "\(label), lived")
            // No night read at all, or nights explained by something else: half steps.
            assertSafe(C.schedule(trip: t, baseline: base, reports: [.init(night: nil), .init(night: nil, confounded: true)]), "\(label), no data")
        }
    }

    // MARK: Items

    func testMelatoninOnlyWithTheSwitchAndOnlyWhenAdvancing() {
        XCTAssertFalse(C.schedule(trip: tokyo, baseline: base).days.contains { d in d.items.contains { $0.kind == .melatonin } })
        let on = C.schedule(trip: trip(to: "Asia/Tokyo", flight: 13, melatonin: true), baseline: base)
        let days = on.days.filter { d in d.items.contains { $0.kind == .melatonin } }
        XCTAssertFalse(days.isEmpty)
        XCTAssertTrue(days.allSatisfy { $0.direction == .advance })
        for d in days {
            let m = d.items.first { $0.kind == .melatonin }!
            // 2 to 4 h before melatonin onset, which is 7 h before Tmin.
            XCTAssertGreaterThanOrEqual(m.start, d.tmin.addingTimeInterval(-11 * h - 1))
            XCTAssertLessThanOrEqual(m.end, d.tmin.addingTimeInterval(-9 * h + 1))
        }
        let west = C.schedule(trip: trip(to: "America/Santo_Domingo", flight: 11, melatonin: true), baseline: base)
        XCTAssertFalse(west.days.contains { d in d.items.contains { $0.kind == .melatonin } })
        let short = C.schedule(trip: trip(to: "Asia/Tokyo", flight: 13, stayDays: 2, melatonin: true), baseline: base)
        XCTAssertFalse(short.days.contains { d in d.items.contains { $0.kind == .melatonin } })
    }

    func testCaffeineStopsSixHoursBeforeBedAndALateCupIsFlagged() {
        let s0 = C.schedule(trip: tokyo, baseline: base)
        let day = s0.days[3]
        let bed = sleepOf(day).0
        let coffee = day.items.first { $0.kind == .caffeine }!
        XCTAssertEqual(coffee.end, bed.addingTimeInterval(-6 * h))
        let early = coffee.start.addingTimeInterval(h), late = bed.addingTimeInterval(-2 * h)
        let s = C.schedule(trip: tokyo, baseline: base, caffeine: [early, late])
        XCTAssertEqual(s.days[3].lateCaffeine, [late])
        XCTAssertEqual(s.days.flatMap(\.lateCaffeine), [late])
    }

    func testNapsAreShortOrLongAndTheLongOneOnlyOnTheLandingDayOrAfterAShortNight() {
        let s = C.schedule(trip: tokyo, baseline: base)
        for d in s.days {
            if let n = d.items.first(where: { $0.kind == .shortNap }) { XCTAssertEqual(n.maxMinutes, 30) }
            for n in d.items where n.kind == .longNap { XCTAssertEqual(n.maxMinutes, 60) }
        }
        let longDays = s.days.filter { d in d.items.contains { $0.kind == .longNap } }.map(\.index)
        XCTAssertEqual(longDays, [1], "the flight lands in the night after the flight day: the next day is the landing day")
        // A short night (5 h) earns the next day a longer nap.
        var reports = lived(tokyo, nights: 3)
        let n = reports[2].night!
        reports[2] = .init(night: .init(start: n.start.addingTimeInterval(3 * h), end: n.end, efficiency: 0.9))
        let after = C.schedule(trip: tokyo, baseline: base, reports: reports)
        XCTAssertTrue(after.days[3].items.contains { $0.kind == .longNap })
        // A nap never covers the seek-light block.
        for d in after.days {
            let seek = d.items.filter { $0.kind == .seekLight }
            for nap in d.items where nap.kind == .shortNap || nap.kind == .longNap {
                XCTAssertFalse(seek.contains { $0.start < nap.end && nap.start < $0.end })
            }
        }
    }

    func testOnThePlaneTheFlightIsSplitIntoSleepAndStayAwake() {
        let s = C.schedule(trip: tokyo, baseline: base)
        let flying = s.days.flatMap(\.items).filter(\.inFlight)
        XCTAssertTrue(flying.contains { $0.kind == .stayAwake })
        // Every piece on the plane lies inside the flight, and nothing on the ground does.
        for i in s.days.flatMap(\.items) {
            let inside = i.start >= tokyo.departure && i.end <= tokyo.arrival
            XCTAssertEqual(i.inFlight, inside, "\(i.kind) \(i.start)")
        }
        // The flight is covered: sleep on the plane plus staying awake add up to the whole flight.
        let covered = flying.filter { $0.kind == .sleep || $0.kind == .stayAwake }.map { $0.end.timeIntervalSince($0.start) }.reduce(0, +)
        XCTAssertEqual(covered, tokyo.arrival.timeIntervalSince(tokyo.departure), accuracy: 1)
    }

    func testSeekLightInTheDarkSaysSo() {
        let place = C.Place(latitude: 18.4861, longitude: -69.9312)
        let t = trip(to: "America/Santo_Domingo", flight: 11, destPlace: place)
        let s = C.schedule(trip: t, baseline: base)
        let seek = s.days.flatMap(\.items).filter { $0.kind == .seekLight && !$0.inFlight && $0.start >= t.arrival }
        XCTAssertFalse(seek.isEmpty)
        XCTAssertTrue(seek.allSatisfy { $0.dark != nil && $0.minutesPerHour == C.lightMinutesPerHour })
        for i in seek {
            let mid = i.start.timeIntervalSince1970 + i.end.timeIntervalSince(i.start) / 2
            XCTAssertEqual(i.dark, !SolarPosition.isDaylight(utc: mid, latitude: place.latitude, longitude: place.longitude))
        }
        // Moving later, the light sits in the evening: in December the sun sets in Santo Domingo about 17:50, so
        // part of each block is indoors.
        XCTAssertTrue(seek.contains { $0.dark == true })
        XCTAssertTrue(seek.contains { $0.dark == false })
        // Without a place the data says nothing about daylight.
        XCTAssertTrue(C.schedule(trip: tokyo, baseline: base).days.flatMap(\.items).allSatisfy { $0.dark == nil })
    }

    func testAvoidLightSaysWhetherTheSunIsUp() {
        let place = C.Place(latitude: 35.68, longitude: 139.69)
        let t = trip(to: "Asia/Tokyo", flight: 13, destPlace: place)
        let avoid = C.schedule(trip: t, baseline: base).days.flatMap(\.items)
            .filter { $0.kind == .avoidLight && !$0.inFlight && $0.start >= t.arrival }
        XCTAssertFalse(avoid.isEmpty)
        for i in avoid {
            let sunUp = C.daylight(i.start, i.end, place).contains { $0.2 }
            XCTAssertEqual(i.dark, !sunUp)
        }
        // Moving earlier, the dark block sits late at night in Tokyo: no sunglasses then.
        XCTAssertTrue(avoid.contains { $0.dark == true })
        // Without a place nothing is said.
        XCTAssertTrue(C.schedule(trip: tokyo, baseline: base).days.flatMap(\.items).filter { $0.kind == .avoidLight }.allSatisfy { $0.dark == nil })
    }

    func testEveryAwakeMinuteHasOneLightLevel() {
        for (label, t) in allTrips {
            for d in C.schedule(trip: t, baseline: base).days {
                let light = d.items.filter { [.seekLight, .anyLight, .avoidLight].contains($0.kind) }.sorted { $0.start < $1.start }
                for (a, b) in zip(light, light.dropFirst()) { XCTAssertEqual(a.end, b.start, "\(label) day \(d.index)") }
            }
        }
    }

    // MARK: Reminders

    func testRemindersRespectTheThrottleAndQuietHours() {
        let quiet = C.QuietHours(startMinute: 22 * 60, endMinute: 7 * 60)
        for (label, t) in allTrips {
            let s = C.schedule(trip: t, baseline: base)
            let now = t.departure.addingTimeInterval(-3 * 86_400)
            let r = C.reminders(s, now: now, quiet: quiet)
            XCTAssertFalse(r.isEmpty, label)
            XCTAssertEqual(r.map(\.fire), r.map(\.fire).sorted(), label)
            XCTAssertTrue(r.allSatisfy { $0.fire > now }, label)
            for (a, b) in zip(r, r.dropFirst()) { XCTAssertGreaterThanOrEqual(b.fire.timeIntervalSince(a.fire), C.reminderGap, label) }
            for day in Set(r.map(\.day)) { XCTAssertLessThanOrEqual(r.filter { $0.day == day }.count, C.maxRemindersPerDay, label) }
            let sleeps = s.days.flatMap(\.items).filter { $0.kind == .sleep }
            for x in r {
                var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: s.days[x.day].zone)!
                let hour = cal.component(.hour, from: x.fire)
                XCTAssertTrue(hour >= 7 && hour < 22, "\(label): \(x.kind) at \(hour):00")
                XCTAssertFalse(sleeps.contains { $0.start < x.fire && x.fire < $0.end }, "\(label): reminder in sleep")
            }
        }
        // Without quiet hours a reminder can be early, but never before now and never in sleep.
        let s = C.schedule(trip: tokyo, baseline: base)
        let later = C.reminders(s, now: s.days[3].start)
        XCTAssertTrue(later.allSatisfy { $0.fire > s.days[3].start && $0.day >= 2 })
        XCTAssertEqual(C.reminders(s, now: tokyo.departure.addingTimeInterval(-86_400)).first?.kind, .planStart)
    }

    // MARK: The day lived

    func testTheDayLivedRunsFromWakeToTheEndOfItsSleep() {
        let s = C.schedule(trip: tokyo, baseline: base)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        // Day 1 (the landing day) goes to bed at 04:00 Tokyo time, after midnight.
        let (bed, wake) = sleepOf(s.days[1])
        XCTAssertEqual(cal.component(.hour, from: bed), 4)
        let oneAM = bed.addingTimeInterval(-3 * h)
        XCTAssertGreaterThan(oneAM, s.days[2].start, "01:00 is already the next calendar day")
        XCTAssertEqual(C.livingDay(s, at: oneAM), 1, "01:00 before a 04:00 bed")
        XCTAssertEqual(C.current(s, at: oneAM)?.day.index, 1)
        XCTAssertEqual(C.livingDay(s, at: bed.addingTimeInterval(h)), 1, "asleep")
        XCTAssertEqual(C.livingDay(s, at: wake.addingTimeInterval(-60)), 1, "the last minute of sleep")
        XCTAssertEqual(C.livingDay(s, at: wake.addingTimeInterval(60)), 2, "just after waking")
        XCTAssertEqual(C.livingDay(s, at: tokyo.departure.addingTimeInterval(2 * h)), 0, "on the plane")
        XCTAssertEqual(C.livingDay(s, at: s.days[0].start.addingTimeInterval(-3 * 86_400)), 0, "before the plan")
        XCTAssertNil(C.livingDay(s, at: sleepOf(s.days.last!).1.addingTimeInterval(60)), "after the last sleep")
        // The meter counts the nights slept by the day lived: at 01:00 and asleep, tonight's night is not counted yet.
        XCTAssertEqual(C.meter(s, at: oneAM)?.toGo, s.days[0].toGo)
        XCTAssertEqual(C.meter(s, at: oneAM)?.toGo, 6)
        XCTAssertEqual(C.meter(s, at: bed.addingTimeInterval(h))?.toGo, 6)
        XCTAssertEqual(C.meter(s, at: wake.addingTimeInterval(60))?.toGo, 5)
        XCTAssertEqual(C.meter(s, at: tokyo.departure.addingTimeInterval(2 * h))?.toGo, 7)
        XCTAssertEqual(C.meter(s, at: s.days[0].start.addingTimeInterval(-3 * 86_400))?.toGo, 7)
        XCTAssertEqual(C.meter(s, at: sleepOf(s.days.last!).1.addingTimeInterval(60))?.toGo, 0)
        // The item the now line names is always one of the day lived's items.
        for (label, t) in allTrips {
            let s = C.schedule(trip: t, baseline: base)
            var at = s.days[0].start
            while let i = C.livingDay(s, at: at) {
                if let c = C.current(s, at: at) {
                    XCTAssertEqual(c.day.index, i, "\(label) at \(at)")
                    XCTAssertTrue(s.days[i].items.contains(c.item), "\(label) at \(at)")
                }
                at = at.addingTimeInterval(30 * 60)
            }
        }
    }

    func testTheDayStripSpansTheDayLivedOnWholeHours() {
        func hours(_ d: C.PlanDay) -> (Int, Int, Int, Double) {
            var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: d.zone)!
            let span = C.stripSpan(d)
            for t in [span.start, span.middle, span.end] { XCTAssertEqual(cal.component(.minute, from: t), 0) }
            XCTAssertLessThanOrEqual(span.start, d.items.map(\.start).min()!)
            XCTAssertGreaterThanOrEqual(span.end, sleepOf(d).1)
            XCTAssertEqual(span.middle.timeIntervalSince(span.start), span.end.timeIntervalSince(span.middle))
            return (cal.component(.hour, from: span.start), cal.component(.hour, from: span.middle), cal.component(.hour, from: span.end),
                    span.end.timeIntervalSince(span.start) / h)
        }
        let s = C.schedule(trip: tokyo, baseline: base)
        // A normal day: the last, up 07:00 to bed 23:00, sleep to 07:00.
        let last = hours(s.days.last!)
        XCTAssertEqual(last.0, 7); XCTAssertEqual(last.1, 19); XCTAssertEqual(last.2, 7); XCTAssertEqual(last.3, 24)
        // The landing day: up at 13:00 Tokyo time (the body still on Athens), its sleep 04:00 to 12:00, so the strip
        // holds the night and ends after noon the next day: 23 hours made even, 13:00 to 13:00, the middle at 01:00.
        let landing = hours(s.days[1])
        XCTAssertEqual(landing.0, 13); XCTAssertEqual(landing.1, 1); XCTAssertEqual(landing.2, 13); XCTAssertEqual(landing.3, 24)
        XCTAssertTrue(s.days[1].items.allSatisfy { $0.end <= C.stripSpan(s.days[1]).end })
        // The flight day: the plane is on it.
        let flight = C.stripSpan(s.days[0])
        XCTAssertTrue(flight.start <= tokyo.departure && tokyo.departure < flight.end)
        _ = hours(s.days[0])
        // A day before the plan starts (a day at home first): its own wake to its own sleep's end.
        var early = tokyo; early.preDays = 2
        let e = C.schedule(trip: early, baseline: base)
        _ = hours(e.days[0])
        XCTAssertLessThan(C.stripSpan(e.days[0]).start, early.departure)
        // Long way round: sleep after noon the next day; every day's ends stay whole hours.
        for d in C.schedule(trip: fiji, baseline: base).days { _ = hours(d) }
    }

    // MARK: Storage and edges

    func testATripStoredBeforeTheNewFieldsStillLoads() throws {
        let old = #"{"homeZone":"Europe/Athens","destZone":"Asia/Tokyo","destName":"Tokyo","departure":0,"arrival":46800,"destBedMinute":1380,"destWakeMinute":420,"pace":"balanced","preDays":0,"extraDays":0}"#
        let t = try JSONDecoder().decode(C.Trip.self, from: Data(old.utf8))
        XCTAssertNil(t.destPlace); XCTAssertNil(t.stops); XCTAssertNil(t.melatonin); XCTAssertNil(t.returnAt)
        let feedback = C.TripFeedback(felt: 2, followed: 4, answered: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(try JSONDecoder().decode(C.TripFeedback.self, from: JSONEncoder().encode(feedback)), feedback)
    }

    func testThePhonesOwnTimeZoneChangesNothing() {
        let before = C.schedule(trip: tokyo, baseline: base, reports: lived(tokyo, nights: 3))
        let saved = NSTimeZone.default
        defer { NSTimeZone.default = saved }
        NSTimeZone.default = TimeZone(identifier: "America/Los_Angeles")!
        XCTAssertEqual(C.schedule(trip: tokyo, baseline: base, reports: lived(tokyo, nights: 3)), before)
    }

    func testOnLocalTimeAfterTwoMeasuredNightsWithinAnHour() {
        let s = C.schedule(trip: tokyo, baseline: base, reports: lived(tokyo, nights: 8))
        XCTAssertEqual(s.onLocalTimeDay, 5)
        XCTAssertNil(C.schedule(trip: tokyo, baseline: base, reports: lived(tokyo, nights: 5)).onLocalTimeDay)
    }
}
