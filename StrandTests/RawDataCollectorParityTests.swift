import XCTest
@testable import NOOP_Staging

/// Feature-level parity guard for the Android and Apple raw-data collectors. The shared oracle lists
/// every user-visible/session-lifecycle capability and source markers on both implementations.
final class RawDataCollectorParityTests: XCTestCase {
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    func testAppleKeepsTheOffSessionRealtimeImuFailSafe() throws {
        let source = try String(contentsOf: repoRoot.appendingPathComponent("Strand/BLE/BLEManager.swift"))
        XCTAssertTrue(source.contains("stopUnexpectedRealtimeImu(frame, isOffload: isOffload)"))
        XCTAssertTrue(source.contains("frame[8] == 43 || frame[8] == 51"))
        XCTAssertTrue(source.contains("send(.stopRawData, payload: [0x01]"))
        XCTAssertTrue(source.contains("send(.toggleIMUMode, payload: [0x01, 0x00]"))
    }
}
