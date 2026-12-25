import Foundation

/// What the night means for the hours after it, for the Energy page: when morning grogginess usually lifts, whether a
/// nap would help and when, and the body clock's peaks and dip. All estimated from sleep times, none of it measured.
public struct DayAhead: Equatable, Sendable {
    public let groggyUntil: Date
    public let nap: Nap?
    public let rhythm: Rhythm?

    /// `asleepMin` is last night's, `needMin` the person's base need, `wake` the night's end; `nappedMin` what was slept since. `bedtime` is
    /// tonight's. `usualWake` is today's usual wake and `usualBed` the usual bedtime after it: one odd night does not
    /// move the body clock. Nil for both during a jet lag plan, which moves the clock and plans its own naps.
    public init(wake: Date, asleepMin: Double, needMin: Double, nappedMin: Double, bedtime: Date?,
                usualWake: Date?, usualBed: Date?, now: Date) {
        let short = needMin - asleepMin >= Self.shortBy
        groggyUntil = wake.addingTimeInterval(short ? Self.groggyAfterShort : Self.groggy)
        rhythm = usualWake.flatMap { w in usualBed.flatMap { Rhythm(usualWake: w, usualBed: $0) } }
        if short, nappedMin < Self.nap.lowerBound, let bedtime, let dip = rhythm?.dip {
            nap = Nap(wake: wake, dip: dip, bedtime: bedtime, now: now)
        } else {
            nap = nil
        }
    }

    // MARK: Grogginess

    /// Without major sleep loss sleep inertia rarely lasts more than 30 minutes (Tassi and Muzet 2000, Sleep Med Rev).
    static let groggy: TimeInterval = 30 * 60
    /// After restricted sleep performance was still under its baseline 70 minutes after waking (Hilditch and McHill
    /// 2019, Nat Sci Sleep 11:155). The next half hour up is a product choice.
    static let groggyAfterShort: TimeInterval = 90 * 60
    /// Minutes under the need that make a short night. Product choice: the studies cut far more (about 5 h slept).
    static let shortBy = 60.0

    // MARK: Nap

    /// Minutes asleep: 10 worked best and at once, 20 a little later, 30 left people groggy first, all at 15:00 after a
    /// night cut to about 5 h (Brooks and Lack 2006, Sleep 29:831).
    public static let nap = 10.0...20.0
    /// A nap at least 8 h before bedtime, the usual advice so it does not cost the night (Sleep Foundation, "Napping").
    static let napBeforeBed: TimeInterval = 8 * 3600
    /// No nap this soon after waking. Product choice.
    static let napAfterWake: TimeInterval = 4 * 3600

    public struct Nap: Equatable, Sendable {
        /// The dip, or `latest` when that comes first; nil when that time has come: now.
        public let at: Date?
        public let latest: Date

        init?(wake: Date, dip: Date, bedtime: Date, now: Date) {
            let latest = bedtime.addingTimeInterval(-DayAhead.napBeforeBed)
            let best = min(dip, latest)
            guard now < latest, best >= wake.addingTimeInterval(DayAhead.napAfterWake) else { return nil }
            self.latest = latest
            at = best > now ? best : nil
        }
    }

    // MARK: Peaks and dip

    /// The two peaks and the dip between them on a day of usual sleep, by the SAFTE model as its expired patent prints
    /// it (Hursh, US 6,579,233 B2): a 24 h wave with half as strong a 12 h one, centred 3 h after the middle of the
    /// usual waking day, 7 % high, over a reservoir that drains 0.5 of 2,880 units a minute awake. The patent puts them
    /// at about 10:00, 14:00 and 20:00.
    public struct Rhythm: Equatable, Sendable {
        public let morningPeak: Date
        public let dip: Date
        public let eveningPeak: Date

        /// Nil for a waking day under 12 or over 20 hours, which the curve was not made for.
        init?(usualWake: Date, usualBed: Date) {
            let awake = usualBed.timeIntervalSince(usualWake) / 3600
            guard (12...20).contains(awake) else { return nil }
            let phase = awake / 2 + 3
            func level(_ h: Double) -> Double {
                let wave = cos(2 * .pi * (h - phase) / 24) + 0.5 * cos(4 * .pi * (h - phase - 3) / 24)
                return 7 * wave - 100 * 0.5 * 60 * h / 2880
            }
            let step = 1.0 / 12
            var turns: [Double] = [], peaks: [Bool] = []
            for i in 1..<Int(awake / step) {
                let h = Double(i) * step
                let before = level(h) - level(h - step), after = level(h + step) - level(h)
                if before > 0, after <= 0 { turns.append(h); peaks.append(true) }
                if before < 0, after >= 0 { turns.append(h); peaks.append(false) }
            }
            guard peaks == [true, false, true] else { return nil }
            // To the quarter hour: an estimate is no better than that.
            func at(_ h: Double) -> Date {
                Date(timeIntervalSince1970: ((usualWake.timeIntervalSince1970 + h * 3600) / 900).rounded() * 900)
            }
            (morningPeak, dip, eveningPeak) = (at(turns[0]), at(turns[1]), at(turns[2]))
        }
    }
}
