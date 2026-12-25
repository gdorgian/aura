import Foundation
import XCTest
@testable import StrandAnalytics

/// A06.1 (accuracy audit, 19 Dec 2026): logged food calibrates maintenance only over the weeks the
/// weigh-ins cover. Logs from another period cannot make the figure "measured".
final class MaintenanceOverlapTests: XCTestCase {
    private let profile = UserProfile(weightKg: 80, heightCm: 180, age: 35, sex: "male")
    private let today = "2026-03-01"

    private func key(_ daysBack: Int) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let end = cal.date(from: DateComponents(year: 2026, month: 3, day: 1))!
        let d = cal.date(byAdding: .day, value: -daysBack, to: end)!
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// 56 days of a 2,500 kcal full-wear burn, 80 kg on days 1, 8, 15 and 22 back, 1,800 kcal logged on `logged`.
    private func estimate(logged: ClosedRange<Int>) -> MaintenanceModel.Estimate? {
        let days = (1...56).map { back in
            MaintenanceModel.Day(day: key(back), intakeKcal: logged.contains(back) ? 1_800 : nil, burnKcal: 2_500, wornShare: 1)
        }
        let weighIns = [1, 8, 15, 22].map { (day: key($0), kg: 80.0) }
        return MaintenanceModel.estimate(days: days, weighIns: weighIns, bodyFatPercent: nil, profile: profile, today: today)
    }

    func testLogsOutsideTheWeighInsDoNotCalibrate() throws {
        let e = try XCTUnwrap(estimate(logged: 50...56))
        XCTAssertEqual(e.stage, .starting, "disjoint logs never earn measured")
        XCTAssertNil(e.scaleKcal)
        XCTAssertEqual(e.kcal, 2_500, accuracy: 0.5, "the strap's start stands")
        XCTAssertEqual(e.intakeDays, 0, "the coverage shown is the overlapping days")
    }

    func testLogsInsideTheWeighInsStillCalibrate() throws {
        let e = try XCTUnwrap(estimate(logged: 1...7))
        XCTAssertNotNil(e.scaleKcal)
        XCTAssertNotEqual(e.stage, .starting)
        XCTAssertEqual(e.intakeDays, 7)
    }
}
