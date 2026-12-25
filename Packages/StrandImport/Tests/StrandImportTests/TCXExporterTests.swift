import XCTest
@testable import StrandImport

/// Pins TCXExporter by reading its output back through ActivityFileImporter: the window, the heart-rate
/// samples and the route survive, and a route point borrows a nearby sample's heart rate.
final class TCXExporterTests: XCTestCase {

    private let start = 1_761_600_000

    func testHeartRateAndRouteRoundTrip() throws {
        let hr = (0..<60).map { ActivityHRSample(ts: start + $0, bpm: 120 + $0 % 10) }
        let route = [
            TCXExporter.RouteSample(ts: start + 10, lat: 52.5, lon: 13.4),
            TCXExporter.RouteSample(ts: start + 30, lat: 52.5005, lon: 13.4005),
            TCXExporter.RouteSample(ts: start + 50, lat: 52.501, lon: 13.401),
        ]
        let data = TCXExporter.render(startTs: start, endTs: start + 60, sport: .running,
                                      distanceM: 150, energyKcal: 12, notes: "Noop & Aura <test>",
                                      hr: hr, route: route)
        let parsed = try XCTUnwrap(ActivityFileImporter.parse(data: data, filename: "s.tcx").activity)
        XCTAssertEqual(parsed.kind, .tcx)
        XCTAssertEqual(Int(parsed.start.timeIntervalSince1970), start)
        XCTAssertEqual(parsed.hrSampleCount, 60)
        XCTAssertEqual(parsed.gpsPointCount, 3)
        XCTAssertEqual(parsed.hrSamples.first?.bpm, 120)
        XCTAssertEqual(parsed.maxHr, 129)
    }

    func testLongRouteSplitsIntoKilometreLapsWithAltitudeAndDistance() throws {
        // About 2.5 km due north, 10 m per second with a fix every 2 s, climbing 1 m every 10 s.
        let route = stride(from: 0, through: 250, by: 2).map {
            TCXExporter.RouteSample(ts: start + $0, lat: 52.5 + Double($0) * 10 / 111_195, lon: 13.4,
                                    altM: 100 + Double($0 / 10))
        }
        let hr = stride(from: 0, through: 250, by: 3).map { ActivityHRSample(ts: start + $0 + 1, bpm: 150) }
        let data = TCXExporter.render(startTs: start, endTs: start + 250, sport: .running, energyKcal: 200,
                                      hr: hr, route: route)
        let xml = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(xml.components(separatedBy: "<Lap ").count - 1, 3)
        XCTAssertEqual(xml.components(separatedBy: "<TriggerMethod>Distance</TriggerMethod>").count - 1, 3)
        // An HR-only point between two fixes carries interpolated distance and altitude.
        XCTAssertTrue(xml.contains("<Time>2025-10-27T21:20:01Z</Time><AltitudeMeters>100.0</AltitudeMeters><DistanceMeters>10.0</DistanceMeters><HeartRateBpm>"))
        XCTAssertTrue(xml.contains("<AltitudeMeters>125.0</AltitudeMeters>"))

        let parsed = try XCTUnwrap(ActivityFileImporter.parse(data: data, filename: "s.tcx").activity)
        XCTAssertEqual(try XCTUnwrap(parsed.distanceM), 2500, accuracy: 2)
        XCTAssertEqual(parsed.gpsPointCount, 126)
    }

    func testShortRouteStaysOneLap() {
        let route = [TCXExporter.RouteSample(ts: start, lat: 52.5, lon: 13.4),
                     TCXExporter.RouteSample(ts: start + 60, lat: 52.505, lon: 13.4)]
        let data = TCXExporter.render(startTs: start, endTs: start + 60, sport: .running, hr: [], route: route)
        let xml = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(xml.components(separatedBy: "<Lap ").count - 1, 1)
        XCTAssertTrue(xml.contains("<TriggerMethod>Manual</TriggerMethod>"))
    }

    func testInterpolate() {
        XCTAssertEqual(TCXExporter.interpolate(15, [10, 20], [0, 100]), 50)
        XCTAssertEqual(TCXExporter.interpolate(20, [10, 20], [0, 100]), 100)
        XCTAssertNil(TCXExporter.interpolate(5, [10, 20], [0, 100]))
        XCTAssertNil(TCXExporter.interpolate(5, [], []))
    }

    func testRunningPowerAndCadenceGoInTheTPXExtension() throws {
        let hr = (0..<60).map { ActivityHRSample(ts: start + $0, bpm: 150) }
        let power = stride(from: 0, to: 60, by: 2).map { TCXExporter.SensorSample(ts: start + $0, value: 250) }
        let cadence = stride(from: 0, to: 60, by: 10).map { TCXExporter.SensorSample(ts: start + $0, value: 85) }
        let data = TCXExporter.render(startTs: start, endTs: start + 60, sport: .running, hr: hr, route: [],
                                      power: power, cadence: cadence)
        let xml = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(xml.contains("<HeartRateBpm><Value>150</Value></HeartRateBpm><Extensions><TPX xmlns=\"http://www.garmin.com/xmlschemas/ActivityExtension/v2\"><RunCadence>85</RunCadence><Watts>250</Watts></TPX></Extensions>"))
        XCTAssertFalse(xml.contains("<Cadence>"))
        let parsed = try XCTUnwrap(ActivityFileImporter.parse(data: data, filename: "p.tcx").activity)
        XCTAssertEqual(parsed.hrSampleCount, 60)
    }

    func testBikeCadenceUsesTheCadenceElement() {
        let cadence = [TCXExporter.SensorSample(ts: start + 5, value: 90)]
        let data = TCXExporter.render(startTs: start, endTs: start + 60, sport: .biking, hr: [], route: [],
                                      cadence: cadence)
        let xml = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(xml.contains("<Cadence>90</Cadence>"))
        XCTAssertFalse(xml.contains("RunCadence"))
    }

    func testReadingsOutsideTheSessionOrZeroAreDropped() {
        let power = [TCXExporter.SensorSample(ts: start - 10, value: 300), TCXExporter.SensorSample(ts: start + 5, value: 0)]
        let xml = String(decoding: TCXExporter.render(startTs: start, endTs: start + 60, sport: .running, hr: [],
                                                      route: [], power: power), as: UTF8.self)
        XCTAssertFalse(xml.contains("Watts"))
    }

    func testRoutePointBorrowsNearbyHeartRateOnly() {
        let samples = [ActivityHRSample(ts: 100, bpm: 140), ActivityHRSample(ts: 200, bpm: 150)]
        XCTAssertEqual(TCXExporter.nearestBpm(to: 103, in: samples), 140)
        XCTAssertEqual(TCXExporter.nearestBpm(to: 197, in: samples), 150)
        XCTAssertNil(TCXExporter.nearestBpm(to: 150, in: samples))
    }

    func testSamplesOutsideTheWindowAreDropped() throws {
        let hr = [ActivityHRSample(ts: start - 5, bpm: 99), ActivityHRSample(ts: start + 5, bpm: 130),
                  ActivityHRSample(ts: start + 15, bpm: 135), ActivityHRSample(ts: start + 999, bpm: 99)]
        let data = TCXExporter.render(startTs: start, endTs: start + 20, sport: .other, hr: hr, route: [])
        let parsed = try XCTUnwrap(ActivityFileImporter.parse(data: data, filename: "s.tcx").activity)
        XCTAssertEqual(parsed.hrSampleCount, 2)
        XCTAssertEqual(parsed.gpsPointCount, 0)
    }
}
