import XCTest
@testable import StrandImport

/// RouteExporter (GPX/FIT) is validated by ROUND-TRIP through ``ActivityFileImporter``: a route + metadata
/// is exported, then re-parsed, and the decoded track/summary must match. This pins the encoders against
/// the app's own decoders (the same ones that read real Strava/Garmin files), so a byte-layout regression
/// in either format is caught in `swift-packages` CI. The Kotlin twin (`RouteExportTest`) asserts the same.
final class RouteExporterTests: XCTestCase {

    private let route = [
        RoutePoint(lat: 37.334900, lon: -122.009000),
        RoutePoint(lat: 37.335200, lon: -122.008400),
        RoutePoint(lat: 37.335900, lon: -122.007700),
        RoutePoint(lat: 37.336500, lon: -122.006900),
    ]
    private let startTs = 1_723_000_000
    private let endTs = 1_723_001_800 // +30 min

    func testGpxRoundTripsThroughTheImporter() {
        let data = RouteExporter.render(.gpx, route: route, startTs: startTs, endTs: endTs,
                                        sport: "running", distanceM: 1234.5)
        XCTAssertEqual(ActivityFileImporter.detectFormat(data: data), .gpx)
        let a = ActivityFileImporter.parse(data: data, filename: "route.gpx").activity
        XCTAssertNotNil(a)
        XCTAssertEqual(a!.route.count, route.count)
        for i in route.indices {
            XCTAssertEqual(a!.route[i].lat, route[i].lat, accuracy: 1e-5)
            XCTAssertEqual(a!.route[i].lon, route[i].lon, accuracy: 1e-5)
        }
        XCTAssertEqual(Int(a!.start.timeIntervalSince1970), startTs)
        XCTAssertEqual(Int(a!.end.timeIntervalSince1970), endTs)
    }

    func testFitRoundTripsThroughTheImporter() {
        let data = RouteExporter.render(.fit, route: route, startTs: startTs, endTs: endTs,
                                        sport: "cycling", distanceM: 1234.5, energyKcal: 210, avgHr: 142, maxHr: 171)
        XCTAssertEqual(ActivityFileImporter.detectFormat(data: data), .fit)
        let a = ActivityFileImporter.parse(data: data, filename: "route.fit").activity
        XCTAssertNotNil(a)
        XCTAssertEqual(a!.route.count, route.count)
        for i in route.indices {
            XCTAssertEqual(a!.route[i].lat, route[i].lat, accuracy: 1e-5)
            XCTAssertEqual(a!.route[i].lon, route[i].lon, accuracy: 1e-5)
        }
        XCTAssertEqual(a!.sport?.lowercased().contains("cycl"), true)
        XCTAssertEqual(a!.distanceM ?? 0, 1234.5, accuracy: 0.5)
        XCTAssertEqual(a!.energyKcal ?? 0, 210, accuracy: 0.5)
        XCTAssertEqual(a!.avgHr, 142)
        XCTAssertEqual(a!.maxHr, 171)
        XCTAssertEqual(Int(a!.start.timeIntervalSince1970), startTs)
        XCTAssertEqual(Int(a!.end.timeIntervalSince1970), endTs)
    }

    func testFitHasValidHeaderAndCrc() {
        let bytes = [UInt8](RouteExporter.render(.fit, route: route, startTs: startTs, endTs: endTs, sport: "run"))
        XCTAssertEqual(Int(bytes[0]), 12)                  // header size
        XCTAssertEqual(Array(bytes[8...11]), Array(".FIT".utf8)) // ".FIT"
        let dataSize = Int(bytes[4]) | (Int(bytes[5]) << 8) | (Int(bytes[6]) << 16) | (Int(bytes[7]) << 24)
        XCTAssertEqual(bytes.count, 12 + dataSize + 2)     // header + body + 2-byte CRC
        let crc = Int(bytes[bytes.count - 2]) | (Int(bytes[bytes.count - 1]) << 8)
        XCTAssertEqual(RouteExporter.fitCrc(Array(bytes[0..<(bytes.count - 2)])), crc)
    }

