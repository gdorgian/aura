#if os(iOS)
import StrandAnalytics
import WhoopStore
import XCTest
@testable import NOOP_Staging

final class NoopYouHighlightsTests: XCTestCase {
    private typealias Mark = NoopHighlights.Mark
    private let km5 = BestEfforts.Family.run.distances[3]

    private func effort(_ seconds: Double, _ start: Int) -> NoopBestEffortsStore.Entry {
        .init(family: .run, distance: km5, seconds: seconds, sessionStart: start, sport: "Running")
    }

    /// A shorter period shows the best inside it, never the all-time best with an older date.
    func testEachPeriodHasItsOwnBest() {
        let day = 86_400
        let ranked = [NoopBestEffortsStore.key(.run, km5): [effort(1_200, 10 * day), effort(1_300, 100 * day)]]
        let far: [BestEfforts.Family: [NoopBestEffortsStore.Longest]] = [.run: [.init(meters: 21_000, sessionStart: 10 * day), .init(meters: 9_000, sessionStart: 100 * day)]]
        let steps = [Mark(value: 30_000, start: 10 * day), Mark(value: 12_000, start: 99 * day), Mark(value: 12_000, start: 100 * day)]
        func build(_ since: Int) -> NoopHighlights {
            NoopHighlightsModel.build(since: since, sessions: [], sets: [:], ranked: ranked, distances: far, steps: steps)
        }
        XCTAssertEqual(build(0).runs.map(\.seconds), [1_200])
        XCTAssertEqual(build(0).longestRun, Mark(value: 21_000, start: 10 * day))
        XCTAssertEqual(build(90 * day).runs.map(\.seconds), [1_300])
        XCTAssertEqual(build(90 * day).longestRun, Mark(value: 9_000, start: 100 * day))
        XCTAssertEqual(build(90 * day).steps, Mark(value: 12_000, start: 99 * day), "the first of two equal days holds it")
        XCTAssertTrue(build(200 * day).isEmpty)
    }

    func testYouShowsOneRecordOfEachKind() {
        func time(_ index: Int, _ start: Int) -> NoopHighlights.Effort {
            .init(family: .run, distance: BestEfforts.Family.run.distances[index], seconds: 100, start: start)
        }
        var shown = NoopHighlights()
        shown.runs = [time(0, 50), time(1, 80), time(3, 80)]
        shown.longestRun = Mark(value: 14_200, start: 60)
        shown.steps = Mark(value: 21_864, start: 99)
        XCTAssertEqual(shown.newest.map(\.id), ["time", "longest", "steps"], "steps fill the last place, however new")
        guard case let .time(first) = shown.newest[0] else { return XCTFail("a run time first") }
        XCTAssertEqual(first.distance.meters, 5_000, "of two from one run, the longer distance")
        shown.rides = [.init(family: .ride, distance: BestEfforts.Family.ride.distances[0], seconds: 900, start: 70)]
        XCTAssertEqual(shown.newest.map(\.id), ["time", "ride", "longest"])
        XCTAssertEqual(NoopHighlights().newest, [])
    }

    func testFiguresFollowTheUnits() {
        let run = NoopHighlights.Effort(family: .run, distance: km5, seconds: 1_458, start: 0)
        XCTAssertEqual(NoopHighlightText.pace(run, .metric), "4:52 /km")
        XCTAssertEqual(NoopHighlightText.pace(run, .imperial), "7:49 /mi")
        XCTAssertEqual(NoopHighlights.Period.all.start(Date()), 0)
    }
}
#endif
