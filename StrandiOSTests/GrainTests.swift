import MapKit
import StrandAnalytics
import XCTest
@testable import NOOP_Staging

private extension NoopSay {
    /// Readings hold no-break spaces, so they stay on one line.
    var words: String { plain.replacingOccurrences(of: "\u{00A0}", with: " ") }
}

/// Sand is the same grains every time, and the sentences follow the readings.
final class GrainTests: XCTestCase {
    // MARK: Sand

    private var pictures: [NoopSandPicture] {
        let ramp = NoopSandRamp(0xB373E2, 0x6F40B8), parts = [NoopSandPart(to: 400, color: 0xEE6385), NoopSandPart(from: 400, to: 1000, color: 0x6DCB6E)]
        return [.bar(width: 120, height: 14, fill: 140, ramp: ramp, zone: 500...600, lit: false, seed: 7),
                .column(width: 28, height: 40, ramp: ramp, strength: 100, seed: 7), .band(width: 200, parts: parts, seed: 7),
                .stream(width: 200, height: 120, stages: [0, 1, 1, 3, 2, 1, 0], tints: [0xFFFFFF, 0x9B86F0, 0xD6CCFF, 0x8250C8]),
                .lane(width: 120, height: 14, parts: parts, ground: true, seed: 7), .cloud(width: 200, zone: 300...700, middle: 500, seed: 7),
                .cone(width: 200, low: 0xFFFFFF, medium: 0xF2CE5C, high: 0xEE6385, lit: 1), .curve(width: 120, height: 80, heights: [100, 500, nil, 900, 300], parts: [], thin: false),
                .drift(width: 120, from: 500, to: 800, color: 0x6DCB6E, seed: 7), .ruler(width: 120, color: 0xC8C8CC), .heap(width: 100, count: 800, most: 900, color: 0xE6E6E6, seed: 7),
                .routes(width: 100, height: 60, lines: [[.init(x: 5, y: 5), .init(x: 80, y: 50)]], color: 0x79B2EE), .weave(side: 100, strands: [0x84D49A, 0xEE6385])]
    }

    func testTheSameSeedGivesTheSameGrains() throws {
        for picture in pictures {
            let first = try XCTUnwrap(picture.draw()?.dataProvider?.data as Data?), again = try XCTUnwrap(picture.draw()?.dataProvider?.data as Data?)
            XCTAssertEqual(first, again, "\(picture)")
            XCTAssertTrue(first.contains { $0 != 0 }, "\(picture)")
        }
        let other = NoopSandPicture.column(width: 28, height: 40, ramp: NoopSandRamp(0xB373E2, 0x6F40B8), strength: 100, seed: 8)
        XCTAssertNotEqual(pictures[1].draw()?.dataProvider?.data as Data?, other.draw()?.dataProvider?.data as Data?)
    }

    @MainActor func testTheStoreKeepsAPictureAndHasALimit() async throws {
        let store = NoopSandStore(limit: 4_000_000), picture = pictures[0]
        XCTAssertNil(store.image(picture))
        let drawn = await store.drawn(picture)
        XCTAssertNotNil(drawn)
        XCTAssertTrue(store.image(picture) === drawn)
        XCTAssertLessThanOrEqual(NoopSandStore.limit, 24 * 1024 * 1024)
    }

    func testALineIsReadOffBetweenItsPointsAndBreaksWhereNothingWasRead() {
        let points: [(x: Double, y: Double, starts: Bool)] = [(0.2, 0, true), (0.4, 1, false), (0.6, 0.5, true), (1, 0.5, false)]
        XCTAssertEqual(NoopKitSandLine.heights(points, count: 11), [nil, nil, 0, 500, 1000, nil, 500, 500, 500, 500, 500])
        XCTAssertEqual(NoopKitSandLine.heights([], count: 3), [nil, nil, nil])
    }

    func testRoutesLieOnThePictureAsOnTheMap() {
        let region = MKCoordinateRegion(center: .init(latitude: 0, longitude: 20), span: .init(latitudeDelta: 0.1, longitudeDelta: 0.1))
        let near: [CLLocationCoordinate2D] = [.init(latitude: 0.05, longitude: 20), .init(latitude: 0, longitude: 20.05)], far = [CLLocationCoordinate2D(latitude: 5, longitude: 20)]
        XCTAssertEqual(NoopHeatmapStore.points([near, far], region: region, width: 200, height: 100), [[.init(x: 100, y: 0), .init(x: 150, y: 50)]])
    }

    func testAMarkerStandsInItsZone() throws {
        let zones: [Range<Double>] = [0..<50, 50..<100, 100..<1e9]
        let place = try XCTUnwrap(NoopKitMarker.place(75, zones))
        XCTAssertEqual(place.zone, 1)
        XCTAssertEqual(place.part, 0.5)
        XCTAssertEqual(NoopKitMarker.place(400, zones)?.part, 0.5)
        XCTAssertNil(NoopKitMarker.place(-1, zones))
    }

    // MARK: The day

    private func day(_ change: (inout NoopDaySentence) -> Void = { _ in }) -> NoopDaySentence {
        var day = NoopDaySentence(asleep: 452, need: 440, sleep: 86, recovery: 72, gap: nil, hrv: 66, hrvSide: .above, isToday: true, isFirst: false)
        change(&day)
        return day
    }

    /// As `words` gives it: with plain spaces.
    private func plain(_ minutes: Double) -> String { NoopRestRecord.duration(minutes).replacingOccurrences(of: "\u{00A0}", with: " ") }
    private var slept: String { plain(452) }

