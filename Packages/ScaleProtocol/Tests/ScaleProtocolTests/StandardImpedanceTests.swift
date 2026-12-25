import Foundation
import XCTest
@testable import ScaleProtocol

final class StandardImpedanceTests: XCTestCase {
    private let man = ScaleUser(age: 40, male: true, heightCm: 180)
    private let woman = ScaleUser(age: 30, male: false, heightCm: 160)

    private func apply(_ kg: Double, _ ohm: Double, _ user: ScaleUser) -> ScaleMeasurement {
        var m = ScaleMeasurement(weightKg: kg)
        StandardImpedance.apply(to: &m, resistance: ohm, user: user)
        return m
    }

    /// Worked out by hand from the printed equations: height squared over resistance is 64.8 and 51.2.
    func testTheEquationsAsPrinted() throws {
        let m = apply(80, 500, man)
        XCTAssertEqual(try XCTUnwrap(m.fatFreeMassKg), 62.24, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(m.bodyFatPercent), 22.2, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(m.waterPercent), 100 * 44.76 / 80, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(m.musclePercent), 100 * 32.0718 / 80, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(m.boneKg), 0.056 * 62.24, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(m.basalMetabolismKcal), 370 + 21.6 * 62.24, accuracy: 1e-9)

        let w = apply(60, 500, woman)
        XCTAssertEqual(try XCTUnwrap(w.fatFreeMassKg), 45.998, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(w.waterPercent), 100 * 33.39 / 60, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(w.boneKg), 0.056 * 45.998, accuracy: 1e-9)
    }

    func testOnlyAResistanceOfABodyCounts() {
        for ohm in [-1, 0, 199.9, 1500.1, 6200, .nan, .infinity] {
            XCTAssertEqual(apply(80, ohm, man), ScaleMeasurement(weightKg: 80), "\(ohm)")
        }
        XCTAssertNotNil(apply(80, 1500, man).bodyFatPercent)
        XCTAssertNotNil(apply(160, 200, ScaleUser(age: 40, male: true, heightCm: 165)).bodyFatPercent)
    }

    func testAnUnknownPersonOrWeightFillsNothing() {
        for user in [ScaleUser(age: 0, male: true, heightCm: 180), ScaleUser(age: 40, male: true, heightCm: 0)] {
            XCTAssertEqual(apply(80, 500, user), ScaleMeasurement(weightKg: 80))
        }
        XCTAssertEqual(apply(0, 500, man), ScaleMeasurement(weightKg: 0))
    }

    func testAnImpossibleEstimateKeepsWeightAndResistanceOnly() {
        var wanted = ScaleMeasurement(weightKg: 88)
        wanted.resistanceOhm = 300
        XCTAssertEqual(apply(88, 300, ScaleUser(age: 52, male: true, heightCm: 183)), wanted)
    }
}

final class S400PublishedFormulaTests: XCTestCase {
    private func inputs(age: Int = 40, height: Double = 180, kg: Double = 80, ohm: Double = 500) -> S400Inputs {
        S400Inputs(age: age, male: true, heightCm: height, weightKg: kg, lowOhm: ohm, highOhm: nil)
    }

    func testItAgreesWithTheSharedEstimate() throws {
        let c = try XCTUnwrap(S400PublishedFormulas.compute(inputs()))
        XCTAssertEqual(try XCTUnwrap(c.fatFreeMassKg), 62.24, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(c.fatMassKg), 17.76, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(c.bodyFatPercent), 22.2, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(c.skeletalMuscleKg), 32.0718, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(c.waterKg), 44.76, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(c.waterPercent), 100 * 44.76 / 80, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(c.basalMetabolismKcal), 1714.384, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(c.proteinKg), 0.194 * 62.24, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(c.boneKg), 0.056 * 62.24, accuracy: 1e-9)
        XCTAssertNil(c.visceralFatLevel)
        XCTAssertNil(c.bodyAge)
        XCTAssertNil(c.score)
    }

    func testItStopsWhereTheStudiesStop() throws {
        XCTAssertNil(S400PublishedFormulas.compute(inputs(age: 17)))
        XCTAssertNotNil(S400PublishedFormulas.compute(inputs(age: 18)))
        XCTAssertNotNil(try XCTUnwrap(S400PublishedFormulas.compute(inputs(age: 86))).skeletalMuscleKg)
        XCTAssertNil(try XCTUnwrap(S400PublishedFormulas.compute(inputs(age: 87))).skeletalMuscleKg)
        XCTAssertNil(S400PublishedFormulas.compute(inputs(age: 95)))
    }

    func testItRefusesWhatIsNoLivingPerson() {
        for bad in [inputs(height: 0), inputs(kg: 0), inputs(ohm: 0), inputs(ohm: 199), inputs(ohm: 1501),
                    inputs(kg: 50, ohm: 300), inputs(kg: .nan), inputs(height: .infinity)] {
            XCTAssertNil(S400PublishedFormulas.compute(bad))
        }
    }
}