    func testFitSemicircleHalfTiesRoundAwayFromZeroOnBothPlatforms() {
        // One-point FIT layout: record data starts at byte 50, then local header (1), timestamp (4),
        // and signed little-endian latitude (4). Exercise exact negative half-ties plus positive controls.
        let semicirclesPerDegree = 2_147_483_648.0 / 180.0
        let targets = [-1.5, -0.5, 0.5, 1.5]
        let expected: [Int32] = [-2, -1, 1, 2]
        let expectedPositionBytes: [[UInt8]] = [
            [0xfe, 0xff, 0xff, 0xff], [0xff, 0xff, 0xff, 0xff],
            [0x01, 0x00, 0x00, 0x00], [0x02, 0x00, 0x00, 0x00],
        ]
        let expectedCrcBytes: [[UInt8]] = [[0xb6, 0xee], [0xda, 0x25], [0x1d, 0xf4], [0xaa, 0xe9]]
        let outputs = targets.map { target -> (Int32, [UInt8], [UInt8]) in
            let point = RoutePoint(lat: target / semicirclesPerDegree, lon: 0)
            let bytes = [UInt8](RouteExporter.buildFit(
                route: [point], startTs: startTs, endTs: endTs, sport: "run"
            ))
            let raw = UInt32(bytes[55]) | (UInt32(bytes[56]) << 8)
                | (UInt32(bytes[57]) << 16) | (UInt32(bytes[58]) << 24)
            return (Int32(bitPattern: raw), Array(bytes[55...58]), Array(bytes.suffix(2)))
        }
        XCTAssertEqual(outputs.map(\.0), expected)
        XCTAssertEqual(outputs.map(\.1), expectedPositionBytes)
        XCTAssertEqual(outputs.map(\.2), expectedCrcBytes)
    }

    func testFitWithoutHrDoesNotFabricateHr() {
        // Regression: the FIT "no HR" case must decode to nil HR. validHr accepts 1...300, so a 0xFF
        // sentinel would be misread as a real HR of 255 — the fields must be OMITTED, not sentinelled.
        let data = RouteExporter.render(.fit, route: route, startTs: startTs, endTs: endTs, sport: "walk")
        let a = ActivityFileImporter.parse(data: data, filename: "x.fit").activity
        XCTAssertNotNil(a)
        XCTAssertNil(a!.avgHr)
        XCTAssertNil(a!.maxHr)
        XCTAssertNil(a!.energyKcal)
    }

    /// A timed route: a fix every 10 s for 2 minutes, climbing 3 m a fix, with heart rate every 5 s.
    private var timed: [TCXExporter.RouteSample] {
        (0...12).map { TCXExporter.RouteSample(ts: startTs + $0 * 10, lat: 37.3349 + Double($0) * 0.0005,
                                               lon: -122.009, altM: 20 + Double($0) * 3) }
    }
    private var hr: [ActivityHRSample] {
        stride(from: 0, through: 120, by: 5).map { ActivityHRSample(ts: startTs + $0, bpm: 130 + $0 / 10) }
    }

    func testTimedFitCarriesRealTimesHeartRateAltitudeAndDistance() throws {
        let data = RouteExporter.render(.fit, route: [], startTs: startTs, endTs: startTs + 120, sport: "running",
                                        distanceM: 667, timed: timed, hr: hr)
        let bytes = [UInt8](data)
        let crc = Int(bytes[bytes.count - 2]) | (Int(bytes[bytes.count - 1]) << 8)
        XCTAssertEqual(RouteExporter.fitCrc(Array(bytes[0..<(bytes.count - 2)])), crc)
        let a = try XCTUnwrap(ActivityFileImporter.parse(data: data, filename: "t.fit").activity)
        XCTAssertEqual(a.gpsPointCount, 13)
        XCTAssertEqual(a.hrSampleCount, 25)          // every 5 s sample, including the ones between fixes
        XCTAssertEqual(a.hrSamples.first?.bpm, 130)
        XCTAssertEqual(a.hrSamples.last?.bpm, 142)
        XCTAssertEqual(try XCTUnwrap(a.ascentM), 36, accuracy: 0.5)
        XCTAssertEqual(Int(a.start.timeIntervalSince1970), startTs)
        XCTAssertEqual(Int(a.end.timeIntervalSince1970), startTs + 120)
    }

