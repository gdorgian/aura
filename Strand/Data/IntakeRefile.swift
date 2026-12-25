import Foundation
import WhoopStore

// MARK: - Moving intake to the day a late night gives it
//
// Food, water and caffeine file under the day a moment belongs to (`NoopCycleDay`). A night is known only once
// the strap has synced and scored it, some minutes after waking, so a glass drunk on waking before that files
// under the day before. When a new night lands, whatever was logged after its end moves to the day it starts. Only water,
// food, coffee and Tally sets move: they keep no per-day journal answer, so moving them
// is a change of day key and nothing else. A drink with a journal-counted row of its own (tea, beer, wine,
// electrolytes) stays with that row, so deleting the row still finds its water.

extension Repository {

    private static let refiledNightKey = "noop.intake.refiledNightEnd"
    private static var refiling = false

    /// Move what was logged after the newest night's end out of the day before it. Runs once per night.
    func refileIntakeAfterNights() async {
        guard !Self.refiling, let night = sleeps.max(by: { $0.endTs < $1.endTs }) else { return }
        let defaults = UserDefaults.standard
        guard defaults.integer(forKey: Self.refiledNightKey) != night.endTs else { return }
        Self.refiling = true
        defer { Self.refiling = false }

        let end = Date(timeIntervalSince1970: TimeInterval(night.endTs))
        let newDay = NoopCycleDay.day(for: end.addingTimeInterval(60))
        guard let newStart = NoopCycleDay.date(newDay),
              let before = Calendar.current.date(byAdding: .day, value: -1, to: newStart) else { return }
        let oldDay = Repository.localDayKey(before)
        let belongs = { (at: Date) in at > end && NoopCycleDay.day(for: at) == newDay }

        // Water: the entry moves with its banked total.
        let staying = hydrationEntries(day: oldDay)
        let moving = staying.filter { belongs($0.loggedAt) && ($0.kind.sideItem == nil || $0.kind.sideItem == "coffee") }
        if !moving.isEmpty {
            await moveHydrationEntries(moving, from: oldDay, to: newDay)
        }

        // Food and coffee rows: the same row under the new day.
        if let store = await storeHandle() {
            let rows = await logEntries(day: oldDay).filter { row in
                guard row.source != LogBook.Source.health.rawValue, let start = row.start,
                      row.item == FoodLog.item || Tally.isTally(row.item) || row.id.hasPrefix("caffeine-") else { return false }
                return belongs(Date(timeIntervalSince1970: TimeInterval(start)))
            }
            if !rows.isEmpty {
                _ = try? await store.upsertLogEntries(rows.map { var r = $0; r.day = newDay; return r })
                if rows.contains(where: { $0.item == FoodLog.item }) { FoodLog.changed() }
                if rows.contains(where: { Tally.isTally($0.item) }) { NotificationCenter.default.post(name: .noopTallyChanged, object: nil) }
                if rows.contains(where: { $0.id.hasPrefix("caffeine-") }) {
                    for day in [oldDay, newDay] {
                        await syncLateCaffeine(day: day)
                        await resyncCoffeeJournal(day: day)
                    }
                }
            }
        }
        defaults.set(night.endTs, forKey: Self.refiledNightKey)
    }
}
