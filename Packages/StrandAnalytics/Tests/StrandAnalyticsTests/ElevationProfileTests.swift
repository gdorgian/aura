import XCTest
@testable import StrandAnalytics

/// Pins ElevationProfile on shapes with known answers: pressure flutter counts nothing, a real hill counts
/// its height, grade reads the slope, a long climb is found and rated, and uphill pace adjusts faster.
final class ElevationProfileTests: XCTestCase {

    func testFlutterCountsNothing() {
        let noise = (0..<600).map { i in 100 + (i % 2 == 0 ? 1.2 : -1.2) }
        let c = ElevationProfile.climb(barometric: noise)
        XCTAssertEqual(c.gainM, 0)
        XCTAssertEqual(c.lossM, 0)
    }

    func testHillUpAndDownCountsItsHeight() {
        let up = (0...300).map { 100 + Double($0) * 0.2 }          // +60 m
        let down = (0...300).map { 160 - Double($0) * 0.2 }        // -60 m
        let c = ElevationProfile.climb(barometric: up + down)
        XCTAssertEqual(c.gainM, 60, accuracy: 6)
        XCTAssertEqual(c.lossM, 60, accuracy: 6)
    }

    func testGradeAndHillDetection() {
        // 1 km flat, 1 km at 6 %, 1 km flat.
        var points: [ElevationProfile.Point] = []
        for d in stride(from: 0.0, through: 3_000, by: 10) {
            let h = d < 1_000 ? 50 : d < 2_000 ? 50 + (d - 1_000) * 0.06 : 110
            points.append(.init(distanceM: d, heightM: h))
        }
        let samples = ElevationProfile.samples(points, count: 301)
        XCTAssertEqual(samples.count, 301)
        XCTAssertEqual(samples[150].grade, 0.06, accuracy: 0.005)
        XCTAssertEqual(samples[50].grade, 0, accuracy: 0.005)
        XCTAssertEqual(ElevationProfile.steepest(samples)!, 0.06, accuracy: 0.005)

        let hills = ElevationProfile.hills(samples)
        XCTAssertEqual(hills.count, 1)
        XCTAssertEqual(hills[0].riseM, 60, accuracy: 6)
        XCTAssertEqual(hills[0].lengthM, 1_000, accuracy: 120)
        XCTAssertNil(hills[0].category, "60 m of rise is under category 4's 80 m")
    }

    func testCategoryBands() {
        XCTAssertEqual(ElevationProfile.category(score: 9_000), .four)
        XCTAssertEqual(ElevationProfile.category(score: 70_000), .one)
        XCTAssertEqual(ElevationProfile.category(score: 90_000), .hc)
        XCTAssertNil(ElevationProfile.category(score: 5_000))
    }

    func testUphillRunAdjustsToAFasterFlatPace() {
        let flat = (0...100).map { ElevationProfile.Sample(distanceM: Double($0) * 10, heightM: 0, grade: 0) }
        let uphill = (0...100).map { ElevationProfile.Sample(distanceM: Double($0) * 10, heightM: Double($0), grade: 0.08) }
        XCTAssertEqual(ElevationProfile.gradeAdjustedPace(flat, seconds: 300)!, 300, accuracy: 0.5)
        XCTAssertLessThan(ElevationProfile.gradeAdjustedPace(uphill, seconds: 300)!, 260, "8 % up is worth much faster on the flat")
    }
}
