import XCTest
@testable import StrandAnalytics

final class VoiceCuesTests: XCTestCase {
    func testSpeaksOnceAtEachKilometreWithThatSplitsPace() throws {
        var c = VoiceCues(interval: .km)
        XCTAssertNil(c.progress(meters: 990, seconds: 300, bpm: 150))
        let first = try XCTUnwrap(c.progress(meters: 1_000, seconds: 302, bpm: 151))
        XCTAssertEqual(VoiceCues.text(first),
                       "One kilometre. Time, five oh two. Pace, five oh two per kilometre. Heart rate, one fifty-one.")
        XCTAssertNil(c.progress(meters: 1_400, seconds: 420, bpm: 150))
        // Second km took 280 s.
        let second = try XCTUnwrap(c.progress(meters: 2_000, seconds: 582, bpm: nil))
        XCTAssertEqual(VoiceCues.text(second), "Two kilometres. Time, nine forty-two. Pace, four forty per kilometre.")
    }

    func testHalfMileInMiles() throws {
        var c = VoiceCues(interval: .halfMile, includeHeartRate: false)
        let line = try XCTUnwrap(c.progress(meters: 805, seconds: 240, bpm: 140))
        XCTAssertEqual(VoiceCues.text(line), "Half a mile. Time, four minutes. Pace, eight minutes per mile.")
    }

    func testAGpsJumpPastTwoSplitsSpeaksOnceForTheLatest() throws {
        var c = VoiceCues(interval: .halfKm)
        XCTAssertEqual(VoiceCues.text(try XCTUnwrap(c.progress(meters: 1_020, seconds: 300, bpm: nil))).prefix(14), "One kilometre.")
        XCTAssertNil(c.progress(meters: 1_100, seconds: 320, bpm: nil))
    }

    func testTimeWords() {
        func say(_ s: Double) -> String { VoiceCues.time(s).map(\.text).joined(separator: " ") }
        XCTAssertEqual(say(42), "forty-two seconds")
        XCTAssertEqual(say(60), "one minute")
        XCTAssertEqual(say(305), "five oh five")
        XCTAssertEqual(say(3_840), "one hour four minutes")
        XCTAssertEqual(VoiceCues.heartRate(105).text, "one oh five.")
        XCTAssertEqual(VoiceCues.heartRate(98).text, "ninety-eight.")
        XCTAssertEqual(VoiceCues.distance(12.5, imperial: false).text, "Twelve and a half kilometres.")
    }

    /// Every clip a line can use exists in the list, and ids are unique.
    func testEveryLineUsesKnownClipsOnly() {
        let ids = Set(VoiceCues.allClips.map(\.id))
        XCTAssertEqual(ids.count, VoiceCues.allClips.count)
        var c = VoiceCues(interval: .halfKm)
        for i in 1...200 {
            guard let line = c.progress(meters: Double(i) * 500, seconds: Double(i) * 151, bpm: 90 + i % 100) else { continue }
            for clip in line.flatMap({ $0 }) { XCTAssertTrue(ids.contains(clip.id), clip.id) }
        }
    }

    /// The recorded clips' manifest in Tools/voice-cues matches ``VoiceCues/allClips``. Set
    /// VOICE_CUES_WRITE=1 to rewrite it after changing the wording, then re-record with render.py.
    func testManifestMatchesTheRecordings() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../Tools/voice-cues/clips.json").standardized
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let current = try encoder.encode(VoiceCues.allClips)
        if ProcessInfo.processInfo.environment["VOICE_CUES_WRITE"] == "1" {
            try current.write(to: url)
            return
        }
        XCTAssertEqual(try Data(contentsOf: url), current, "Run with VOICE_CUES_WRITE=1, then re-record the clips.")
    }
}
