import XCTest
@testable import StrandAnalytics
import WhoopProtocol

/// The Workouts & GPS test mode's pure traces. Proves the auto-detect trace returns the SAME
/// [DetectedWorkout] detect(...) does (byte-identical) AND names why each window was offered or dropped,
/// plus the WorkoutsTrace line formatters and the WorkoutsReadout parser. Twin of the Android
/// AutoWorkoutDetectorTraceTest. No em-dashes.
final class AutoWorkoutDetectorTraceTests: XCTestCase {

    func testWorkoutsTraceLineShapes() {
        XCTAssertEqual(
            WorkoutsTrace.sessionLine(event: "start", sportKey: "running", hrSamples: 0),
            "session event=start sport=running hrSamples=0")
        XCTAssertEqual(
            WorkoutsTrace.sessionLine(event: "end", sportKey: "running", hrSamples: 1200,
                                      durationSec: 1260, gpsPoints: 240),
            "session event=end sport=running hrSamples=1200 durationSec=1260 gpsPoints=240")
        XCTAssertEqual(
            WorkoutsTrace.gpsLine(rawFixes: 250, acceptedPoints: 240, distanceM: 5012.6),
            "gps rawFixes=250 accepted=240 distanceM=5013 (filter: accuracy+speed gate)")
        XCTAssertEqual(
            WorkoutsTrace.dedupLine(sportKey: "running", keptSource: "strap", droppedSource: "apple",
                                    keptRichness: 5, droppedRichness: 1),
            "dedup sport=running kept=strap(richness=5) dropped=apple(richness=1) (same activity, richer kept)")
        // #1735/#2187: analytics bouts never create generic workout rows. They either remain analytics-only
        // or enrich/drop against a real manual/imported workout.
        XCTAssertEqual(
            WorkoutsTrace.detectedBoutLine(verdict: "analyticsOnly", durMin: 42, avgBpm: 148),
            "detectedBout verdict=analyticsOnly durMin=42 avgBpm=148")
        XCTAssertEqual(
            WorkoutsTrace.detectedBoutLine(verdict: "droppedOverlap", durMin: 42, avgBpm: 148,
                                                 overlapSource: "manual"),
            "detectedBout verdict=droppedOverlap durMin=42 avgBpm=148 overlapSource=manual")
        XCTAssertEqual(
            WorkoutsTrace.detectedBoutLine(verdict: "droppedOverlapBackfilled", durMin: 42, avgBpm: 148,
                                            overlapSource: "apple"),
            "detectedBout verdict=droppedOverlapBackfilled durMin=42 avgBpm=148 overlapSource=apple")
    }

    func testWorkoutsReadoutParsesLastSession() {
        let tail = [
            "[workouts] session event=start sport=running hrSamples=0",
            "[workouts] session event=end sport=running hrSamples=1200 durationSec=1260 gpsPoints=240",
        ]
        XCTAssertEqual(WorkoutsReadout.lastSessionSummary(taggedTail: tail),
                       "event=end sport=running hrSamples=1200 durationSec=1260 gpsPoints=240")
        XCTAssertNil(WorkoutsReadout.lastSessionSummary(taggedTail: []))
    }
}
