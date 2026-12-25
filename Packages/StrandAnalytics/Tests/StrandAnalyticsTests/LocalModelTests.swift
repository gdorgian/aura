import XCTest
import Foundation
import WhoopProtocol
@testable import StrandAnalytics

final class LocalModelTests: XCTestCase {
    func testNothingIsInstalled() {
        XCTAssertNil(InstalledStrain.load(from: .main))
        XCTAssertNil(InstalledStrain.model)
        XCTAssertNil(LocalModel.activeRows)
    }

    /// Without an installed model the day is scored on Aura's own scale.
    func testTheDayUsesAurasOwnScale() {
        let hr = (0..<600).map { HRSample(ts: 3_000 + $0, bpm: 150) }
        XCTAssertEqual(DayStrainScorer.score(hr, maxHR: 185, restingHR: 50),
                       DayStrainScorer.auraDayValue(hr, maxHR: 185, restingHR: 50))
    }

    /// Keytel et al. 2005, male: 0.6309·HR + 0.1988·W + 0.2017·A − 55.0969, in kJ/min.
    func testTheBaseCalorieRateIsThePublishedOne() {
        XCTAssertEqual(Calories.activeKcalPerS(Calories.male, hr: 150, hrmax: 190, weightKg: 80, age: 30),
                       0.24495339388145318, accuracy: 1e-12)
    }
}
