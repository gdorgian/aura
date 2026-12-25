import Combine
import Foundation
import Observation
import WhoopProtocol

/// The progress of a backlog of strap history: how much is read, up to when, and the time left. Fed by
/// `BLEManager` after a chunk is stored and acknowledged. A state of its own, written at most every few seconds,
/// so only the lines that show it redraw. Nil during an everyday sync.
@MainActor @Observable
final class HistoryCatchUpStore {
    static let shared = HistoryCatchUpStore()

    /// What a screen shows, its words already made.
    struct Shown: Equatable {
        /// 1...99, nil when the size of the backlog is not known.
        let percent: Int?
        /// "42% read", nil with `percent`.
        let share: String?
        /// "About 5 min left", nil until the speed is known and once chunks stop coming.
        let timeLeft: String?
        /// "Read up to Tuesday 14:00".
        let reached: String?

        init?(percent: Int?, minutesLeft: Int?, reached: Date?, now: Date = Date()) {
            let percent = percent.flatMap { $0 > 0 ? $0 : nil }
            guard percent != nil || reached != nil else { return nil }
            self.percent = percent
            share = percent.map { String(localized: "\($0)% read") }
            timeLeft = percent == nil ? nil : minutesLeft.map(Self.left)
            self.reached = reached.map { String(localized: "Read up to \(Self.when($0, now: now))") }
        }

        /// "42% read · About 5 min left".
        var progress: String? {
            let parts = [share, timeLeft].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }

        private static func left(_ minutes: Int) -> String {
            guard minutes >= 60 else { return String(localized: "About \(minutes) min left") }
            let hours = (Double(minutes) / 60).formatted(.number.precision(.fractionLength(0...1)).locale(AppClock.activeLocale))
            return String(localized: "About \(hours) h left")
        }

        /// The clock today, with the weekday this week, with the date before that.
        private static func when(_ date: Date, now: Date) -> String {
            let time = AppClock.hourMinute(date)
            let calendar = Calendar.current
            if calendar.isDate(date, inSameDayAs: now) { return time }
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
            let style = Date.FormatStyle(locale: AppClock.activeLocale)
            return (days < 7 ? date.formatted(style.weekday(.wide)) : date.formatted(style.day().month(.abbreviated))) + " " + time
        }
    }

    private(set) var shown: Shown?
    /// The time left was withdrawn because chunks stopped coming.
    let stalled = PassthroughSubject<Void, Never>()

    private static let publishEvery: TimeInterval = 3
    private static let saveEvery: TimeInterval = 30
    /// With no known size: only a sync that already runs this long, and reads this far back, says where it is.
    private static let quietFor: TimeInterval = 10
    private static let farBehind: TimeInterval = 2 * 3_600
    private static let keyPrefix = "sync.catchUp."

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var key: String?
    @ObservationIgnored private var catchUp: HistoryCatchUp?
    @ObservationIgnored private var pace = HistoryCatchUpPace()
    @ObservationIgnored private var reachedTime = HistoryReachedTime()
    @ObservationIgnored private var runStartedAt: TimeInterval = 0
    @ObservationIgnored private var lastChunkAt: TimeInterval?
    @ObservationIgnored private var publishedAt: TimeInterval = -.infinity
    @ObservationIgnored private var savedAt: TimeInterval = -.infinity
    @ObservationIgnored private var stallCheck: Task<Void, Never>?

    init(defaults: UserDefaults = .bookkeeping(moving: [])) { self.defaults = defaults }

    /// The strap said where its ring stands. The same backlog goes on from its first start; another one starts
    /// at 0. A newest record that is missing or ahead of the clock is a reply or a strap clock not to be trusted,
    /// so no share is claimed from it.
    func rangeArrived(_ ring: DataRange.RingPointers, newestUnix: Int?, strap: String?, now: Date = Date(),
                      futureSlack: Int = BackfillContinuation.defaultFutureSkewSeconds) {
        key = strap.map { Self.keyPrefix + $0.lowercased() }
        guard let newestUnix, newestUnix <= Int(now.timeIntervalSince1970) + futureSlack else {
            catchUp = nil
            shown = nil
            return
        }
        var known = catchUp ?? key.flatMap { defaults.data(forKey: $0) }
            .flatMap { try? JSONDecoder().decode(HistoryCatchUp.self, from: $0) }
        if known?.resume(ring) != true {
            known = HistoryCatchUp(ring)
            pace = HistoryCatchUpPace()
            shown = nil
        }
        catchUp = known
        save()
    }

    /// A chunk is stored and acknowledged. `newestTs` is the newest record this pass stored so far.
    func chunkSaved(page: UInt32, newestTs: Int?, at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime,
                    now: Date = Date()) {
        if lastChunkAt.map({ uptime - $0 > 60 }) ?? true { runStartedAt = uptime }
        lastChunkAt = uptime
        if let newestTs { reachedTime.note(newestTs, now: Int(now.timeIntervalSince1970)) }
        if catchUp?.advance(to: page) == true, let catchUp { pace.note(pages: catchUp.pagesDone, at: uptime) }
        // Read to its end, or the strap said nothing is left.
        if page == .max || catchUp?.isFinished == true {
            finish()
            return
        }
        guard uptime - publishedAt >= Self.publishEvery else { return }
        publishedAt = uptime
        publish(at: uptime, now: now)
        if catchUp != nil, uptime - savedAt >= Self.saveEvery {
            savedAt = uptime
            save()
        }
        stallCheck?.cancel()
        guard shown?.timeLeft != nil else { return }
        stallCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(HistoryCatchUpPace.stallAfter + Self.publishEvery + 1))
            guard !Task.isCancelled, let self else { return }
            self.checkStall(at: ProcessInfo.processInfo.systemUptime)
        }
    }

    /// The link is gone. The backlog is kept for the next one.
    func linkEnded() {
        save()
        stallCheck?.cancel()
        catchUp = nil
        key = nil
        shown = nil
        pace = HistoryCatchUpPace()
        reachedTime = HistoryReachedTime()
        lastChunkAt = nil
        publishedAt = -.infinity
    }

    /// Chunks may have come since the last publish; only a real stop withdraws the time.
    func checkStall(at uptime: TimeInterval) {
        publish(at: uptime, now: Date())
        if shown?.timeLeft == nil { stalled.send() }
    }

    private func publish(at uptime: TimeInterval, now: Date) {
        let reached = reachedTime.reached.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        let next: Shown?
        if let catchUp {
            next = Shown(percent: catchUp.percent,
                         minutesLeft: pace.minutesLeft(pagesLeft: catchUp.pagesLeft, at: uptime), reached: reached, now: now)
        } else if let reached, uptime - runStartedAt >= Self.quietFor, now.timeIntervalSince(reached) >= Self.farBehind {
            next = Shown(percent: nil, minutesLeft: nil, reached: reached, now: now)
        } else {
            next = nil
        }
        if next != shown { shown = next }
    }

    private func finish() {
        stallCheck?.cancel()
        if catchUp != nil { catchUp = nil; save() }
        if shown != nil { shown = nil }
        pace = HistoryCatchUpPace()
        reachedTime = HistoryReachedTime()
        lastChunkAt = nil
        publishedAt = -.infinity
    }

    private func save() {
        guard let key else { return }
        guard let catchUp, let data = try? JSONEncoder().encode(catchUp) else {
            defaults.removeIfPresent(forKey: key)
            return
        }
        defaults.setIfChanged(data, forKey: key)
    }
}
