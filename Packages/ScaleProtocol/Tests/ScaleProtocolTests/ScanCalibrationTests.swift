import XCTest
@testable import ScaleProtocol

final class ScanCalibrationTests: XCTestCase {
    private func composition() -> S400Composition {
        var c = S400Composition.empty
        c.bodyFatPercent = 25; c.fatMassKg = 20; c.fatFreeMassKg = 60
        c.waterKg = 42; c.waterPercent = 52.5; c.proteinKg = 15; c.boneKg = 3
        c.visceralFatLevel = 9; c.basalMetabolismKcal = 1_666
        return c
    }

    func testTheScanDayReadsAsTheScan() throws {
        let scan = try XCTUnwrap(ScanCalibration(day: "2026-12-20", scanFatPercent: 21, scaleFat: ["s/a": 25, "s/b": 28]))
        XCTAssertEqual(scan.fat(25, key: "s/a"), 21)
        XCTAssertEqual(scan.fat(28, key: "s/b"), 21)
        XCTAssertEqual(scan.fat(25, key: "other"), 25, "another scale keeps its own reading")
    }

    func testThePartsStillAddUpToTheWeight() throws {
        let scan = try XCTUnwrap(ScanCalibration(day: "2026-12-20", scanFatPercent: 21, scaleFat: ["s": 25]))
        let c = scan.apply(to: composition(), weightKg: 80, key: "s")
        XCTAssertEqual(try XCTUnwrap(c.fatMassKg), 16.8, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(c.fatFreeMassKg), 63.2, accuracy: 0.001)
        let parts = try XCTUnwrap(c.waterKg) + XCTUnwrap(c.proteinKg) + XCTUnwrap(c.boneKg) + XCTUnwrap(c.fatMassKg)
        XCTAssertEqual(parts, 80, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(c.waterPercent), try XCTUnwrap(c.waterKg) / 80 * 100, accuracy: 0.001)
        XCTAssertEqual(c.visceralFatLevel, 9)
        XCTAssertEqual(c.basalMetabolismKcal, 1_666)
    }

    func testAnotherScaleOrNoBodyFatIsLeftAlone() throws {
        let scan = try XCTUnwrap(ScanCalibration(day: "2026-12-20", scanFatPercent: 21, scaleFat: ["s": 25]))
        XCTAssertEqual(scan.apply(to: composition(), weightKg: 80, key: "other"), composition())
        XCTAssertEqual(scan.apply(to: .empty, weightKg: 80, key: "s"), .empty)
    }

    func testAnUnlikelyScanIsRefused() {
        XCTAssertNil(ScanCalibration(day: "d", scanFatPercent: 2, scaleFat: ["s": 10]))
        XCTAssertNil(ScanCalibration(day: "d", scanFatPercent: 21, scaleFat: ["s": 40]))
        XCTAssertNil(ScanCalibration(day: "d", scanFatPercent: 21, scaleFat: [:]))
    }

    func testAReadingStaysWithinABody() throws {
        let scan = try XCTUnwrap(ScanCalibration(day: "d", scanFatPercent: 10, scaleFat: ["s": 22]))
        XCTAssertEqual(scan.fat(8, key: "s"), 3)
    }

    func testItSurvivesStoring() throws {
        let scan = try XCTUnwrap(ScanCalibration(day: "d", scanFatPercent: 21, scaleFat: ["s": 25]))
        XCTAssertEqual(try JSONDecoder().decode(ScanCalibration.self, from: JSONEncoder().encode(scan)), scan)
    }
}
