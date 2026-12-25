#if os(iOS)
import Foundation
import StrandAnalytics

/// What the chips' moments remember, beside the pure rules in `SoberChips`: when Aura first gave chips, the last moment,
/// and up to when each counter's chips are known. Bookkeeping, so none of it crosses a backup: on a new phone the chips
/// lie in the case and nothing plays for them. A mark is written only when a moment plays.
@MainActor
struct NoopChipMarks {
    var defaults: UserDefaults = .bookkeeping(moving: [])

    private static let fromKey = "noop.sober.chips.from"
    private static let lastKey = "noop.sober.chips.last"
    private static let alreadyKey = "noop.sober.chips.already"
    /// When a counter's last moment played, while a year was 365 days. Read, no longer written.
    private static func knownKey(_ id: String) -> String { "noop.sober.chips.known." + id }
    /// The last chip a counter's moment gave: free since, the milestone, and when it played.
    private static func givenKey(_ id: String) -> String { "noop.sober.chips.given." + id }

    private func lastGiven(_ id: String) -> (chip: SoberChips.Given, at: Int)? {
        guard let kept = defaults.array(forKey: Self.givenKey(id)) as? [Int], kept.count == 3 else { return nil }
        return (.init(since: kept[0], days: kept[1]), kept[2])
    }

    /// The chips a counter's moments gave that its dates alone may not show: the last one, and a year's chip given on
    /// day 365 × n, before its anniversary.
    func given(_ counter: DetoxLog.State, now: Int, calendar: Calendar = .current) -> [SoberChips.Given] {
        var all = lastGiven(counter.id).map { [$0.chip] } ?? []
        if let mark = defaults.object(forKey: Self.knownKey(counter.id)) as? Int {
            all += counter.stretches(now: now).compactMap { SoberChips.Given(playedAt: mark, in: $0, calendar: calendar) }
        }
        return all
    }

    /// Chips given before this belong to days Aura had no chips for. Set at the page's first look.
    private func beginning(_ counters: [DetoxLog.State], now: Int, writes: Bool) -> Int {
        if let from = defaults.object(forKey: Self.fromKey) as? Int { return from }
        guard writes else { return now }
        defaults.set(now, forKey: Self.fromKey)
        // The one line for a wearer who had passed milestones before there were chips.
        defaults.set(counters.contains { !$0.chips(now: now).isEmpty }, forKey: Self.alreadyKey)
        return now
    }

    /// The chips a moment may give now, the greatest first (`SoberChips.due`). `peeking` writes nothing: Today asks it too.
    func due(_ shown: SoberStore.Shown, now: Int, peeking: Bool = false, calendar: Calendar = .current) -> [SoberChips.Due] {
        guard !shown.counters.isEmpty else { return [] }
        let from = beginning(shown.counters, now: now, writes: !peeking)
        let running = shown.counters.filter { $0.waits(now: now) == nil }.map { self.running($0, from: from, now: now, calendar: calendar) }
        return SoberChips.due(running, now: now, openUrge: shown.openUrge != nil, lastMoment: lastMoment, calendar: calendar)
    }

    /// The counters as the rules see them, also those still ahead: what a notice of a chip to come is planned from.
    func running(_ shown: SoberStore.Shown, now: Int) -> [String: SoberChips.Running] {
        let from = beginning(shown.counters, now: now, writes: false)
        return Dictionary(shown.counters.map { ($0.id, running($0, from: from, now: now, calendar: .current)) }, uniquingKeysWith: { a, _ in a })
    }

    /// When the last moment played.
    var lastMoment: Int? { defaults.object(forKey: Self.lastKey) as? Int }

    private func running(_ c: DetoxLog.State, from: Int, now: Int, calendar: Calendar) -> SoberChips.Running {
        // A changed quit date moves milestones into the past: those were not reached today.
        SoberChips.Running(id: c.id, since: c.since, lastSlip: [c.lastSlip, c.lastNoted].compactMap { $0 }.max(),
                           knownUntil: max(from, c.row.createdAt, c.row.editedAt ?? 0, defaults.integer(forKey: Self.knownKey(c.id)),
                                           lastGiven(c.id)?.at ?? 0),
                           given: given(c, now: now, calendar: calendar))
    }

    /// The moment plays now: these are given, and today has had its moment.
    func give(_ due: [SoberChips.Due], now: Int) {
        for d in due { defaults.set([d.since, d.chip.days, now], forKey: Self.givenKey(d.id)) }
        defaults.set(now, forKey: Self.lastKey)
    }

