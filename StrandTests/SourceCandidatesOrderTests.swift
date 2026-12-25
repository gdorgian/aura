import XCTest
import WhoopStore
@testable import NOOP_Staging

/// Resolver precedence must match the documented order: imported WHOOP > NOOP-computed > Apple.
/// Before the fix, the strap-preferred candidate list tried the ACTIVE strap's computed sibling
/// before the CANONICAL "my-whoop" import, so after a device re-add (active id != canonical) the
/// new strap's computed estimates shadowed richer imported history. Swift twin of the
/// ryanbr/noop#240 precedence fix.
@MainActor
final class SourceCandidatesOrderTests: XCTestCase {
    /// The candidate order reads Settings › Sources (UserDefaults), and the test host is the app itself. These tests
    /// pin the default order, so an order the app stored is set aside while they run and put back after.
    private var storedOrders: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        for (key, value) in UserDefaults.standard.dictionaryRepresentation() where key.hasPrefix("noop.sources.order") {
            storedOrders[key] = value
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        for (key, value) in storedOrders { UserDefaults.standard.set(value, forKey: key) }
        storedOrders = [:]
        super.tearDown()
    }

    func testReAddedDeviceCanonicalImportOutranksComputedSiblings() {
        let cs = Repository.sourceCandidates(forKey: "rhr", preferredSource: "my-whoop",
                                             actualWhoopSource: "whoop-4A0B")
        XCTAssertEqual(cs.map(\.source),
                       ["whoop-4A0B", "my-whoop", "whoop-4A0B-noop", "my-whoop-noop"] + Repository.historyFillSources + ["apple-health"],
                       "canonical import must be tried before ANY computed sibling")
    }

    func testActiveStrapStillWinsFirst() {
        let cs = Repository.sourceCandidates(forKey: "rhr", preferredSource: "my-whoop",
                                             actualWhoopSource: "whoop-4A0B")
        XCTAssertEqual(cs.first?.source, "whoop-4A0B", "live/measured strap rows keep top precedence")
    }

    func testSingleDeviceInstallOrderUnchanged() {
        // active == canonical: `uniqued` collapses the pairs; path stays byte-identical to pre-fix.
        let cs = Repository.sourceCandidates(forKey: "rhr", preferredSource: "my-whoop",
                                             actualWhoopSource: "my-whoop")
        XCTAssertEqual(cs.map(\.source), ["my-whoop", "my-whoop-noop"] + Repository.historyFillSources + ["apple-health"])
    }

    /// A night measure comes from a wearable before Apple Health, which any app can write.
    func testANightMeasureTriesEveryWearableBeforeAppleHealth() {
        for key in ["rhr", "hrv", "spo2", "resp_rate", "sleep_total_min"] {
            let cs = Repository.sourceCandidates(forKey: key, preferredSource: "my-whoop", actualWhoopSource: "my-whoop")
            XCTAssertEqual(cs.last?.source, "apple-health", key)
            XCTAssertLessThan(cs.firstIndex { $0.source == "my-whoop-noop" } ?? .max,
                              cs.firstIndex { $0.source == Repository.fitbitHealthSource } ?? -1, key)
        }
    }

    /// A Fitbit's sources fill first and as one device, its live read before its exports; the
    /// exports fill what the read lacks (`Repository.deviceDays`).
    func testAFitbitsLiveReadFillsBeforeItsExports() {
        XCTAssertEqual(Array(Repository.historyFillSources.prefix(3)), Repository.fitbitSources)
        XCTAssertEqual(Repository.fitbitSources.first, Repository.fitbitHealthSource)
        XCTAssertTrue(Repository.wearableImportSources.contains(Repository.fitbitHealthSource))
    }

    func testAppleFallbackKeepsCompatibleKeyMapping() {
        let cs = Repository.sourceCandidates(forKey: "rhr", preferredSource: "my-whoop",
                                             actualWhoopSource: "whoop-4A0B")
        XCTAssertTrue(cs.contains(MetricSourceCandidate(source: "apple-health", key: "resting_hr")))
    }

    /// A day the strap counted no steps takes a wearable's count, then the phone's, after every strap source
    /// (2026-11-13; wearables before the phone since 2026-11-24, as Today's merge does).
    func testStepsFallBackToAppleHealthAfterTheStrap() {
        let cs = Repository.sourceCandidates(forKey: "steps", preferredSource: "my-whoop",
                                             actualWhoopSource: "my-whoop")
        XCTAssertEqual(cs.map(\.source), ["my-whoop", "my-whoop-noop"] + Repository.historyFillSources + ["apple-health"])
        XCTAssertTrue(cs.contains(MetricSourceCandidate(source: "apple-health", key: "steps")))
    }

    func testNonVitalKeyHasNoAppleFallback() {
        let cs = Repository.sourceCandidates(forKey: "recovery", preferredSource: "my-whoop",
                                             actualWhoopSource: "whoop-4A0B")
        XCTAssertFalse(cs.contains { $0.source == "apple-health" },
                       "no declared Apple equivalent , no cross-source fallback")
    }

    /// A Fitbit's own VO₂ max (Google) stands where Apple Health has none; Aura's estimate, which body age reads,
    /// takes nothing from it, and no other Apple Health measure gains a source.
    func testAFitbitsVO2MaxComesAfterAppleHealths() {
        func sources(_ key: String, _ preferred: String) -> [String] {
            Repository.sourceCandidates(forKey: key, preferredSource: preferred, actualWhoopSource: "my-whoop").map(\.source)
        }
        XCTAssertEqual(sources("vo2max", "apple-health"), ["apple-health", Repository.healthConnectSource] + Repository.fitbitSources)
        XCTAssertEqual(sources("weight", "apple-health"), ["apple-health", Repository.healthConnectSource])
        let estimate = Repository.sourceCandidates(forKey: "vo2max_est", preferredSource: "my-whoop", actualWhoopSource: "my-whoop")
        XCTAssertFalse(estimate.contains { $0.key == "vo2max" })
        XCTAssertEqual(NoopTrendDailyHistory.sourceLabel(Repository.fitbitHealthSource), Repository.fitbitHealthName)
    }

    func testTheDaysAppleHealthLacksReadTheFitbits() async throws {
        let store = try await WhoopStore.inMemory()
        _ = try await store.upsertMetricSeries([MetricPoint(day: "2026-12-01", key: "vo2max", value: 45)], deviceId: "apple-health")
        _ = try await store.upsertMetricSeries([MetricPoint(day: "2026-12-01", key: "vo2max", value: 47.3),
                                                MetricPoint(day: "2026-12-02", key: "vo2max", value: 47.3)], deviceId: "fitbit-health")
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        let points = await repo.resolvedSeries(key: "vo2max", source: "apple-health", from: "2026-11-30", to: "2026-12-03").points
        XCTAssertEqual(points.map(\.value), [45, 47.3])
        XCTAssertEqual(points.map(\.source), ["apple-health", "fitbit-health"])
    }
}
