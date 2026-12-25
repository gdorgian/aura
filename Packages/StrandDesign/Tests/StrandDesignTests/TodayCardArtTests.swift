import SwiftUI
import XCTest
@testable import StrandDesign

final class TodayCardArtTests: XCTestCase {
    func testSystemCardsStayQuiet() {
        XCTAssertNil(NoopTodayCard.system.art)
    }

    func testEachFamilyGetsItsPicture() {
        XCTAssertEqual(NoopTodayCard.bodyAgeReady.art, .reveal(symbol: nil), "the number stays hidden")
        XCTAssertEqual(NoopTodayCard.planCheckIn(symbol: "calendar").art, .reveal(symbol: "calendar"))
        for night: NoopTodayCard in [.dayEndsAtSleep, .nightsLearned, .longNight, .alarmReminder, .eveningLog, .windDown] {
            XCTAssertEqual(night.art, .night)
        }
        XCTAssertEqual(NoopTodayCard.travelOffer(home: true).art, .flight(symbol: "house.fill"))
        XCTAssertEqual(NoopTodayCard.travelOffer(home: false).art, .flight(symbol: "airplane"))
        XCTAssertEqual(NoopTodayCard.jetLagStep(symbol: "sun.max.fill").art, .flight(symbol: "sun.max.fill"))
        XCTAssertEqual(NoopTodayCard.jetLagStep(symbol: nil).art, .flight(symbol: "airplane"))
        XCTAssertEqual(NoopTodayCard.weatherPlace.art, .weather)
        XCTAssertEqual(NoopTodayCard.themes.art, .themes)
        XCTAssertEqual(NoopTodayCard.supplements([.red, .blue, .green, .white], powder: false).art, .capsules([.red, .blue, .green]))
        XCTAssertEqual(NoopTodayCard.supplements([.red], powder: true).art, .powder)
    }

    func testTheDaysMomentsShowTheirNumber() {
        XCTAssertEqual(NoopTodayCard.waterPace(fraction: 1.4, drank: "2.1 L").art, .gauge(fraction: 1, value: "2.1 L", symbol: "drop.fill"))
        XCTAssertEqual(NoopTodayCard.caffeineCutoff("15:00").art, .gauge(fraction: nil, value: "15:00", symbol: "cup.and.saucer.fill"))
        XCTAssertEqual(tiles(.workoutSoon(symbol: "figure.run", start: "18:00")).first, .init(symbol: "figure.run", text: "18:00"))
    }

    private func tiles(_ card: NoopTodayCard) -> [NoopCardArt.Tile] {
        if case .activity(let tiles)? = card.art { return tiles }
        return []
    }

    func testASpottedActivityShowsWhatWasMeasured() {
        XCTAssertEqual(tiles(.spottedActivity(symbol: "figure.run", start: "08:12", kcal: 411.6, avgHr: 148, minutes: 42)),
                       [.init(symbol: "figure.run", text: "08:12"), .init(symbol: "flame.fill", text: "412"),
                        .init(symbol: "heart.fill", text: "148")])
        XCTAssertEqual(tiles(.spottedActivity(symbol: "figure.run", start: "08:12", kcal: nil, avgHr: 0, minutes: 0)),
                       [.init(symbol: "figure.run", text: "08:12"), .init(symbol: "timer", text: "1")],
                       "no zero that reads as real")
        XCTAssertEqual(tiles(.activitiesToReview(count: 3)).first?.text, "3")
        XCTAssertNil(tiles(.busyHour(start: "10:00", stepsPerMin: 60, avgHr: nil)).last?.text)
    }

    private func gauge(_ card: NoopTodayCard) -> (fraction: Double?, value: String?, symbol: String)? {
        if case .gauge(let fraction, let value, let symbol)? = card.art { return (fraction, value, symbol) }
        return nil
    }

    func testTheGaugeShowsTheRealNumber() throws {
        let food = try XCTUnwrap(gauge(.foodLogged(kcal: 900, goal: 1800)))
        XCTAssertEqual(food.fraction, 0.5)
        XCTAssertEqual(food.value, "900")
        XCTAssertEqual(gauge(.foodLogged(kcal: 2500, goal: 2000))?.fraction, 1)
        let noGoal = try XCTUnwrap(gauge(.foodLogged(kcal: 900, goal: nil)))
        XCTAssertNil(noGoal.fraction, "no goal, no place on the gauge")
        XCTAssertNil(try XCTUnwrap(gauge(.weighIn(last: nil))).value)

        let up = try XCTUnwrap(gauge(.maintenanceMoved(from: 500, to: 650)))
        XCTAssertEqual(try XCTUnwrap(up.fraction), 0.65, accuracy: 1e-9)
        XCTAssertEqual(up.symbol, "arrow.up.right")
        let down = try XCTUnwrap(gauge(.maintenanceMoved(from: 900, to: 100)))
        XCTAssertEqual(try XCTUnwrap(down.fraction), 0.05, accuracy: 1e-9)
        XCTAssertEqual(down.symbol, "arrow.down.right")
    }
}
