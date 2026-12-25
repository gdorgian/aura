import XCTest
import ScaleProtocol
import WhoopStore
@testable import NOOP_Staging

/// The profile weight is the newest weigh-in from any source.
@MainActor
final class ProfileWeightTests: XCTestCase {
    private func row(_ id: String, _ ts: Int, _ kg: Double, _ kind: BodyMeasurementKind = .weight) -> BodyMeasurementRow {
        BodyMeasurementRow(id: id, deviceId: "d", ts: ts, kind: kind, value: kg)
    }

    func testTheNewestRealisticWeighInWins() {
        let rows = [row("health-weight-2026-11-10", 1_000, 80), row("body-weight-2000", 2_000, 78.4),
                    row("waist", 3_000, 90, .waist), row("body-weight-2500", 2_500, 5)]
        XCTAssertEqual(NoopProfileWeight.newest(rows)?.value, 78.4, "a waist or a 5 kg misreading never counts")
        XCTAssertNil(NoopProfileWeight.newest([row("waist", 1, 90, .waist)]))
    }

    func testReadingsFromHealthOrHevyAreNotWrittenBack() {
        XCTAssertTrue(NoopProfileWeight.isFromOutside(row("health-weight-2026-11-10", 1, 80)))
        XCTAssertTrue(NoopProfileWeight.isFromOutside(row("hevy-2026-11-10-weight", 1, 80)))
        XCTAssertFalse(NoopProfileWeight.isFromOutside(row("body-weight-2000", 1, 80)))
    }

    func testOnlyRecentWeighInsMadeInAuraGoToHealth() {
        let since = Date(timeIntervalSince1970: 2_000)
        let rows = [row("body-weight-2500", 2_500, 84.1), row("body-weight-1500", 1_500, 85.9),
                    row("hevy-2026-11-10-weight", 2_600, 80), row("body-bodyFat-2500", 2_500, 22.7, .bodyFat),
                    row("body-weight-2700", 2_700, 5)]
        XCTAssertEqual(NoopProfileWeight.healthWeighIns(rows, since: since).map(\.id), ["body-weight-2500"],
                       "older days, Hevy, body fat and misreadings stay out")
    }

    // MARK: What a weigh-in puts in Apple Health

    private let person = NoopScaleData.Person(age: 30, male: true, heightCm: 180)
    private func kinds(_ samples: [NoopProfileWeight.HealthSample]) -> [String] { samples.map(\.kind.rawValue) }

    func testATypedWeighInGivesWeightAndBMIMarkedAsEnteredByYou() {
        let samples = NoopProfileWeight.healthSamples([row("body-weight-2500", 2_500, 81)],
                                                      since: Date(timeIntervalSince1970: 2_000), person: person)
        XCTAssertEqual(kinds(samples), ["bodyMass", "bodyMassIndex"])
        XCTAssertEqual(samples[0].userEntered, true)
        XCTAssertNil(samples[0].scale)
        XCTAssertEqual(samples[1].value, 25.0, "81 kg at 180 cm")
        XCTAssertEqual(samples[1].userEntered, false, "BMI is worked out, not typed")
    }

    func testAScaleWeighInAddsBodyFatAndLeanMassWithTheScaleAsDevice() {
        var weighIn = row("body-weight-2500", 2_500, 75)
        weighIn.note = #"{"source":"yunmai-mini","bodyFat":20,"fatFree":60}"#
        let samples = NoopProfileWeight.healthSamples([weighIn], since: Date(timeIntervalSince1970: 2_000), person: person)
        XCTAssertEqual(kinds(samples), ["bodyMass", "bodyMassIndex", "bodyFatPercentage", "leanBodyMass"])
        XCTAssertEqual(samples.first { $0.kind == .bodyFat }?.value, 20)
        XCTAssertEqual(samples.first { $0.kind == .leanMass }?.value, 60)
        XCTAssertTrue(samples.allSatisfy { $0.scale == .init(manufacturer: "Yunmai", model: "Mini") && !$0.userEntered })
    }

