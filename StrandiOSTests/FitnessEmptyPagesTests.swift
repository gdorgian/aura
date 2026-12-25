#if os(iOS)
import StrandAnalytics
import XCTest
@testable import NOOP_Staging

/// S28: a Fitness page with nothing behind it in any period says what will be there; one workout ends that.
@MainActor
final class FitnessEmptyPagesTests: XCTestCase {
    private let pages: [NoopFitnessMetric] = [.activeTime, .activeEnergy, .sets, .volume, .focus, .zones]

    private var empty: NoopFitnessHistory {
        NoopFitnessHistory(now: Date(timeIntervalSince1970: 1_798_000_000), zoneSet: HRZones.zones(maxHR: 190), zoneNames: [])
    }

    func testNothingOnRecordSaysWhatWillBeThere() {
        for page in pages { XCTAssertNotNil(NoopFitnessDetailScreen.emptyText(page, empty), page.title) }
    }

    func testAStrengthSessionWithoutSetsOpensTheStrengthPage() {
        var h = empty
        h.sessions = [NoopFitnessSession(id: "a", start: h.now, durationS: 1800, title: "Strength", kind: .strength,
                                         kcal: nil, liftSessionID: nil)]
        XCTAssertNil(NoopFitnessDetailScreen.emptyText(.sets, h))
        XCTAssertNil(NoopFitnessDetailScreen.emptyText(.activeTime, h))
        XCTAssertNotNil(NoopFitnessDetailScreen.emptyText(.zones, h))
    }
}
#endif