    /// The case still owes the line "these were already yours".
    var alreadyYours: Bool { defaults.bool(forKey: Self.alreadyKey) }
    func saidAlreadyYours() { if alreadyYours { defaults.removeObject(forKey: Self.alreadyKey) } }
}

/// How a chip is given: which score plays, when the lines are cut, when it lands and when it lies still. Pure numbers,
/// shared with the haptics (`NoopHaptics.chipCuts` and the hit times).
@MainActor
struct NoopChipScore {
    enum Kind: Equatable { case day, struck, year }
    let kind: Kind
    let hit: Double
    /// The cutting: from its start to its end, then a silence until the hit.
    let cut: ClosedRange<Double>
    let length: Double
    private let gap: Double, first: Double, rocks: Double, lean: Double

    /// The first years and months get their own; the first two weeks, and a chip earned again, the short one.
    init(_ chip: SoberChip, again: Bool) {
        if again || chip.days < 30 {
            kind = .day; hit = NoopHaptics.chipDayHitAt; cut = 0.10...0.45; length = 2.2
            first = 0.16; gap = 0.11; rocks = 3; lean = 0.13
        } else if chip.years == 0 {
            kind = .struck; hit = NoopHaptics.chipStruckHitAt; cut = 0.12...1.10; length = 3.6
            first = 0.20; gap = 0.13; rocks = 9; lean = 0.34
        } else {
            kind = .year; hit = NoopHaptics.chipYearHitAt; cut = 0.12...2.25; length = 5.4
            // Each later year rocks once more.
            first = 0.38; gap = 0.16; rocks = 10 + Double(min(chip.years - 1, 6)); lean = 0.34
        }
    }

    var haptic: NoopHaptics.Kind { switch kind { case .day: .chipDay; case .struck: .chipStruck; case .year: .chipYear } }

    /// How much of the face is cut at `t`, 0…1. A year's stops short of the end: the gap its ring closes later.
    func drawn(_ t: Double) -> Double {
        guard t > cut.lowerBound else { return 0 }
        guard t < cut.upperBound else { return kind == .year ? NoopChipBand.open : 1 }
        switch kind {
        case .struck:
            let cuts = NoopHaptics.chipCuts
            let n = cuts.lastIndex { $0 <= t }.map { $0 + 1 } ?? 0
            let from = n == 0 ? cut.lowerBound : cuts[n - 1], to = n < cuts.count ? cuts[n] : cut.upperBound
            return min(1, (Double(n) + (to > from ? min(1, (t - from) / (to - from)) : 1)) / Double(cuts.count + 1))
        case .day, .year:
            let u = (t - cut.lowerBound) / (cut.upperBound - cut.lowerBound)
            return (kind == .year ? NoopChipBand.open : 1) * u * u * (3 - 2 * u)
        }
    }

    /// The dial gives way to the chip just before the hit, and the chip falls into place.
    func fall(_ t: Double) -> Double {
        let start = max(cut.upperBound, hit - 0.24)
        return min(1, max(0, (t - start) / (hit - start)))
    }

    /// How the chip stands at `t`. It comes down flat, its lines on the dial's, and tips as it lands. After the hit it rocks
    /// like a coin, a half turn of the lean for each tap in the hand, and comes to rest exactly on `NoopChipPose.rest`.
    func pose(_ t: Double) -> NoopChipPose {
        let rest = NoopChipPose.rest, u = t - hit
        guard u > 0 else {
            let tip = fall(t) * fall(t)
            return NoopChipPose(pitch: (rest.pitch + lean) * tip, yaw: rest.yaw * tip)
        }
        let wide = lean * exp(-4.2 * u) * min(1, max(0, (length - t) / 0.5))
        let turn = Double.pi * taps(u)
        return NoopChipPose(pitch: rest.pitch + cos(turn) * wide, yaw: rest.yaw + sin(turn) * wide)
    }

    /// How many taps have gone by `u` seconds after the hit: gaps start at `gap` and shrink to 0.8 of the last.
    private func taps(_ u: Double) -> Double {
        let rate = -0.2 / gap / log(0.8)
        guard u > first else { return u * rate }
        let left = 1 - 0.2 * (u - first) / gap
        return first * rate + (left > 0 ? min(rocks, log(left) / log(0.8)) : rocks)
    }

    /// The year's ring: its last days are missing until it closes with a click.
    func open(_ t: Double) -> Bool { kind == .year && t < NoopHaptics.chipRingAt }

    /// One slow pass of light over a year's chip once it lies still, out and back.
    func sweep(_ t: Double) -> Double {
        guard kind == .year else { return 0 }
        let p = min(1, max(0, (t - 3.6) / 1.7))
        return sin(2 * .pi * p * p * (3 - 2 * p)) * 3
    }
}
#endif
