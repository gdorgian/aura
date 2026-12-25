import Foundation
import XCTest
import WhoopProtocol
import WhoopStore
@testable import StrandAnalytics

/// A new wearer's recovery count fell from 3 of 4 nights to 0 after 12.2.3 → 12.2.4 (one tester, a WHOOP 4.0,
/// 13 Dec 2026). The full-history rescore ran the then new cold-skin rule over his stored nights: a 4.0's raw
/// skin (about 826) read as 8 °C, every night became "off the wrist", and each row lost its HRV.
final class CalibrationCountAfterRescoreTests: XCTestCase {

    private let days = ["2026-12-10", "2026-12-11", "2026-12-12"]
    private let profile = UserProfile(weightKg: 75, heightCm: 178, age: 30, sex: "male")

    /// One worn 4.0 day: 16 moving hours awake, then 8 still hours with beats and the 4.0's raw skin.
    private func rescored(_ day: String, coldSkinOffWrist: Bool) -> DailyMetric {
        let night = AnalyticsEngine.dayStartUtcSeconds(day), from = night - 16 * 3600
        var hr: [HRSample] = [], rr: [RRInterval] = [], grav: [GravitySample] = []
        for i in 0..<(16 * 3600) {
            hr.append(HRSample(ts: from + i, bpm: 74 + Int(sin(Double(i) / 500) * 11)))
            let a = Double(i) / 40
            grav.append(GravitySample(ts: from + i, x: sin(a) * 0.7, y: cos(a) * 0.7, z: 0.1))
        }
        for j in 0..<(8 * 3600) {
            hr.append(HRSample(ts: night + j, bpm: 58 + Int(sin(Double(j) / 900) * 3)))
            rr.append(RRInterval(ts: night + j, rrMs: 1030 + (j % 2 == 0 ? 22 : -22)))
            grav.append(GravitySample(ts: night + j, x: 0.02, y: 0.03, z: 0.99))
        }
        let skin = stride(from: from, to: night + 8 * 3600, by: 60)
            .map { SkinTempSample(ts: $0, raw: 820 + ($0 / 60) % 11) }
        return AnalyticsEngine.analyzeDay(day: day, hr: hr, rr: rr, gravity: grav, skinTemp: skin,
                                          skinTempFamily: .whoop5, coldSkinOffWrist: coldSkinOffWrist,
                                          profile: profile).daily
    }

    private func nightsCounted(coldSkinOffWrist: Bool) -> Int {
        ChargeBaselines.resolve(imported: [], own: days.map { rescored($0, coldSkinOffWrist: coldSkinOffWrist) },
                                scoredDay: "2026-12-13", hrvEpoch: 0, recoveryEpoch: 0).hrv.nValid
    }

    func testTheRescoreOfAYoungFourPointZeroHistoryKeepsItsThreeNights() {
        XCTAssertEqual(nightsCounted(coldSkinOffWrist: true), 0, "the 12.2.4 fault: this is how the count fell to 0")
        XCTAssertEqual(nightsCounted(coldSkinOffWrist: false), 3, "an unnamed strap never gets the cold rule (534a8e4e4)")
    }
}
