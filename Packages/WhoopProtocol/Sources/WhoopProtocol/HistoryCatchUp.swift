import Foundation

/// How far a strap's stored history has been read, over one backlog.
///
/// Counted in the strap's own flash pages, not in time. A page holds a fixed number of records, so hours the strap
/// was not worn cost no pages and cannot distort the share, and the strap's clock plays no part. The start is the
/// page acknowledged when the backlog was first seen, the end the page being written then; each acknowledged
/// HISTORY_END carries the page it reached (`trim`). Codable, so one backlog is one measure across passes,
/// reconnects and app launches.
public struct HistoryCatchUp: Codable, Equatable, Sendable {
    /// A smaller backlog is an everyday sync, over in about two minutes: about 2.5 hours of a 5.0's records, 1.3 of
    /// a 4.0's.
    public static let minimumPages = 600
    /// Acks move a few pages at a time. A larger step is a page from somewhere else.
    static let largestStep = 4_096
    /// What the strap wrote since may lower the share by this much before the backlog counts as a new one.
    static let largestSetback = 0.10

    private let start: Int
    private let capacity: Int
    private var total: Int
    private var done = 0
    /// The highest share reached: what is shown never goes back.
    private var best = 0.0

    /// Nil when what waits is an everyday sync.
    public init?(_ ring: DataRange.RingPointers) {
        guard ring.behind >= Self.minimumPages else { return nil }
        start = ring.acknowledged
        capacity = ring.capacity
        total = ring.behind
    }

    /// The same backlog, met again on a new link. False when it is another one: the strap acknowledged a page
    /// outside it (finished or cleared elsewhere, or another ring), or grew so much that the share would drop.
    public mutating func resume(_ ring: DataRange.RingPointers) -> Bool {
        guard ring.capacity == capacity else { return false }
        let reached = pages(from: start, to: ring.acknowledged)
        let newTotal = reached + ring.behind
        guard reached < total, newTotal > reached, newTotal < capacity,
              Double(reached) / Double(newTotal) >= best - Self.largestSetback else { return false }
        done = reached
        total = newTotal
        return true
    }

    /// An acknowledged chunk reached `page`. False when the page is not ahead of the last one.
    @discardableResult
    public mutating func advance(to page: UInt32) -> Bool {
        guard page < UInt32(capacity) else { return false }
        let step = pages(from: (start + done) % capacity, to: Int(page))
        guard step > 0, step <= Self.largestStep else { return false }
        done += step
        best = max(best, min(1, Double(done) / Double(total)))
        return true
    }

    public var pagesDone: Int { done }
    public var pagesLeft: Int { max(0, total - done) }
    public var isFinished: Bool { done >= total }
    /// 0...99 while pages are left.
    public var percent: Int { isFinished ? 100 : min(99, Int(best * 100 + 1e-9)) }

    private func pages(from: Int, to: Int) -> Int { (to - from + capacity) % capacity }
}

/// The time left, from the speed measured over the last three minutes. Nothing until enough was measured, and
/// nothing once chunks stop coming.
public struct HistoryCatchUpPace: Sendable {
    static let window: TimeInterval = 180
    static let sampleEvery: TimeInterval = 3
    static let minimumSpan: TimeInterval = 45
    /// No chunk for this long: the speed measured before says nothing about now.
    public static let stallAfter: TimeInterval = 30

    private var samples: [(at: TimeInterval, pages: Int)] = []
    private var last: (at: TimeInterval, pages: Int)?

    public init() {}

    /// `at` is monotonic seconds, `pages` the pages done so far.
    public mutating func note(pages: Int, at: TimeInterval) {
        if let last, at - last.at > Self.stallAfter || pages < last.pages { samples = [] }
        last = (at, pages)
        guard samples.last.map({ at - $0.at >= Self.sampleEvery }) ?? true else { return }
        samples.append((at, pages))
        samples.removeAll { at - $0.at > Self.window }
    }

    /// Rounded minutes left: whole minutes to 10, then steps of 5 to an hour, then half hours.
    public func minutesLeft(pagesLeft: Int, at now: TimeInterval) -> Int? {
        guard let first = samples.first, let last, now - last.at <= Self.stallAfter,
              last.at - first.at >= Self.minimumSpan, last.pages > first.pages, pagesLeft > 0 else { return nil }
        let perSecond = Double(last.pages - first.pages) / (last.at - first.at)
        let minutes = Double(pagesLeft) / perSecond / 60
        guard minutes < 24 * 60 else { return nil }
        let step = minutes <= 10 ? 1.0 : minutes <= 57.5 ? 5 : 30
        return max(1, Int((minutes / step).rounded() * step))
    }
}

/// The point in time the reading has reached, from the records' own timestamps.
public struct HistoryReachedTime: Sendable {
    /// Neighbouring chunks may overlap by this much.
    static let overlap = 3_600
    static let futureSlack = 300

    private var highest: Int?
    /// Nil until a believable time came, and while the strap's clock runs ahead or back.
    public private(set) var reached: Int?

    public init() {}

    public mutating func note(_ ts: Int, now: Int) {
        guard ts > 1_600_000_000, ts <= now + Self.futureSlack, ts >= (highest ?? ts) - Self.overlap else {
            reached = nil
            return
        }
        highest = max(highest ?? ts, ts)
        reached = highest
    }
}