    func testNoHeightNoBMIAndTypedBodyFatGoesToo() {
        let samples = NoopProfileWeight.healthSamples(
            [row("body-weight-2500", 2_500, 81), row("body-bodyFat-2600", 2_600, 18.5, .bodyFat),
             row("body-bodyFat-1500", 1_500, 19, .bodyFat), row("health-bodyFat-2026-11-10", 2_700, 17, .bodyFat)],
            since: Date(timeIntervalSince1970: 2_000), person: .init(age: 30, male: true, heightCm: 0))
        XCTAssertEqual(kinds(samples), ["bodyMass", "bodyFatPercentage"], "older and Health's own body fat stay out")
        XCTAssertEqual(samples[1].value, 18.5)
        XCTAssertTrue(samples[1].userEntered)
    }

    func testAdoptingReplacesTheOnboardingWeight() {
        let profile = ProfileStore()
        let saved = profile.weightKg
        defer { profile.weightKg = saved }
        profile.weightKg = 70                      // typed in onboarding
        profile.adoptWeight(kg: 77.9)
        XCTAssertEqual(profile.weightKg, 77.9)
        profile.adoptWeight(kg: 3)
        XCTAssertEqual(profile.weightKg, 77.9, "unrealistic readings are ignored")
    }

    // MARK: The body scan

    private func scaleRows() -> [BodyMeasurementRow] {
        var weighIn = row("body-weight-2500", 2_500, 80)
        weighIn.note = #"{"source":"yunmai-mini","bodyFat":25}"#
        return [weighIn, row("body-bodyFat-2500", 2_500, 25, .bodyFat), row("body-bodyFat-2600", 2_600, 18, .bodyFat)]
    }

    func testAScalesBodyFatIsWrittenToHealthOnce() {
        let samples = NoopProfileWeight.healthSamples(scaleRows(), since: Date(timeIntervalSince1970: 2_000), person: person)
        XCTAssertEqual(samples.filter { $0.kind == .bodyFat }.map(\.value), [25, 18])
    }

    func testAScanMovesOnlyWhatTheScaleMeasured() throws {
        let read = NoopScaleData.scaleFat(on: Repository.localDayKey(Date(timeIntervalSince1970: 2_500)),
                                          scale: "yunmai-mini", rows: scaleRows(), person: person)
        XCTAssertEqual(read, ["yunmai-mini": 25])
        let scan = try XCTUnwrap(ScanCalibration(day: "1970-01-01", scanFatPercent: 21, scaleFat: read))
        XCTAssertEqual(NoopScaleData.calibrated(scaleRows(), scan: scan).map(\.value), [80, 21, 18])
        XCTAssertEqual(NoopScaleData.calibrated(scaleRows(), scan: nil).map(\.value), [80, 25, 18])
    }

    /// The published equations changed on 25 Dec 2026, so a scan set against the earlier ones must be entered again.
    func testAScanMadeWithTheEarlierPublishedEquationsNoLongerCounts() {
        let s400 = NoopScaleSettings.s400
        let earlier = ScanCalibration(day: "2026-12-20", scanFatPercent: 20,
                                      scaleFat: [s400 + "/xiaomi": 22, s400 + "/published": 25])
        XCTAssertNil(earlier?.offsets[NoopScaleData.scanKey(scale: s400, formula: NoopScaleSettings.published)])
        XCTAssertEqual(earlier?.offsets[NoopScaleData.scanKey(scale: s400, formula: nil)], S400XiaomiFit.isInstalled ? -2 : nil)
        XCTAssertEqual(NoopScaleData.scanKey(scale: "yunmai-mini", formula: NoopScaleSettings.published), "yunmai-mini")
    }

    // MARK: The one rebuild after the published equations changed

