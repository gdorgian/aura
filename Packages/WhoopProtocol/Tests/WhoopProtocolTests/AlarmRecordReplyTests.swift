import XCTest
@testable import WhoopProtocol

/// The stored-alarm record a 5/MG returns to GET_ALARM_TIME `[4, id]` (docs/PROTOCOL_ALARMS.md).
final class AlarmRecordReplyTests: XCTestCase {
    func testTheWrittenRecordReadsBackAsItsSecond() {
        let record = AlarmPayload.setAlarmRev4(wakeEpochMs: 1_781_912_880_000)
        XCTAssertEqual(AlarmPayload.storedEpochRev4(record), 1_781_912_880)
        XCTAssertEqual(AlarmPayload.storedEpochRev4(record + [0]), 1_781_912_880, "with the crescendo byte")
    }

    func testAnythingElseIsNoAlarm() {
        let record = AlarmPayload.setAlarmRev4(wakeEpochMs: 1_781_912_880_000)
        XCTAssertNil(AlarmPayload.storedEpochRev4([4, 1] + [UInt8](repeating: 0, count: 19)), "cleared, or a failed read")
        XCTAssertNil(AlarmPayload.storedEpochRev4(AlarmPayload.setAlarmRev4(wakeEpochMs: 1_781_912_880_000, alarmId: 2)))
        XCTAssertNil(AlarmPayload.storedEpochRev4([4, 11]), "a refused id")
        XCTAssertNil(AlarmPayload.storedEpochRev4(Array(record.prefix(12))))
        XCTAssertNil(AlarmPayload.storedEpochRev4([]))
    }
}
