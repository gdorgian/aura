import XCTest
import Foundation
@testable import StrandAnalytics
import WhoopProtocol

/// Replays a wearer's exported strap streams through `ActivityBoutDetector` the way the app scans them
/// (36-hour windows as data arrives), so a detector change can be scored against real labels before it
/// ships. Skipped unless `DETECTION_REPLAY_IN` names an export (made by the private study's
/// `export_replay.py`); the bouts found go to `DETECTION_REPLAY_OUT`. No wearer data lives in the repo.
final class DetectionReplayTests: XCTestCase {
    private struct Input: Decodable {
        let hr: [[Double]]
        let gravity: [[Double?]]
        let steps: [[Double?]]
        let sleep: [[Int]]
        let resting: Double
        let maxBpm: Double
    }

    func testReplay() throws {
        let env = ProcessInfo.processInfo.environment
        guard let inPath = env["DETECTION_REPLAY_IN"], let outPath = env["DETECTION_REPLAY_OUT"] else {
            throw XCTSkip("set DETECTION_REPLAY_IN and DETECTION_REPLAY_OUT to replay an export")
        }
        let input = try JSONDecoder().decode(Input.self, from: Data(contentsOf: URL(fileURLWithPath: inPath)))
        let hr = input.hr.map { (ts: Int($0[0]), bpm: Int($0[1])) }
        let gravity = input.gravity.map { g in
            GravitySample(ts: Int(g[0]!), x: g[1]!, y: g[2]!, z: g[3]!, dynAccel: g[4] ?? nil)
        }
        let motionAll = AutoWorkoutDetector.motionPoints(gravity).map { (ts: $0.ts, intensity: $0.intensity) }
        let stepsAll = input.steps.map { (ts: Int($0[0]!), counter: Int($0[1]!), activityClass: $0[2].map { Int($0) }) }
        let sleep = input.sleep.map { ActivityBoutDetector.Span(startSec: $0[0], endSec: $0[1]) }

        guard let first = hr.first?.ts, let last = hr.last?.ts else { return }
        // The app scans the last 36 hours each time new data lands; a 6-hour step is close to that cadence.
        var found: [String: ActivityBoutDetector.Bout] = [:]
        var end = first + 36 * 3600
        while end < last + 6 * 3600 {
            let from = end - 36 * 3600
            func slice<T>(_ a: [T], _ ts: (T) -> Int) -> [T] { a.filter { ts($0) >= from && ts($0) < end } }
            let bouts = ActivityBoutDetector.detect(
                hr: slice(hr, { $0.ts }), restingBpm: input.resting, maxBpm: input.maxBpm,
                motion: slice(motionAll, { $0.ts }), steps: slice(stepsAll, { $0.ts }), sleep: sleep)
            for b in bouts where min(last, end) - b.endSec >= 12 * 60 {   // settled, as the app waits
                // The same session seen by two windows: keep one, keyed by its start minute.
                found["\(b.startSec / 600)"] = found["\(b.startSec / 600)"] ?? b
            }
            end += 6 * 3600
        }
        let out = found.values.sorted { $0.startSec < $1.startSec }.map {
            ["start": $0.startSec, "end": $0.endSec, "avgBpm": $0.avgBpm, "peakBpm": $0.peakBpm,
             "trimp": Int($0.trimp), "sport": $0.sport.rawValue, "reason": $0.reason,
             "light": $0.light, "stepsPerMin": $0.stepsPerMin ?? -1,
             "unsure": ActivityBoutDetector.isUnsure($0, stepsLine: PersonalStepsLine.defaultLine)] as [String: Any]
        }
        try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted])
            .write(to: URL(fileURLWithPath: outPath))
        print("replay: \(out.count) bouts")
    }
}
