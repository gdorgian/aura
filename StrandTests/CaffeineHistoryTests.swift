import XCTest
import WhoopStore
@testable import NOOP_Staging

/// A11 (accuracy audit, 19 Dec 2026): Svea reads caffeine from the day log for the whole range asked, and one
/// drink is one dose everywhere. A dose nobody gave stays unknown.
@MainActor
final class CaffeineHistoryTests: XCTestCase {

    override func setUp() {
        super.setUp()
        CaffeineLogStore.shared.clearAll()
    }

    override func tearDown() {
        CaffeineLogStore.shared.clearAll()
        super.tearDown()
    }

    private func coffee(_ id: String, at: Int, mg: Double?) -> LogEntryRow {
        LogEntryRow(id: id, deviceId: LogBook.deviceId, item: "coffee",
                    day: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(at))), start: at, amount: mg,
                    unit: mg == nil ? nil : "mg", source: "tap", createdAt: at)
    }

    /// A11.1: a week of coffees, the oldest 167 hours back, all read back after the short list forgot them.
    func testSveaReadsTheWholeWeekFromTheLog() async throws {
        let store = try await WhoopStore.inMemory()
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        let now = Int(Date().timeIntervalSince1970)
        try await store.upsertLogEntries([23, 47, 71, 95, 119, 143, 167].map { coffee("caffeine-\($0)", at: now - $0 * 3600, mg: 95) })
        let text = await AICoachEngine(repo: repo).myLogsTool(kind: "caffeine", days: 7)
        XCTAssertEqual(text.components(separatedBy: "•").count - 1, 7, text)
    }

    private func food(_ name: String, at: Int, kcal: Double, caffeine: Double?, grams: Double? = nil) -> (entry: LogEntryRow, food: FoodLogRow) {
        let id = FoodLog.idPrefix + name
        var n = Nutrients([.energy: kcal])
        if let caffeine { n[.caffeine] = caffeine }
        return (LogEntryRow(id: id, deviceId: LogBook.deviceId, item: FoodLog.item, day: "2026-12-14", start: at,
                            amount: kcal, unit: "kcal", source: "sheet", createdAt: at),
                FoodLogRow(id: id, deviceId: LogBook.deviceId, name: name, grams: grams, source: "manual", nutrients: n, createdAt: at))
    }

    private func at(_ hour: Int) -> Int {
        Int(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: hour))!.timeIntervalSince1970)
    }

    /// A11.2: a coffee logged on the Water page at 18:00 on a fully logged food day with no other caffeine.
    func testACoffeeFromWaterCountsOnceInFood() {
        let water = coffee("caffeine-w", at: at(18), mg: 96)
        let day = FoodLog.Day(foods: [food("Pasta", at: at(13), kcal: 800, caffeine: nil),
                                      food("Salad", at: at(19), kcal: 400, caffeine: 0)])
        let rows = [water] + LogBook.caffeineRows(day)
        XCTAssertEqual(rows.count, 1, "the food holds no caffeine")
        XCTAssertEqual(Repository.lateCaffeineMg(rows), 96)
    }

    func testACoffeeLoggedAsFoodIsCaffeineAndAnUnknownDoseStaysUnknown() {
        let day = FoodLog.Day(foods: [food("Espresso", at: at(16), kcal: 2, caffeine: 63),
                                      food("Black coffee", at: at(17), kcal: 2, caffeine: nil, grams: 240)])
        let rows = LogBook.caffeineRows(day)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(Set(rows.map(\.id)), Set(day.foods.map(\.entry.id)), "a food's caffeine keeps the food's id")
        XCTAssertNil(Repository.lateCaffeineMg(rows), "63 mg known, one cup unknown: not a known total")
        XCTAssertEqual(Repository.lateCaffeineMg([rows[0]]), 63)
        XCTAssertEqual(Repository.lateCaffeineMg([coffee("c", at: at(9), mg: nil)]), 0, "a morning cup is not late")
    }
}