    func testTimedGpxCarriesElevationAndHeartRate() throws {
        let data = RouteExporter.render(.gpx, route: [], startTs: startTs, endTs: startTs + 120, sport: "running",
                                        timed: timed, hr: hr)
        let xml = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(xml.contains("xmlns:gpxtpx="))
        let a = try XCTUnwrap(ActivityFileImporter.parse(data: data, filename: "t.gpx").activity)
        XCTAssertEqual(a.gpsPointCount, 13)
        XCTAssertEqual(a.hrSampleCount, 13)          // GPX has no point without a position
        XCTAssertEqual(try XCTUnwrap(a.ascentM), 36, accuracy: 0.5)
        XCTAssertEqual(Int(a.end.timeIntervalSince1970), startTs + 120)
    }

    func testHeartRateOnlyFitCarriesTheSamples() throws {
        let data = RouteExporter.render(.fit, route: [], startTs: startTs, endTs: startTs + 120, sport: "strength",
                                        hr: hr)
        let a = try XCTUnwrap(ActivityFileImporter.parse(data: data, filename: "h.fit").activity)
        XCTAssertEqual(a.hrSampleCount, 25)
        XCTAssertEqual(a.gpsPointCount, 0)
    }

    private var power: [TCXExporter.SensorSample] {
        stride(from: 0, through: 120, by: 3).map { TCXExporter.SensorSample(ts: startTs + $0, value: 240 + $0) }
    }
    private var cadence: [TCXExporter.SensorSample] {
        stride(from: 0, through: 120, by: 10).map { TCXExporter.SensorSample(ts: startTs + $0, value: 86) }
    }

    func testFitWithPowerAndCadenceStillDecodesEveryOtherField() throws {
        let data = RouteExporter.render(.fit, route: [], startTs: startTs, endTs: startTs + 120, sport: "running",
                                        timed: timed, hr: hr, power: power, cadence: cadence)
        let bytes = [UInt8](data)
        let crc = Int(bytes[bytes.count - 2]) | (Int(bytes[bytes.count - 1]) << 8)
        XCTAssertEqual(RouteExporter.fitCrc(Array(bytes[0..<(bytes.count - 2)])), crc)
        let a = try XCTUnwrap(ActivityFileImporter.parse(data: data, filename: "p.fit").activity)
        XCTAssertEqual(a.gpsPointCount, 13)
        XCTAssertEqual(a.route.first?.lat ?? 0, 37.3349, accuracy: 1e-5)
        XCTAssertEqual(a.route.last?.lat ?? 0, 37.3409, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(a.ascentM), 36, accuracy: 0.5)
        XCTAssertEqual(a.hrSamples.first?.bpm, 130)
        XCTAssertEqual(a.hrSamples.last?.bpm, 142)
        XCTAssertEqual(Int(a.end.timeIntervalSince1970), startTs + 120)
        // The last power reading (360 W) is in the file as a little-endian u16.
        XCTAssertTrue(bytes.windowed(2).contains([0x68, 0x01]))
    }

    func testGpxCarriesCadenceButNoPower() {
        let xml = String(decoding: RouteExporter.render(.gpx, route: [], startTs: startTs, endTs: startTs + 120,
                                                        sport: "running", timed: timed, hr: hr,
                                                        power: power, cadence: cadence), as: UTF8.self)
        XCTAssertTrue(xml.contains("<gpxtpx:cad>86</gpxtpx:cad>"))
        XCTAssertFalse(xml.lowercased().contains("power"))
        XCTAssertFalse(xml.lowercased().contains("watts"))
    }