    func testThePublishedRebuildIsOwedOnceAndAgainAfterABackup() {
        let published = NoopScaleSettings.published
        func owed(_ formula: String?, _ scale: String? = nil, rebuiltAt: Double = 0, restoredAt: Double = 0) -> Bool {
            NoopScaleData.owesPublishedRebuild(formula: formula, scale: scale, rebuiltAt: rebuiltAt, restoredAt: restoredAt)
        }
        XCTAssertTrue(owed(published))
        XCTAssertTrue(owed(published, NoopScaleSettings.s400))
        XCTAssertFalse(owed(published, rebuiltAt: 100), "once")
        XCTAssertFalse(owed(published, rebuiltAt: 100, restoredAt: 50))
        XCTAssertTrue(owed(published, rebuiltAt: 100, restoredAt: 200), "a backup came in since")
        XCTAssertFalse(owed(nil), "the Xiaomi formula is the default")
        XCTAssertFalse(owed(NoopScaleSettings.xiaomi))
        XCTAssertFalse(owed(published, "yunmai-mini"))
    }

    func testThePublishedRebuildCorrectsTheFatRowsAndKeepsTheReadings() async throws {
        let suite = "ProfileWeightTests.published"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(NoopScaleSettings.published, forKey: NoopScaleSettings.formulaKey)
        let store = try await WhoopStore.inMemory()
        func run() async -> Bool {
            await NoopScaleData.rebuildPublishedIfOwed(store: store, deviceId: "d", person: person, defaults: defaults)
        }
        func rowsNow() async throws -> [String: BodyMeasurementRow] {
            Dictionary(uniqueKeysWithValues: try await store.bodyMeasurements(deviceId: "d").map { ($0.id, $0) })
        }

        let ranWithoutWeighIns = await run()
        XCTAssertFalse(ranWithoutWeighIns)
        XCTAssertEqual(defaults.double(forKey: NoopScaleData.publishedRebuiltKey), 0, "no weigh-ins, nothing marked done")

        func weighIn(_ ts: Int, _ formula: String) -> [BodyMeasurementRow] {
            [BodyMeasurementRow(id: "body-weight-\(ts)", deviceId: "d", ts: ts, kind: .weight, value: 80,
                                note: #"{"source":"xiaomi-s400","formula":"\#(formula)","lowOhm":480,"highOhm":430}"#),
             BodyMeasurementRow(id: "body-bodyFat-\(ts)", deviceId: "d", ts: ts, kind: .bodyFat, value: 40, note: nil)]
        }
        try await store.upsertBodyMeasurements(weighIn(200_000, NoopScaleSettings.published) + weighIn(400_000, NoopScaleSettings.xiaomi))
        let before = try await rowsNow()
        let fat = try XCTUnwrap(NoopScaleData.measured(.init(weightKg: 80, lowOhm: 480, highOhm: 430, heartRate: nil),
                                                       person: person, formula: NoopScaleSettings.published)?.bodyFatPercent)

        let ran = await run()
        XCTAssertTrue(ran)
        let after = try await rowsNow()
        XCTAssertEqual(after.count, before.count)
        XCTAssertEqual(try XCTUnwrap(after["body-bodyFat-200000"]).value, fat, accuracy: 0.0001)
        XCTAssertEqual(after["body-bodyFat-400000"]?.value, 40, "a weigh-in made with Xiaomi's formula keeps its value")
        for id in ["body-weight-200000", "body-weight-400000"] {
            XCTAssertEqual(after[id]?.value, before[id]?.value)
            XCTAssertEqual(after[id]?.note, before[id]?.note)
        }
        let ranAgain = await run()
        XCTAssertFalse(ranAgain)
        defaults.set(Date().timeIntervalSince1970 + 1, forKey: "backup.lastRestoreAt")
        let ranAfterRestore = await run()
        XCTAssertTrue(ranAfterRestore)
    }
}