    func testAUsualDay() {
        XCTAssertEqual(day().say.words, "You slept \(slept), enough to cover your need. Sleep is 86, recovery 72%. HRV is 66 ms, above your normal.")
        XCTAssertEqual(day { $0.need = 480 }.say.words, "You slept \(slept), \(plain(28)) short of your need. Sleep is 86, recovery 72%. HRV is 66 ms, above your normal.")
        XCTAssertEqual(day { $0.need = nil }.say.words, "You slept \(slept). Sleep is 86, recovery 72%. HRV is 66 ms, above your normal.")
    }

    func testTheReadingsHaveTheirColours() {
        XCTAssertEqual(day().say.runs.compactMap(\.tint), [.sleep, .sleep, .high, .plain])
        XCTAssertEqual(day { $0.recovery = 50 }.say.runs.compactMap(\.tint)[2], .medium)
        XCTAssertEqual(day { $0.recovery = 28 }.say.runs.compactMap(\.tint)[2], .low)
        // What VoiceOver reads holds none of the marks.
        XCTAssertNil(day().say.words.rangeOfCharacter(from: CharacterSet(charactersIn: "\u{E000}\u{E001}[]")))
    }

    func testHRVWithoutARangeClaimsNoNormal() {
        XCTAssertTrue(day { $0.hrvSide = .unknown }.say.words.hasSuffix("HRV is 66 ms."))
        XCTAssertTrue(day { $0.hrv = nil }.say.words.hasSuffix("recovery 72%."))
    }

    func testNoSleep() {
        let none = day { $0.asleep = nil; $0.sleep = nil; $0.recovery = nil; $0.hrv = nil }
        XCTAssertEqual(none.say.words, "No sleep recorded last night, so sleep and recovery have no score today.")
        var past = none
        past.isToday = false
        XCTAssertEqual(past.say.words, "No sleep recorded that night, so sleep and recovery have no score.")
    }

    func testNoBeatTiming() {
        let none = day { $0.recovery = nil; $0.hrv = nil; $0.gap = .noBeatTiming }
        XCTAssertEqual(none.say.words, "You slept \(slept), enough to cover your need. Sleep is 86. No beat timing last night, so recovery has no score.")
        var past = none
        past.isToday = false
        XCTAssertTrue(past.say.words.hasSuffix("No beat timing that night, so recovery has no score."))
    }

    func testCalibratingAndTheFirstDay() {
        let early = day { $0.recovery = nil; $0.gap = .calibrating(2, of: 4); $0.hrv = nil }
        XCTAssertTrue(early.say.words.hasSuffix("Recovery is calibrating: 2 of 4 nights."))
        let first = day { $0.asleep = nil; $0.sleep = nil; $0.recovery = nil; $0.hrv = nil; $0.isFirst = true }
        XCTAssertEqual(first.say.words, "No night recorded yet. Sleep has a score after your first night, recovery after four nights.")
        // What the sentence promises is the scorer's own number.
        XCTAssertEqual(Baselines.minNightsSeed, 4)
    }

    // MARK: The other pages

    func testThePagesSayTheirFigures() {
        XCTAssertEqual(NoopPageSentence.strain(0.3, text: "6.3", outOf: "21", target: 0.5...0.6, targetText: "10.5 – 12.6").words, "Strain is 6.3 of 21, below your target of 10.5–12.6.")
        XCTAssertEqual(NoopPageSentence.strain(0.55, text: "11.5", outOf: "21", target: nil, targetText: nil).words, "Strain is 11.5 of 21.")
        XCTAssertEqual(NoopPageSentence.strain(nil, text: nil, outOf: "21", target: nil, targetText: nil).words, "No strain recorded for this day.")
        XCTAssertEqual(NoopPageSentence.recovery(72, hrv: 5, resting: -2, gap: nil).words, "Recovery is 72%. HRV is 5 ms over your normal. Resting heart rate is 2 bpm under it.")
        // Without HRV there is no normal the resting heart rate's "it" could be.
        XCTAssertEqual(NoopPageSentence.recovery(72, hrv: nil, resting: -2, gap: nil).words, "Recovery is 72%.")
        XCTAssertEqual(NoopPageSentence.stress(1.4, text: "1.4").words, "Stress is 1.4, medium.")
        XCTAssertEqual(NoopPageSentence.stress(nil, text: "—").words, "No stress reading yet.")
        XCTAssertNil(NoopPageSentence.vitals(inside: 0, of: 0, out: nil))
        XCTAssertEqual(NoopPageSentence.vitals(inside: 4, of: 5, out: (name: "Breathing rate", value: "16.8", above: true))?.words,
                       "4 of 5 signals are in your normal zone. Breathing rate is 16.8, above your normal.")
        XCTAssertEqual(NoopPageSentence.food(eaten: 640, goal: 800, protein: 112, proteinGoal: 140).words, "You ate 640 kcal, 160 left of 800. Protein is 112 g, 28 g short of your goal.")
        XCTAssertEqual(NoopPageSentence.food(eaten: 0, goal: 800, protein: nil, proteinGoal: nil).words, "Nothing eaten is logged for this day.")
        XCTAssertEqual(NoopPageSentence.fitness(week: 125, sessions: 1, today: 0).words, "\(plain(125)) this week in 1 session.")
        XCTAssertEqual(NoopPageSentence.fitness(week: 0, sessions: 0, today: 0).words, "No training recorded this week yet.")
    }
}
