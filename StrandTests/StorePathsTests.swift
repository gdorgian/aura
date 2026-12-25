import XCTest
@testable import NOOP_Staging

/// Tests run beside the real app's files, on a phone and in a Mac harness alike. None may open them.
final class StorePathsTests: XCTestCase {
    func testATestRunNeverOpensTheRealFolder() throws {
        let real = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].path
        XCTAssertFalse(try StorePaths.applicationSupport().path.hasPrefix(real))
        XCTAssertFalse(try StorePaths.strapLogDirectory().path.hasPrefix(real))
        XCTAssertFalse(try StorePaths.defaultDatabasePath().hasPrefix(real))
        XCTAssertFalse(RawHistoryArchive().fileURL.path.hasPrefix(real))
    }
}
