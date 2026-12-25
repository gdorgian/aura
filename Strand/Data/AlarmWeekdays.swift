import Foundation

/// The strap-alarm weekday rules used by the Night page's alarm day chips. Calendar weekday numbers:
/// 1 = Sun … 7 = Sat. An empty set means "every day".
/// (Moved out of the old upstream SmartAlarmView, which the iOS app never opened.)
enum AlarmWeekdays {
    /// A day reads as "on" when the set is empty (= every day) or explicitly contains it.
    nonisolated static func isSelected(_ dow: Int, in days: Set<Int>) -> Bool {
        days.isEmpty || days.contains(dow)
    }

    /// Toggle one weekday, normalising "every day" at both ends so the empty set always means every day.
    nonisolated static func toggled(_ dow: Int, in days: Set<Int>) -> Set<Int> {
        var next: Set<Int>
        if days.isEmpty {
            next = Set(1...7)
            next.remove(dow)
        } else if days.contains(dow) {
            next = days
            next.remove(dow)
        } else {
            next = days
            next.insert(dow)
        }
        return next.count == 7 ? [] : next
    }
}
