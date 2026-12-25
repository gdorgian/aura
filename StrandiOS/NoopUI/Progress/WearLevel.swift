#if os(iOS)
import Foundation
import StrandFitness

/// The wearer's level: made of days worn and nothing else, so it only ever rises. A day counts once, whichever band
/// it was worn on, and is kept for life (`NoopProgressStore.wornDays`).
struct WearLevel: Equatable {
    let days: Int
    let level: Int
    /// Days worn since this level started, and how many it takes to pass it.
    let done: Int
    let needed: Int
    var daysToNext: Int { needed - done }

    init(days: Int) {
        var level = 1
        while Self.start(of: level + 1) <= days { level += 1 }
        self.days = days
        self.level = level
        done = days - Self.start(of: level)
        needed = Self.start(of: level + 1) - Self.start(of: level)
    }

    /// Days worn when a level starts: 0, 30, 62, 96, 132 ... each level takes two days more than the one before.
    static func start(of level: Int) -> Int { (level - 1) * (level + 28) }

    // MARK: Days

    /// A local day as 20261225: a day counts once wherever the wearer has travelled since.
    static func key(_ day: Date) -> Int { Int(Repository.localDayKey(day).filter(\.isNumber)) ?? 0 }

    /// The days of a reading that are worn for good. `WearDayStreak` calls a run's first day worn with any heart data,
    /// which can still change in two places: the first day read (`edge`), whose run may have begun before it, and a day
    /// after one not synced yet.
    static func worn(in history: [WearDayStreak.WeekDay], edge: Date?) -> Set<Int> {
        var out = Set<Int>(), inRun = false, waiting = false
        for d in history {
            switch d.day {
            case .worn:
                if d.date != edge, inRun || !waiting { out.insert(key(d.date)) }
                inRun = true
            case .missed: inRun = false; waiting = false
            case .pending: if !inRun { waiting = true }
            case .beforeStart, .upcoming: break
            }
        }
        return out
    }
}
#endif
