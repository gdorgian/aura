import XCTest
@testable import NOOP_Staging

final class RollingStepsAverageTests: XCTestCase {





    func testCombinedDestinationDoesNotReplaceSourceSpecificCatalogEntries() throws {
        let combined = try XCTUnwrap(MetricCatalog.metric(key: "steps", source: MetricCatalog.combinedStepsSource))
        XCTAssertEqual(combined.source, MetricCatalog.combinedStepsSource)
        XCTAssertFalse(MetricCatalog.all.contains(combined))
        for source in ["my-whoop", "apple-health", "xiaomi-band"] {
            XCTAssertEqual(MetricCatalog.metric(key: "steps", source: source)?.source, source)
        }
        XCTAssertEqual(MetricCatalog.metric(key: "steps_est", source: "my-whoop")?.key, "steps_est")
    }
}
