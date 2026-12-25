import XCTest
@testable import StrandImport

final class SharedFormattersTests: XCTestCase {
    /// Two imports at once, each with its own zone and date form: neither reads a time with the other's settings.
    func testParsesAtTheSameTimeKeepTheirOwnZoneAndPattern() {
        let wrong = Wrong()
        DispatchQueue.concurrentPerform(iterations: 4_000) { i in
            let hours = i % 5
            let time = WhoopTime.parse("2026-01-02 12:00:00", offsetMinutes: hours * 60)
            if time?.timeIntervalSince1970 != Double(1_767_355_200 - hours * 3_600) { wrong.add() }
            let day = WhoopTime.parse("2026-01-02", offsetMinutes: hours * 60)
            if day?.timeIntervalSince1970 != Double(1_767_312_000 - hours * 3_600) { wrong.add() }
        }
        XCTAssertEqual(wrong.count, 0)
    }
}

private final class Wrong: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func add() { lock.withLock { value += 1 } }
}
