import XCTest
import WhoopStore
import StrandImport
import StrandAnalytics
@testable import NOOP_Staging

/// The Fitbit merge: what the Google Health link adds to the Fitbit's days, and how a night is named.
@MainActor
final class FitbitMergeTests: XCTestCase {
    private func row(_ day: String, restingHr: Int? = nil, hrv: Double? = nil, sleep: Double? = nil) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: sleep, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                    disturbances: nil, restingHr: restingHr, avgHrv: hrv, recovery: nil, strain: nil, exerciseCount: nil)
    }

    func testGoogleAddsHRVAndSkinTemperatureAndFillsOnlyAMissingRestingHR() throws {
        let stored = [row("2026-11-24", restingHr: 70, sleep: 400), row("2026-11-23", sleep: 380)]
        let google = [
            "2026-11-24": GoogleHealthDay(hrvMs: 38, restingHr: 68, nightlySkinC: 33.4, baselineSkinC: 33.1),
            "2026-11-23": GoogleHealthDay(hrvMs: 41, restingHr: 66),
            "2026-11-22": GoogleHealthDay(),
        ]
        let merged = GoogleHealthLink.merged(google, into: stored)
        XCTAssertEqual(merged.map(\.day), ["2026-11-23", "2026-11-24"], "a day with nothing adds no row")
        let today = try XCTUnwrap(merged.last)
        XCTAssertEqual(today.avgHrv, 38)
        XCTAssertEqual(today.restingHr, 70, "Apple Health's resting HR stays")
        XCTAssertEqual(today.totalSleepMin, 400, "the night from Apple Health stays")
        XCTAssertEqual(today.skinTempC, 33.4)
        XCTAssertEqual(try XCTUnwrap(today.skinTempDevC), 0.3, accuracy: 0.0001)
        XCTAssertEqual(merged.first?.restingHr, 66, "Google fills a day Apple Health has no resting HR for")
    }

    /// Google's SpO₂ and breathing are kept on the Fitbit's days, so they can fill the strap's gaps.
    func testGoogleSpO2AndBreathingAreKept() throws {
        var g = GoogleHealthDay()
        g.spo2Pct = 95.4
        g.respRateBpm = 14.2
        let merged = GoogleHealthLink.merged(["2026-12-05": g], into: [])
        let day = try XCTUnwrap(merged.first)
        XCTAssertEqual(day.spo2Pct, 95.4)
        XCTAssertEqual(day.respRateBpm, 14.2)
    }

    func testAnIOSClientRedirectsToItsReversedID() {
        XCTAssertEqual(GoogleHealthLink.redirectScheme(clientId: "123-abc.apps.googleusercontent.com"),
                       "com.googleusercontent.apps.123-abc")
    }

    func testANightFromAnotherDeviceIsNamed() {
        XCTAssertEqual(Repository.nightSourceName("xiaomi-band"), "Mi Band")
        XCTAssertNil(Repository.nightSourceName("my-whoop-noop"))
        XCTAssertEqual(Repository.stamped([CachedSleepSession(startTs: 1, endTs: 2, efficiency: nil, restingHr: nil,
                                                              avgHrv: nil, stagesJSON: nil)],
                                          deviceId: "fitbit-health").first?.deviceId, "fitbit-health")
    }

    func testTheStrapItsImportsAndComputedRowsAreOneDevice() {
        XCTAssertEqual(Repository.deviceGroup("my-whoop"), Repository.deviceGroup("whoop-4A0B-noop"))
        XCTAssertEqual(Repository.deviceGroup(Repository.fitbitHealthSource), SourceOrder.fitbit)
        XCTAssertEqual(Repository.deviceGroup("fitbit-import"), SourceOrder.fitbit, "a Fitbit's export is the same device")
        XCTAssertEqual(Repository.deviceGroup("apple-health"), "apple-health")
        XCTAssertEqual(Repository.strapKey("resting_hr"), "rhr")
    }

    // MARK: - One matched line

    private func nights(_ values: [Double], from day: Int = 1) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: values.enumerated().map { (String(format: "2026-10-%02d", day + $0.offset), $0.element) })
    }

    func testHRVIsMatchedByTheMedianRatioOfSharedNights() throws {
        let fitbit = nights((0..<20).map { 25 + Double($0 % 5) })
        let whoop = fitbit.mapValues { $0 * 1.24 }
        let match = try XCTUnwrap(DeviceMatch.fit(main: whoop, other: fitbit, kind: .ratio))
        XCTAssertEqual(match.factor, 1.24, accuracy: 0.0001)
        XCTAssertEqual(match.sharedNights, 20)
        XCTAssertEqual(match.apply(26), 32.24, accuracy: 0.0001)
    }

    func testRestingHRIsMatchedByTheMedianDifference() throws {
        let fitbit = nights((0..<16).map { 70 + Double($0 % 3) })
        var whoop = fitbit.mapValues { $0 - 12 }
        whoop["2026-10-05"] = 90   // one odd night does not move a median
        let match = try XCTUnwrap(DeviceMatch.fit(main: whoop, other: fitbit, kind: .offset))
        XCTAssertEqual(match.factor, -12)
        XCTAssertEqual(match.apply(71), 59)
    }

    func testTooFewSharedNightsLeaveTheOtherDeviceUnmatched() {
        let fitbit = nights((0..<13).map { _ in 26 })
        XCTAssertNil(DeviceMatch.fit(main: fitbit.mapValues { $0 * 1.2 }, other: fitbit, kind: .ratio))
        XCTAssertNil(DeviceMatch.fit(main: nights([30, 31], from: 1), other: nights([25, 26], from: 10), kind: .ratio),
                     "nights that do not overlap teach nothing")
    }

    func testOnlyTheNewestSharedNightsCount() throws {
        var fitbit = nights((0..<20).map { _ in 25 }, from: 1)
        var whoop = fitbit.mapValues { $0 * 2 }
        for day in 1...28 { fitbit[String(format: "2026-11-%02d", day)] = 25; whoop[String(format: "2026-11-%02d", day)] = 30 }
        for day in 1...30 { fitbit[String(format: "2026-12-%02d", day)] = 25; whoop[String(format: "2026-12-%02d", day)] = 30 }
        let match = try XCTUnwrap(DeviceMatch.fit(main: whoop, other: fitbit, kind: .ratio))
        XCTAssertEqual(match.sharedNights, DeviceMatch.window)
        XCTAssertEqual(match.factor, 1.2, accuracy: 0.0001, "October's old ratio fell out of the window")
    }

    /// Today's merged days show a Fitbit-only night on the strap's scale; a night the strap holds is untouched.
    func testAFitbitOnlyNightIsShownOnTheStrapsScale() throws {
        let days = (1...20).map { String(format: "2026-10-%02d", $0) }
        let strap = days.map { row($0, restingHr: 58, hrv: 40, sleep: 420) }
        var fitbit = days.map { row($0, restingHr: 70, hrv: 32, sleep: 410) }
        fitbit.append(row("2026-10-21", restingHr: 72, hrv: 30, sleep: 400))
        let merged = Repository.mergeXiaomi(into: strap, Repository.matched(fitbit, to: strap))
        let fitbitNight = try XCTUnwrap(merged.first { $0.day == "2026-10-21" })
        XCTAssertEqual(try XCTUnwrap(fitbitNight.avgHrv), 37.5, accuracy: 0.0001, "30 × 40/32")
        XCTAssertEqual(fitbitNight.restingHr, 60, "72 − 12")
        XCTAssertEqual(merged.first { $0.day == "2026-10-05" }?.avgHrv, 40, "the strap's own night stays")
        XCTAssertEqual(Repository.matched(Array(fitbit.prefix(5)), to: Array(strap.prefix(5))).map(\.avgHrv),
                       Array(fitbit.prefix(5)).map(\.avgHrv), "too few shared nights: as measured")
    }

    func testOnlyHRVAndRestingHRAreMatched() {
        XCTAssertEqual(DeviceMatch.kind(forKey: "hrv"), .ratio)
        XCTAssertEqual(DeviceMatch.kind(forKey: "rhr"), .offset)
        XCTAssertNil(DeviceMatch.kind(forKey: "sleep_total_min"))
    }


    // MARK: - Sources order

    func testTheOrderKeepsKnownDevicesAndAppleHealthLast() {
        let order = SourceOrder.normalized(["apple-health", "fitbit-health", "nonsense", "fitbit-health"])
        XCTAssertEqual(order.first, SourceOrder.fitbit, "a saved Fitbit source keeps the Fitbit there")
        XCTAssertEqual(order.last, "apple-health")
        XCTAssertFalse(order.contains("nonsense"))
        XCTAssertEqual(Set(order), Set(SourceOrder.defaultOrder))
    }

    func testDroppingADeviceMovesItUpOrDown() {
        let order = SourceOrder.normalized(["strap", SourceOrder.fitbit])
        XCTAssertEqual(Array(NoopSourcesPanel.moving(SourceOrder.fitbit, onto: "strap", in: order).prefix(2)), [SourceOrder.fitbit, "strap"])
        XCTAssertEqual(Array(NoopSourcesPanel.moving("strap", onto: SourceOrder.fitbit, in: order).prefix(2)), [SourceOrder.fitbit, "strap"])
        XCTAssertEqual(NoopSourcesPanel.moving("strap", onto: "strap", in: order), order)
    }

    func testTheDefaultOrderKeepsTheStrapsNightAndCharge() throws {
        let strap = [row("2026-11-24", restingHr: 58, hrv: 40, sleep: 420).with(recovery: 70, skinTempDevC: nil, skinTempC: nil)]
        let fitbit = [row("2026-11-24", restingHr: 70, hrv: 32, sleep: 400).with(recovery: 55, skinTempDevC: nil, skinTempC: nil)]
        let day = try XCTUnwrap(Repository.mergeBySourceOrder(strap: strap, imports: [(SourceOrder.fitbit, fitbit)],
                                                              nights: SourceOrder.defaultOrder, spo2: SourceOrder.defaultOrder,
                                                              breathing: SourceOrder.defaultOrder).first)
        XCTAssertEqual(day.totalSleepMin, 420)
        XCTAssertEqual(day.recovery, 70)
    }

    func testFitbitFirstForNightsBringsItsNightAndItsOwnCharge() throws {
        let strap = [row("2026-11-24", restingHr: 58, hrv: 40, sleep: 420).with(recovery: 70, skinTempDevC: nil, skinTempC: nil)
                        .with(strain: 44)]
        let fitbit = [row("2026-11-24", restingHr: 70, hrv: 32, sleep: 400).with(recovery: 55, skinTempDevC: nil, skinTempC: nil)]
        let fitbitFirst = SourceOrder.normalized([SourceOrder.fitbit, "strap"])
        let day = try XCTUnwrap(Repository.mergeBySourceOrder(strap: strap, imports: [(SourceOrder.fitbit, fitbit)],
                                                              nights: fitbitFirst, spo2: fitbitFirst, breathing: fitbitFirst).first)
        XCTAssertEqual(day.totalSleepMin, 400, "the Fitbit's night")
        XCTAssertEqual(day.restingHr, 70)
        XCTAssertEqual(day.recovery, 55, "the Charge scored from that night, never the strap's")
        XCTAssertEqual(day.strain, 44, "the day's Effort stays the strap's")
    }

    func testSpO2FollowsItsOwnOrder() throws {
        let strap = [DailyMetric(day: "2026-11-24", totalSleepMin: 420, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                                 disturbances: nil, restingHr: 58, avgHrv: 40, recovery: nil, strain: nil, exerciseCount: nil,
                                 spo2Pct: 97)]
        let fitbit = [DailyMetric(day: "2026-11-24", totalSleepMin: 400, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                                  disturbances: nil, restingHr: 70, avgHrv: 32, recovery: nil, strain: nil, exerciseCount: nil,
                                  spo2Pct: 95)]
        let merge = { (spo2: [String]) in
            Repository.mergeBySourceOrder(strap: strap, imports: [(SourceOrder.fitbit, fitbit)], nights: SourceOrder.defaultOrder,
                                          spo2: spo2, breathing: SourceOrder.defaultOrder).first?.spo2Pct
        }
        XCTAssertEqual(merge(SourceOrder.defaultOrder), 97)
        XCTAssertEqual(merge(SourceOrder.normalized([SourceOrder.fitbit])), 95)
    }

    func testEachNightIsShownFromTheFirstDeviceThatRecordedIt() {
        func night(_ end: Int) -> CachedSleepSession {
            CachedSleepSession(startTs: end - 25_000, endTs: end, efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil)
        }
        let both = 1_795_996_800 + 30_000, fitbitOnly = both + 86_400
        let strap = [night(both)], fitbit = [night(both + 60), night(fitbitOnly)]
        let byDefault = Repository.nightOwners(strap: strap, history: [(SourceOrder.fitbit, fitbit)], order: SourceOrder.defaultOrder)
        XCTAssertEqual(byDefault[Repository.wakeDay(night(both))], "strap")
        XCTAssertEqual(byDefault[Repository.wakeDay(night(fitbitOnly))], SourceOrder.fitbit)
        let fitbitFirst = Repository.nightOwners(strap: strap, history: [(SourceOrder.fitbit, fitbit)],
                                                 order: SourceOrder.normalized([SourceOrder.fitbit]))
        XCTAssertEqual(fitbitFirst[Repository.wakeDay(night(both))], SourceOrder.fitbit)
    }

    func testTrendsReadANightMeasureInTheSourcesOrder() {
        let cs = Repository.sourceCandidates(forKey: "hrv", preferredSource: "my-whoop", actualWhoopSource: "my-whoop",
                                             order: SourceOrder.normalized([SourceOrder.fitbit, "strap"]))
        XCTAssertEqual(cs.first?.source, "fitbit-health")
        XCTAssertEqual(cs.last?.source, "apple-health")
        XCTAssertEqual(SourceOrder.measure(forKey: "resting_hr"), .nights)
        XCTAssertEqual(SourceOrder.measure(forKey: "recovery"), .nights)
        XCTAssertEqual(SourceOrder.measure(forKey: "spo2"), .spo2)
        XCTAssertNil(SourceOrder.measure(forKey: "steps"))
    }

    /// Each day of a Sources measure belongs to the first device in that measure's order that recorded it.
    func testEachDayOfAMeasureBelongsToTheFirstDeviceThatRecordedIt() {
        let strap = [row("2026-11-23", hrv: 40, sleep: 420), row("2026-11-24", hrv: 41, sleep: 430)]
        let fitbit = [row("2026-11-24", hrv: 32, sleep: 400), row("2026-11-25", hrv: 33, sleep: 410)]
        let owners = { (nights: [String]) in
            Repository.measureOwners(strap: strap, imports: [(SourceOrder.fitbit, fitbit)], nights: nights,
                                     spo2: SourceOrder.defaultOrder, breathing: SourceOrder.defaultOrder)[.nights] ?? [:]
        }
        XCTAssertEqual(owners(SourceOrder.defaultOrder),
                       ["2026-11-23": "strap", "2026-11-24": "strap", "2026-11-25": SourceOrder.fitbit])
        XCTAssertEqual(owners(SourceOrder.normalized([SourceOrder.fitbit, "strap"]))["2026-11-24"], SourceOrder.fitbit)
    }

    /// The bug from the 24 Nov audit: with the Fitbit first for Nights, the strap's stored Rest must not sit beside the
    /// Fitbit's night. Its stored series skip exactly the days another device owns, and only for Sources measures.
    func testTheStrapsStoredSeriesSkipTheDaysAnotherDeviceOwns() {
        let owners: [SourceOrder.Measure: [String: String]] = [
            .nights: ["2026-11-23": "strap", "2026-11-24": SourceOrder.fitbit],
            .spo2: ["2026-11-23": SourceOrder.fitbit],
        ]
        XCTAssertEqual(Repository.daysOwnedElsewhere(key: "sleep_performance", owners: owners), ["2026-11-24"])
        XCTAssertEqual(Repository.daysOwnedElsewhere(key: "recovery", owners: owners), ["2026-11-24"])
        XCTAssertEqual(Repository.daysOwnedElsewhere(key: "spo2", owners: owners), ["2026-11-23"])
        XCTAssertEqual(Repository.daysOwnedElsewhere(key: "steps", owners: owners), [], "steps are not in the order")
    }

    func testTheMergeTakesTheSameOwnersItWouldWorkOut() {
        let strap = [row("2026-11-24", restingHr: 58, hrv: 40, sleep: 420)]
        let fitbit = [row("2026-11-24", restingHr: 70, hrv: 32, sleep: 400), row("2026-11-25", restingHr: 69, hrv: 33, sleep: 405)]
        let order = SourceOrder.normalized([SourceOrder.fitbit, "strap"])
        let owners = Repository.measureOwners(strap: strap, imports: [(SourceOrder.fitbit, fitbit)],
                                              nights: order, spo2: order, breathing: order)
        XCTAssertEqual(Repository.mergeBySourceOrder(strap: strap, imports: [(SourceOrder.fitbit, fitbit)],
                                                     nights: order, spo2: order, breathing: order, owners: owners),
                       Repository.mergeBySourceOrder(strap: strap, imports: [(SourceOrder.fitbit, fitbit)],
                                                     nights: order, spo2: order, breathing: order))
    }

    /// With another wearable, a day the strap missed takes its count before the phone's; the texts say so.
    func testTheStepsTextsNameTheOtherWearable() {
        for choice in StepsSource.allCases {
            XCTAssertEqual(choice.detail(other: nil), choice.detail, "no other wearable: the texts stay as they were")
            XCTAssertTrue(choice.detail(other: "Fitbit Air").contains("Fitbit Air"))
        }
        let history = Repository.sourceCandidates(forKey: "steps", preferredSource: "my-whoop", actualWhoopSource: "my-whoop",
                                                  stepsSource: .automatic).map(\.source)
        XCTAssertLessThan(try XCTUnwrap(history.firstIndex(of: "fitbit-health")), try XCTUnwrap(history.firstIndex(of: "apple-health")),
                          "the steps history asks the Fitbit before the phone, as Today does")
    }

    /// Someone without a strap sees no strap row on Sources; a strap's days bring it back.
    func testTheSourcesPageListsAStrapOnlyWhenThereIsOne() async throws {
        let repo = Repository(deviceId: "test-sources-\(UUID().uuidString)")
        let store = try await WhoopStore.inMemory()
        repo.setStoreForTesting(store)
        let nothing = await repo.devicesWithData()
        XCTAssertEqual(nothing, [])
        _ = try await store.upsertDailyMetrics([row("2026-11-24", hrv: 32, sleep: 400)], deviceId: "fitbit-health")
        let fitbitOnly = await repo.devicesWithData()
        XCTAssertEqual(fitbitOnly, [SourceOrder.fitbit], "a Fitbit alone, no strap row")
        _ = try await store.upsertDailyMetrics([row("2026-11-24", hrv: 40, sleep: 420)], deviceId: "my-whoop")
        let both = await repo.devicesWithData()
        XCTAssertEqual(both, ["strap", SourceOrder.fitbit])
    }

    /// The 24 Nov audit bug end to end: on a night both devices recorded, the Rest the Sleep page and the widget read
    /// (`exploreSeries`) is the strap's stored one while the strap is first for Nights, and the Fitbit night's own
    /// once the Fitbit is first, never the strap's beside the Fitbit's night. Both nights are whole (400 and 420
    /// minutes), so the order alone decides.
    func testRestFollowsTheNightsDeviceOnANightBothRecorded() async throws {
        let store = try await WhoopStore.inMemory()
        let day = Repository.localDayKey(Date().addingTimeInterval(-2 * 86_400))
        let strapNight = DailyMetric(day: day, totalSleepMin: 420, efficiency: 0.92, deepMin: 80, remMin: 90, lightMin: 250,
                                     disturbances: nil, restingHr: 55, avgHrv: 60, recovery: 70, strain: nil, exerciseCount: nil)
        let fitbitNight = DailyMetric(day: day, totalSleepMin: 400, efficiency: 0.7, deepMin: 30, remMin: 40, lightMin: 330,
                                      disturbances: nil, restingHr: 66, avgHrv: 45, recovery: 40, strain: nil, exerciseCount: nil)
        _ = try await store.upsertDailyMetrics([strapNight], deviceId: "my-whoop")
        _ = try await store.upsertMetricSeries([MetricPoint(day: day, key: "sleep_performance", value: 91.9)], deviceId: "my-whoop")
        _ = try await store.upsertDailyMetrics([fitbitNight], deviceId: "fitbit-health")
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        let storedOrders = ["noop.sources.order", "noop.sources.order.nights"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (key, value) in storedOrders { UserDefaults.standard.set(value, forKey: key) } }
        UserDefaults.standard.removeObject(forKey: "noop.sources.order")
        SourceOrder.setOverride(nil, for: .nights)

        await repo.refresh()
        let strapFirst = await repo.exploreSeries(key: "sleep_performance", source: "my-whoop")
        XCTAssertEqual(strapFirst.first { $0.day == day }?.value, 91.9, "the strap's night keeps its stored Rest")

        SourceOrder.setOverride(SourceOrder.normalized([SourceOrder.fitbit, "strap"]), for: .nights)
        await repo.refresh()
        let fitbitFirst = await repo.exploreSeries(key: "sleep_performance", source: "my-whoop")
        let fitbitRest = try XCTUnwrap(AnalyticsEngine.Rest.shownComposite(daily: fitbitNight))
        XCTAssertEqual(fitbitFirst.first { $0.day == day }?.value, fitbitRest, "the Fitbit night's own Rest")
        XCTAssertLessThan(fitbitRest, 91.9)
    }

    /// A night counts only when it is complete: the strap's night that stopped at 3 am passes the night
    /// and its SpO₂ to the Fitbit's whole night. Breathing, which the Fitbit did not record, stays with the strap.
    func testAPartialNightFallsToTheNextDevice() {
        let strap = row("2026-11-26", hrv: 40, sleep: 220).with(spo2Pct: 95, respRateBpm: 15)
        let fitbit = row("2026-11-26", hrv: 33, sleep: 430).with(spo2Pct: 96, respRateBpm: nil)
        let owners = Repository.measureOwners(strap: [strap], imports: [(SourceOrder.fitbit, [fitbit])],
                                              nights: SourceOrder.defaultOrder, spo2: SourceOrder.defaultOrder,
                                              breathing: SourceOrder.defaultOrder)
        XCTAssertEqual(owners[.nights]?["2026-11-26"], SourceOrder.fitbit)
        XCTAssertEqual(owners[.spo2]?["2026-11-26"], SourceOrder.fitbit)
        XCTAssertEqual(owners[.breathing]?["2026-11-26"], "strap")
    }

    /// Two devices that both recorded the whole night differ by up to a fifth (0.83 to 1.20 on 25 shared nights).
    /// Such a night stays with the first device in the order.
    func testAWholeNightKeepsItsDevice() {
        for strapMin in [349.0, 504.0] {
            let owners = Repository.measureOwners(strap: [row("2026-11-26", hrv: 40, sleep: strapMin)],
                                                  imports: [(SourceOrder.fitbit, [row("2026-11-26", hrv: 33, sleep: 420)])],
                                                  nights: SourceOrder.defaultOrder, spo2: SourceOrder.defaultOrder,
                                                  breathing: SourceOrder.defaultOrder)
            XCTAssertEqual(owners[.nights]?["2026-11-26"], "strap", "\(strapMin) min against 420")
        }
    }

    /// The Sleep page shows the device Today takes the night from, and falls back to the order when that device has no
    /// night ending that day.
    func testTheSleepPageShowsTheNightTodayShows() throws {
        let wake = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 7)))
        let end = Int(wake.timeIntervalSince1970)
        let strapNight = CachedSleepSession(startTs: end - 8 * 3600, endTs: end - 4 * 3600, efficiency: 0.92,
                                            restingHr: nil, avgHrv: nil, stagesJSON: nil)
        let fitbitNight = CachedSleepSession(startTs: end - 8 * 3600, endTs: end, efficiency: 0.9,
                                             restingHr: nil, avgHrv: nil, stagesJSON: nil)
        let day = Repository.wakeDay(fitbitNight)
        let key = Repository.localDayKey(day)
        let both: [(String, [CachedSleepSession])] = [(SourceOrder.fitbit, [fitbitNight])]
        XCTAssertEqual(Repository.nightOwners(strap: [strapNight], history: both, order: SourceOrder.defaultOrder,
                                              known: [key: SourceOrder.fitbit])[day], SourceOrder.fitbit)
        XCTAssertEqual(Repository.nightOwners(strap: [strapNight], history: both, order: SourceOrder.defaultOrder)[day], "strap")
        XCTAssertEqual(Repository.nightOwners(strap: [strapNight], history: [], order: SourceOrder.defaultOrder,
                                              known: [key: SourceOrder.fitbit])[day], "strap")
    }

    /// End to end: a strap that died at 3 am, strap first in the order. Today, the Sleep page, a chart line and the
    /// Sources tile all show the Fitbit's whole night.
    func testAPartialStrapNightShowsTheFitbitsNightEverywhere() async throws {
        let store = try await WhoopStore.inMemory()
        let wake = Calendar.current.startOfDay(for: Date().addingTimeInterval(-86_400)).addingTimeInterval(7 * 3600)
        let day = Repository.localDayKey(wake)
        let onset = Int(wake.timeIntervalSince1970) - 8 * 3600
        let strapNight = DailyMetric(day: day, totalSleepMin: 220, efficiency: 0.92, deepMin: 50, remMin: 40, lightMin: 130,
                                     disturbances: nil, restingHr: 55, avgHrv: 60, recovery: 70, strain: nil, exerciseCount: nil)
        let fitbitNight = DailyMetric(day: day, totalSleepMin: 430, efficiency: 0.9, deepMin: 70, remMin: 90, lightMin: 270,
                                      disturbances: nil, restingHr: 58, avgHrv: 48, recovery: 62, strain: nil, exerciseCount: nil)
        _ = try await store.upsertDailyMetrics([strapNight], deviceId: "my-whoop")
        _ = try await store.upsertSleepSessions([CachedSleepSession(startTs: onset, endTs: onset + 4 * 3600, efficiency: 0.92,
                                                                    restingHr: 55, avgHrv: 60, stagesJSON: nil)],
                                                deviceId: "my-whoop")
        _ = try await store.upsertMetricSeries([MetricPoint(day: day, key: "hrv", value: 60)], deviceId: "my-whoop")
        _ = try await store.upsertDailyMetrics([fitbitNight], deviceId: "fitbit-health")
        _ = try await store.upsertSleepSessions([CachedSleepSession(startTs: onset, endTs: onset + 8 * 3600, efficiency: 0.9,
                                                                    restingHr: 58, avgHrv: 48, stagesJSON: nil)],
                                                deviceId: "fitbit-health")
        _ = try await store.upsertMetricSeries([MetricPoint(day: day, key: "hrv", value: 48)], deviceId: "fitbit-health")
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        let storedOrders = ["noop.sources.order", "noop.sources.order.nights"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (key, value) in storedOrders { UserDefaults.standard.set(value, forKey: key) } }
        UserDefaults.standard.removeObject(forKey: "noop.sources.order")
        SourceOrder.setOverride(nil, for: .nights)

        await repo.refresh()
        XCTAssertEqual(repo.days.first { $0.day == day }?.totalSleepMin, 430, "Today")
        func onDay(_ s: CachedSleepSession) -> Bool { Repository.localDayKey(Repository.wakeDay(s)) == day }
        XCTAssertEqual(repo.sleeps.filter(onDay).map(\.deviceId), ["fitbit-health"], "the Sleep page")
        let all = await repo.allSleepSessions(days: 5)
        XCTAssertEqual(all.filter(onDay).map(\.deviceId), ["fitbit-health"], "every night read")
        let hrv = await repo.resolvedSeries(key: "hrv", source: "my-whoop", days: 5)
        XCTAssertEqual(hrv.points.first { $0.day == day }?.source, "fitbit-health", "a chart line")
        let tiles = await repo.latestMeasureSources()
        XCTAssertEqual(tiles[.nights], SourceOrder.fitbit, "the Sources tile")
    }
}
