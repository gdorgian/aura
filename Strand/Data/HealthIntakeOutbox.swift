import Foundation
import WhoopStore

/// The switch for saving food, drinks and caffeine to Apple Health, and the records waiting for the next Health
/// pass (`HealthIntakeQueue`). Off, nothing is marked, so what was logged before the switch stays out until edited.
@MainActor
enum HealthIntakeOutbox {
    /// Settings › Apple Health. Off until turned on, except where Aura already wrote food or water
    /// (`HealthKitBridge.settleIntakeSwitch`).
    static let onKey = "noop.intake.health"
    static var on: Bool { UserDefaults.standard.bool(forKey: onKey) }

    static let didChange = Notification.Name("noop.intake.healthChanged")
    private static let queueKey = "noop.intake.healthQueue"
    /// No view reads the queue, so its writes redraw nothing.
    private static let defaults = UserDefaults.bookkeeping(moving: [])

    static var queue: HealthIntakeQueue {
        defaults.data(forKey: queueKey).flatMap { try? JSONDecoder().decode(HealthIntakeQueue.self, from: $0) } ?? HealthIntakeQueue()
    }

    static func update(_ change: (inout HealthIntakeQueue) -> Void) {
        var next = queue
        change(&next)
        if let data = try? JSONEncoder().encode(next) { defaults.set(data, forKey: queueKey) }
    }

    static func turnOff() {
        UserDefaults.standard.setIfChanged(false, forKey: onKey)
        update { $0.settle(Array($0.marks.values)) }
    }

    /// `id` was logged, changed, removed or put back.
    static func mark(_ kind: HealthIntakeKind, id: String, day: String? = nil) {
        guard on else { return }
        update { $0.mark(kind, id: id, day: day) }
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    /// The same for a day-log row; rows that hold neither food nor caffeine, and rows read from Health, are left alone.
    static func mark(_ row: LogEntryRow) {
        guard row.source != LogBook.Source.health.rawValue else { return }
        if row.item == FoodLog.item {
            mark(.food, id: row.id)
        } else if LogCatalog.caffeineItems.contains(row.item) {
            mark(.caffeine, id: row.id)
        }
    }
}