    /// The session messages of a FIT file in order: (sport, first_lap_index) by walking every record.
    private func sessions(_ data: Data) -> [(sport: Int, firstLap: Int?)] {
        let b = [UInt8](data)
        var defs: [Int: (global: Int, fields: [(num: Int, size: Int)])] = [:]
        var out: [(Int, Int?)] = []
        var i = Int(b[0])
        while i < b.count - 2 {
            let header = Int(b[i]); i += 1
            let local = header & 0x0F
            if header & 0x40 != 0 {
                let global = Int(b[i + 2]) | Int(b[i + 3]) << 8
                let n = Int(b[i + 4]); i += 5
                defs[local] = (global, (0..<n).map { (Int(b[i + $0 * 3]), Int(b[i + $0 * 3 + 1])) })
                i += n * 3
            } else {
                let def = defs[local]!
                var sport = -1, firstLap: Int?
                for f in def.fields {
                    if f.num == 5 { sport = Int(b[i]) }
                    if f.num == 25 { firstLap = Int(b[i]) | Int(b[i + 1]) << 8 }
                    i += f.size
                }
                if def.global == 18 { out.append((sport, firstLap)) }
            }
        }
        return out
    }

    func testMultisportFitHasOneSessionPerLegWithItsOwnSport() throws {
        // A 2-minute brick: 40 s swim, 20 s transition, 60 s bike.
        let legs = [RouteExporter.Leg(startTs: startTs, endTs: startTs + 40, sport: "Swimming"),
                    RouteExporter.Leg(startTs: startTs + 40, endTs: startTs + 60, sport: "Transition"),
                    RouteExporter.Leg(startTs: startTs + 60, endTs: startTs + 120, sport: "Cycling")]
        let data = RouteExporter.render(.fit, route: [], startTs: startTs, endTs: startTs + 120, sport: "Workout",
                                        energyKcal: 120, timed: timed, hr: hr, legs: legs)
        let bytes = [UInt8](data)
        let crc = Int(bytes[bytes.count - 2]) | (Int(bytes[bytes.count - 1]) << 8)
        XCTAssertEqual(RouteExporter.fitCrc(Array(bytes[0..<(bytes.count - 2)])), crc)
        let s = sessions(data)
        XCTAssertEqual(s.map(\.sport), [5, 3, 2])
        XCTAssertEqual(s.map(\.firstLap), [0, 1, 2])
        // The importer still reads the whole file: every heart-rate sample and the route.
        let a = try XCTUnwrap(ActivityFileImporter.parse(data: data, filename: "brick.fit").activity)
        XCTAssertEqual(a.hrSampleCount, 25)
        XCTAssertEqual(a.gpsPointCount, 13)
    }

    func testSingleSportFitHasOneSessionWithoutLapIndex() {
        let s = sessions(RouteExporter.render(.fit, route: route, startTs: startTs, endTs: endTs, sport: "running"))
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s.first?.sport, 1)
        XCTAssertNil(s.first?.firstLap)
    }

    func testLegacyGpxDeclaresNoExtensionNamespace() {
        let xml = String(decoding: RouteExporter.render(.gpx, route: route, startTs: startTs, endTs: endTs,
                                                        sport: "run"), as: UTF8.self)
        XCTAssertFalse(xml.contains("gpxtpx"))
        XCTAssertFalse(xml.contains("<ele>"))
    }

    func testInterpolatedTimesSpanTheWindow() {
        let t = RouteExporter.interpolatedTimes(5, 1000, 2000)
        XCTAssertEqual(t.first, 1000)
        XCTAssertEqual(t.last, 2000)
        XCTAssertEqual(t[2], 1500)
        XCTAssertEqual(RouteExporter.interpolatedTimes(1, 500, 900), [500])
    }

    func testIsoMatchesTheKotlinInstantFormat() {
        // Kotlin's Instant.ofEpochSecond(1_723_000_000).toString() == "2024-08-07T03:06:40Z".
        XCTAssertEqual(RouteExporter.iso(1_723_000_000), "2024-08-07T03:06:40Z")
        XCTAssertEqual(RouteExporter.iso(0), "1970-01-01T00:00:00Z")
    }

    func testCanonicalSportCollapsesAliases() {
        XCTAssertEqual(RouteExporter.canonicalSport("Running"), "run")
        XCTAssertEqual(RouteExporter.canonicalSport("bike"), "cycle")
        XCTAssertEqual(RouteExporter.canonicalSport("Walking"), "walk")
        XCTAssertEqual(RouteExporter.canonicalSport(nil), "other")
    }
}

private extension Array where Element == UInt8 {
    func windowed(_ n: Int) -> [[UInt8]] {
        count < n ? [] : (0...(count - n)).map { Array(self[$0..<($0 + n)]) }
    }
}
