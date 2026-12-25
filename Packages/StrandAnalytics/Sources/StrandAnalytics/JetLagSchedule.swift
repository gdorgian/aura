import Foundation

// JetLagSchedule.swift — the jet lag plan as a day-by-day schedule, rebuilt every morning from the nights slept.
//
// Pure, deterministic, DB-free. All maths is in UTC instants; a time zone is read only to find a day's local
// midnight, the destination's wake time and the caller's quiet hours.
//
// The body clock is one state per day: the Tmin (core temperature low point) of the night that ends the day.
// It starts from the home baseline (14 nights, usual wake − 2.5 h). Each day it moves toward the target by the
// planned step, never more than the daily limit (`advanceLimit`, `delayLimit`). Each morning the measured main
// sleep corrects it (`nightMove`), within the same limits. Naps never move it. Every item of a day is placed
// from that state: sleep, light, naps, caffeine and the optional melatonin window. Day i depends only on the
// reports before it, so re-running with one more night changes only the days after that night.
extension JetLagCoach {

    // MARK: Inputs

    /// A place, for sunrise and sunset.
    public struct Place: Codable, Equatable, Sendable {
        public var latitude: Double
        public var longitude: Double
        public init(latitude: Double, longitude: Double) { self.latitude = latitude; self.longitude = longitude }
    }

    /// A stop on the way: landed at `arrival`, took off again at `departure`.
    public struct Stop: Codable, Equatable, Sendable {
        public var zone: String
        public var arrival: Date
        public var departure: Date
        public var place: Place?
        public init(zone: String, arrival: Date, departure: Date, place: Place? = nil) {
            self.zone = zone; self.arrival = arrival; self.departure = departure; self.place = place
        }
    }

    /// Quiet hours, minutes after local midnight in each plan day's own zone; may wrap midnight (22:00 to 07:00).
    public struct QuietHours: Equatable, Sendable {
        public var startMinute: Int
        public var endMinute: Int
        public init(startMinute: Int, endMinute: Int) { self.startMinute = startMinute; self.endMinute = endMinute }
    }

    // MARK: Constants

    /// Error of a body clock estimated from sleep and activity: 0.6 to 1.2 h at home, 2.5 to 2.8 h on disrupted
    /// schedules (Huang et al. 2021). The estimate starts at the home figure, is widest on landing and narrows
    /// in proportion as the shift closes.
    public static let homeUncertainty = 1.0
    public static let travelUncertainty = 2.5
    /// The clock counts as on local time within this many hours: the home error of the estimate, so a smaller
    /// gap cannot be told apart from none.
    public static let onLocalHours = 1.0
    /// Length of a seek-light and an avoid-light block: 2 to 3 h of light on waking shifted the clock in Eastman
    /// et al. 2005 and 2006.
    public static let lightHours = 3.0
    /// When the light cannot be continuous: at least this many minutes in every hour of a seek block. Product
    /// choice; short exposures are efficient (1 h gave about 40 % of the 6.7 h effect, St Hilaire et al. 2012).
    public static let lightMinutesPerHour = 15
    /// On days that do not shift, light this close to the low point is avoided: the response is largest near
    /// Tmin and has no dead zone (Khalsa et al. 2003).
    public static let nearLowPointHours = 3.0
    /// Melatonin onset (DLMO) sits about 7 h before Tmin (Eastman et al. 2005, Table 1).
    public static let dlmoBeforeTmin = 7.0
    /// 0.5 mg melatonin advances the clock most when taken about 2 to 4 h before DLMO (Burgess et al. 2010).
    public static let melatoninEarliestBeforeDLMO = 4.0
    public static let melatoninLatestBeforeDLMO = 2.0
    /// No caffeine in the last 6 h before bed (CDC Yellow Book 2026); evening caffeine also delays the clock
    /// (Burke et al. 2015).
    public static let caffeineCutoffHours = 6.0
    /// The short nap: 20 to 30 min (CDC Yellow Book 2026).
    public static let shortNapMinutes = 30
    /// The longer nap's cap. Product choice: no trial gives one.
    public static let longNapMinutes = 60
    /// A stay shorter than this keeps home time. CDC Yellow Book 2026 says so for trips under 2 days; product
    /// choice extends it to 3, since at 1 to 1.5 h a day the clock would be only part way when the way home starts.
    public static let shortStayHours = 72.0
    /// A stop this long or longer is a destination of its own. Product choice.
    public static let longStopHours = 72.0
    /// Reminder lead before an item, and before bed for winding down. Product choice.
    public static let reminderLead: TimeInterval = 30 * 60
    public static let windDownLead: TimeInterval = 60 * 60
    /// Reminders: at least this far apart, and no more than this many per plan day.
    public static let reminderGap: TimeInterval = 15 * 60
    public static let maxRemindersPerDay = 6
    /// The longest schedule, in days.
    public static let maxDays = 21
    /// Training: 1 h of moderate exercise advanced the melatonin rhythm at 07:00 and 13:00 to 16:00 and delayed it
    /// at 19:00 to 22:00 (Youngstedt, Elliott and Kripke 2019). Those are clock times of 1 h bouts. The subjects kept
    /// a stable sleep schedule for a week before the lab, which set their baseline phase; the shifts were then
    /// measured on an ultrashort sleep-wake cycle (60 min awake in dim light, 30 min asleep in the dark), and the
    /// paper's circadian time equals clock time for its mean subject. So the bouts map to the body clock. That
    /// subject's Tmin sits near 04:45: mean urinary melatonin onset 22:37, plasma about 1 h earlier, plus
    /// `dlmoBeforeTmin` gives 04:35; mean usual wake about 07:20 less `tminBeforeWake` gives 04:50. In hours after
    /// Tmin: the advance region starts with the 07:00 bout (06:30, +1.75) and the delay region with the 19:00 bout
    /// (18:30, +13.75) and ends with the 22:00 bout (22:30, +17.75). The paper conflicts at 16:00 (the abstract
    /// reports minimal shifts, its table +0.9 h), so the turn is read on the safe side for each direction: for
    /// advancing at 16:00 (+11.25), for delaying where the table crosses zero between 16:00 (+0.9 h) and 19:00
    /// (−0.5 h), about 18:00 (+13.25). Each side keeps the clock's uncertainty from its turn.
    public static let trainingAdvanceFrom = 1.75
    public static let trainingAdvanceTurn = 11.25
    public static let trainingDelayTurn = 13.25
    public static let trainingDelayFrom = 13.75
    public static let trainingDelayTo = 17.75
    /// The window: at least 45 min (else none), at most 3 h. Product choice.
    public static let trainingMinMinutes = 45
    public static let trainingMaxHours = 3.0

    // MARK: Output

    /// Shift the clock, or keep home time for a short stay.
    public enum Mode: String, Codable, Sendable { case shift, homeTime }

    public enum ItemKind: String, Codable, CaseIterable, Sendable {
        case sleep
        /// On the plane, outside the sleep window.
        case stayAwake
        /// The three light levels.
        case seekLight, anyLight, avoidLight
        case shortNap, longNap
        /// When caffeine fits; it ends at the cut-off.
        case caffeine
        /// A good time for a moderate training session: it pushes the clock the day's way. Shifting days only.
        case training
        /// The melatonin time window, only when the trip asks for it. No dose.
        case melatonin
    }

    public struct Item: Codable, Equatable, Sendable, Identifiable {
        public var kind: ItemKind
        public var start: Date
        public var end: Date
        /// On the plane: the cabin version applies.
        public var inFlight: Bool
        /// Seek light, when the place is known: true when the sun is down (bright indoor light instead). Avoid light,
        /// when the place is known: true when the sun is down for the whole block (no sunglasses to mention).
        public var dark: Bool?
        /// Seek light only: minutes in every hour when the light cannot be continuous.
        public var minutesPerHour: Int?
        /// Naps only: the longest nap, minutes, anywhere inside the window.
        public var maxMinutes: Int?
        public var id: String { "\(kind.rawValue)-\(Int(start.timeIntervalSince1970))" }
    }

    /// Why a day moved from what the plan before it expected.
    public enum Reason: String, Codable, Sendable { case sleptLater, wokeEarlier, noData, otherCause, lowRecovery, poorNight }

    /// One leg of the route: the zone the clock aims for, the way round and its size, and its first day.
    public struct Leg: Codable, Equatable, Sendable {
        public var zone: String
        public var direction: Direction
        public var hours: Double
        public var firstDay: Int
    }

    public struct PlanDay: Codable, Equatable, Sendable, Identifiable {
        public var index: Int
        /// Local midnight the day starts at, in `zone`, the zone it is lived in.
        public var start: Date
        public var zone: String
        public var leg: Int
        /// Tmin of the night before the day (as corrected by that night), and of the night that ends it (as
        /// planned), and the latter once the night was read (equal to `tmin` until then).
        public var previousTmin: Date
        public var tmin: Date
        public var settledTmin: Date
        /// Uncertainty of `tmin`, hours. Light keeps this margin from it.
        public var uncertainty: Double
        /// The way the day's light pushes the clock (none once the leg is done, and in home-time mode).
        public var direction: Direction
        /// Hours the clock still has to go after this night, along the leg's way. The meter.
        public var toGo: Double
        /// The night that ends the day was read.
        public var measured: Bool
        public var reason: Reason?
        public var items: [Item]
        /// Light before this is the wrong way, but the place's usual wake falls earlier: when up, keep light dim
        /// until then. Set on advancing days after landing only.
        public var darkUntil: Date?
        /// Caffeine logged after the day's cut-off and before the end of its night.
        public var lateCaffeine: [Date]
        public var id: Int { index }
    }

    public struct Schedule: Equatable, Sendable {
        public var mode: Mode
        public var legs: [Leg]
        public var days: [PlanDay]
        /// The first day after landing the plan expects the clock within `onLocalHours` of local time.
        public var expectedOnLocalDay: Int?
        /// The first of two measured days in a row within `onLocalHours`, after landing: the "on local time"
        /// notice.
        public var onLocalTimeDay: Int?
    }

    public enum ReminderKind: String, Codable, CaseIterable, Sendable {
        // In priority order: the throttle keeps the earlier kinds first.
        case planStart, windDown, avoidLight, seekLight, melatonin, caffeineCutoff
    }

    public struct Reminder: Codable, Equatable, Sendable {
        public var kind: ReminderKind
        public var fire: Date
        public var itemID: String
        public var day: Int
    }

    /// The two questions after a trip, 1 (none / never) to 5 (very hard / always). Stored by the app; no logic yet.
    public struct TripFeedback: Codable, Equatable, Sendable {
        public var felt: Int
        public var followed: Int
        public var answered: Date
        public init(felt: Int, followed: Int, answered: Date) { self.felt = felt; self.followed = followed; self.answered = answered }
    }

    // MARK: The schedule

    /// The schedule as it stands: `reports[i]` is the main night that ends day i (as the app matches it to the
    /// day's sleep item), `naps` the naps measured, `caffeine` the caffeine logged. Same inputs, same schedule.
    public static func schedule(trip: Trip, baseline b: Baseline, reports: [NightReport] = [], naps: [Night] = [],
                                caffeine: [Date] = []) -> Schedule {
        let h = 3600.0
        let home = TimeZone(identifier: trip.homeZone) ?? .gmt
        let dest = TimeZone(identifier: trip.destZone) ?? .gmt
        let stops = (trip.stops ?? []).sorted { $0.arrival < $1.arrival }
        // Where the wearer is: home until the first landing, then each stop, then the destination.
        let lived: [(from: Date, zone: TimeZone, place: Place?)] = [(Date.distantPast, home, trip.homePlace)]
            + stops.map { ($0.arrival, TimeZone(identifier: $0.zone) ?? .gmt, $0.place) }
            + [(trip.arrival, dest, trip.destPlace)]
        func livedAt(_ t: Date) -> (from: Date, zone: TimeZone, place: Place?) { lived.last { $0.from <= t } ?? lived[0] }
        let flights = zip([trip.departure] + stops.map(\.departure), stops.map(\.arrival) + [trip.arrival])
            .filter { $0.1 > $0.0 }.map { (start: $0.0, end: $0.1) }

        // What the clock aims for: each long stop, then the destination, each from the take-off that ends the
        // leg before. Short stops are passed through.
        let longStops = stops.filter { $0.departure.timeIntervalSince($0.arrival) >= longStopHours * h }
        var targets: [(from: Date, zone: TimeZone, hour: Double)] = []
        for (k, s) in longStops.enumerated() {
            let z = TimeZone(identifier: s.zone) ?? .gmt
            targets.append((k == 0 ? .distantPast : longStops[k - 1].departure, z,
                            targetHour(wakeMinute: trip.destWakeMinute, zone: z, at: s.arrival, baseline: b)))
        }
        targets.append((longStops.last?.departure ?? .distantPast, dest,
                        targetHour(wakeMinute: trip.destWakeMinute, zone: dest, at: trip.arrival, baseline: b)))
        let homeTime = (trip.returnAt.map { $0.timeIntervalSince(trip.arrival) < shortStayHours * h } ?? false)
            && way(from: b.tminUTC, to: targets[0].hour, pace: trip.pace, baseline: b).direction != .none
        if homeTime { targets = [(.distantPast, home, b.tminUTC)] }

        var homeCal = Calendar(identifier: .gregorian); homeCal.timeZone = home
        let firstMidnight = homeCal.date(byAdding: .day, value: -trip.preDays, to: homeCal.startOfDay(for: trip.departure))
            ?? trip.departure
        var offset = 0.0                    // hours the clock sits later than the home one
        var prevLow: Date?, prevUncertainty = homeUncertainty, prevSleepEnd: Date?, prevBed: Date?
        // The leg's target as an offset like `offset`; what is left is always measured from it, so a clock a
        // night pushed past or off the target (or off home time) is brought back.
        var legIndex = -1, legHours = 0.0, targetOffset = 0.0
        var easing = 1.0, reason: Reason?, prevShort = false, settledDays = 0
        var days: [PlanDay] = [], legs: [Leg] = []

        for i in 0..<maxDays {
            let homeMidnight = homeCal.date(byAdding: .day, value: i, to: firstMidnight) ?? firstMidnight
            let zone = livedAt(homeMidnight.addingTimeInterval(12 * h)).zone
            var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
            let start = cal.date(from: homeCal.dateComponents([.year, .month, .day], from: homeMidnight)) ?? homeMidnight
            if homeTime, let back = trip.returnAt, start > back { break }

            let active = targets.lastIndex { $0.from <= start.addingTimeInterval(12 * h) } ?? 0
            if active != legIndex {
                legIndex = active
                let w = way(from: wrap24(b.tminUTC + offset), to: targets[active].hour, pace: trip.pace, baseline: b)
                legHours = w.hours
                targetOffset = offset + (w.direction == .advance ? -w.hours : w.direction == .delay ? w.hours : 0)
                legs.append(Leg(zone: targets[active].zone.identifier, direction: w.direction, hours: w.hours, firstDay: i))
            }
            // Hours later still needed (negative: earlier).
            let remainder = targetOffset - offset
            let toGo = abs(remainder)
            let lightWay: Direction = remainder > 0.25 ? .delay : remainder < -0.25 ? .advance : .none
            let planned = remainder > 0 ? min(step(trip.pace, .delay, b) * easing, remainder)
                : max(-step(trip.pace, .advance, b) * easing, remainder)
            let low = prevLow.map { $0.addingTimeInterval((24 + planned) * h) }
                ?? occurrence(ofUTCHour: wrap24(b.tminUTC + planned), after: start.addingTimeInterval(14 * h))
            let previous = prevLow ?? low.addingTimeInterval(-(24 + planned) * h)
            let travelling = !homeTime && start.addingTimeInterval(24 * h) > trip.departure
            let uncertainty = travelling && legHours > 0
                ? homeUncertainty + (travelUncertainty - homeUncertainty) * min(1, toGo / legHours) : homeUncertainty

            let bed = low.addingTimeInterval(-b.sleepToTmin * h)
            let wake = low.addingTimeInterval(b.tminToWake * h)
            let awakeStart = max(previous.addingTimeInterval(b.tminToWake * h), prevSleepEnd ?? .distantPast)
            // The first waking day after a landing: the flight ended after the night before began.
            let lastNight = prevBed ?? previous.addingTimeInterval(-b.sleepToTmin * h)
            let arrivesToday = flights.contains { $0.end > lastNight && $0.end <= bed }
            let todaysNaps = naps.filter { $0.start >= awakeStart && $0.start < bed }
            let items = dayItems(awake: (awakeStart, bed), sleep: (bed, wake), previous: previous, low: low,
                                 prevUncertainty: prevUncertainty, uncertainty: uncertainty, way: lightWay,
                                 melatonin: trip.melatonin == true && !homeTime, training: !homeTime, flights: flights,
                                 napped: !todaysNaps.isEmpty, longNap: arrivesToday || prevShort, placeAt: { livedAt($0).place })
            var darkUntil: Date?
            if lightWay == .advance, low > trip.arrival {
                var z = Calendar(identifier: .gregorian); z.timeZone = livedAt(low).zone
                let forced = z.startOfDay(for: low).addingTimeInterval(Double(trip.destWakeMinute) * 60)
                if forced > bed, forced < low.addingTimeInterval(uncertainty * h) { darkUntil = low.addingTimeInterval(uncertainty * h) }
            }
            let cutoff = bed.addingTimeInterval(-caffeineCutoffHours * h)
            let late = caffeine.filter { $0 >= max(cutoff, awakeStart) && $0 < wake }.sorted()

            // The night that ends the day: planned, or read.
            var move = planned, measured = false, nextReason: Reason?, nextEasing = 1.0, short = false
            if i < reports.count {
                measured = true
                let r = reports[i]
                if let n = r.night, !r.confounded {
                    let error = signedDiff(wrap24(utcHour(n.end) - b.tminToWake), utcHour(low))
                    move = nightMove(planned: planned, error: error)
                    nextReason = abs(error) >= 1 ? (error > 0 ? .sleptLater : .wokeEarlier) : nil
                } else {
                    // No night, or illness or a drink explains it: half the step, on trust.
                    move = planned / 2
                    nextReason = r.night == nil ? .noData : .otherCause
                }
                short = r.night.map { $0.minutes < b.usualMinutes - 90 } ?? false
                let poor = short || (r.night.flatMap { n in b.usualEfficiency.map { u in (n.efficiency ?? u) < u - 0.08 } } ?? false)
                nextEasing = (poor || r.recoveryLow) ? 0.75 : 1
                if r.recoveryLow { nextReason = .lowRecovery } else if poor, nextReason == nil { nextReason = .poorNight }
            }
            offset += move
            let settled = low.addingTimeInterval((move - planned) * h)
            let left = abs(targetOffset - offset)
            days.append(PlanDay(index: i, start: start, zone: zone.identifier, leg: legIndex, previousTmin: previous,
                                tmin: low, settledTmin: settled, uncertainty: uncertainty, direction: lightWay, toGo: left,
                                measured: measured, reason: reason, items: items, darkUntil: darkUntil, lateCaffeine: late))
            reason = nextReason; easing = nextEasing; prevShort = short
            prevLow = settled; prevUncertainty = uncertainty; prevSleepEnd = wake; prevBed = bed

            // Done: the last leg closed after landing, plus one day to confirm and the days the wearer added.
            if !homeTime, legIndex == targets.count - 1, start.addingTimeInterval(24 * h) > trip.arrival, left <= 0.25 {
                settledDays += 1
            }
            if settledDays > 1 + trip.extraDays, i >= trip.preDays + 1, i + 1 >= reports.count { break }
        }

        let last = targets.count - 1
        func onLocal(_ d: PlanDay) -> Bool {
            !homeTime && d.leg == last && d.start.addingTimeInterval(24 * h) > trip.arrival && d.toGo <= onLocalHours
        }
        let expected = days.first(where: onLocal)?.index
        let held = days.indices.dropLast().first { days[$0].measured && days[$0 + 1].measured && onLocal(days[$0]) && onLocal(days[$0 + 1]) }
        // On local time, training has no clock job: none from the first day after both nights were read.
        if let held { for k in days.indices where k >= held + 2 { days[k].items.removeAll { $0.kind == .training } } }
        return Schedule(mode: homeTime ? .homeTime : .shift, legs: legs, days: days, expectedOnLocalDay: expected,
                        onLocalTimeDay: held)
    }

    /// One day's items, each inside the waking day `awake` except the sleep itself.
    static func dayItems(awake: (Date, Date), sleep: (Date, Date), previous: Date, low: Date,
                         prevUncertainty: Double, uncertainty: Double, way: Direction, melatonin: Bool,
                         training: Bool, flights: [(start: Date, end: Date)], napped: Bool, longNap: Bool,
                         placeAt: (Date) -> Place?) -> [Item] {
        let h = 3600.0
        let (wakeAt, bed) = awake
        // Halfway between the two low points: light before it acts on the previous night's, after it on tonight's.
        let middle = previous.addingTimeInterval(low.timeIntervalSince(previous) / 2)
        func clip(_ a: Date, _ b: Date, from lo: Date = .distantPast, to hi: Date = .distantFuture) -> (Date, Date)? {
            let s = max(a, wakeAt, lo), e = min(b, bed, hi)
            return e > s ? (s, e) : nil
        }

        var seek: (Date, Date)?, avoid: [(Date, Date)] = []
        switch way {
        case .advance:
            // Light after the low point moves the clock earlier; before it, later.
            let s = max(previous.addingTimeInterval(prevUncertainty * h), wakeAt)
            seek = clip(s, s.addingTimeInterval(lightHours * h), to: middle)
            let e = low.addingTimeInterval(uncertainty * h)
            avoid = [clip(min(e, bed).addingTimeInterval(-lightHours * h), e, from: max(middle, seek?.1 ?? middle))].compactMap { $0 }
        case .delay:
            let e = low.addingTimeInterval(-uncertainty * h)
            seek = clip(min(e, bed).addingTimeInterval(-lightHours * h), e, from: middle)
            let s = previous.addingTimeInterval(-prevUncertainty * h)
            avoid = [clip(s, max(s, wakeAt).addingTimeInterval(lightHours * h), to: min(middle, seek?.0 ?? middle))].compactMap { $0 }
        case .none:
            avoid = [clip(previous.addingTimeInterval(-nearLowPointHours * h), previous.addingTimeInterval(nearLowPointHours * h)),
                     clip(low.addingTimeInterval(-nearLowPointHours * h), low.addingTimeInterval(nearLowPointHours * h))].compactMap { $0 }
        }

        var out: [Item] = [Item(kind: .sleep, start: sleep.0, end: sleep.1, inFlight: false)]
        func add(_ kind: ItemKind, _ span: (Date, Date)?, maxMinutes: Int? = nil) {
            guard let span else { return }
            out.append(Item(kind: kind, start: span.0, end: span.1, inFlight: false,
                            minutesPerHour: kind == .seekLight ? lightMinutesPerHour : nil, maxMinutes: maxMinutes))
        }
        add(.seekLight, seek)
        avoid.forEach { add(.avoidLight, $0) }
        // Light does not matter in the rest of the waking day.
        var t = wakeAt
        for block in ([seek].compactMap { $0 } + avoid).sorted(by: { $0.0 < $1.0 }) {
            if block.0 > t { add(.anyLight, (t, block.0)) }
            t = max(t, block.1)
        }
        if bed > t { add(.anyLight, (t, bed)) }

        // Naps: in the middle third of the waking day, off the seek-light block (sleep is dark). The longer one
        // only in the first half of that, so it ends far from bed, and only on a landing day or after a short
        // night. None once a nap was measured that day.
        if !napped {
            let span = bed.timeIntervalSince(wakeAt)
            var pieces = [(wakeAt.addingTimeInterval(span / 3), wakeAt.addingTimeInterval(2 * span / 3))]
            if let seek { pieces = pieces.flatMap { p in [(p.0, min(p.1, seek.0)), (max(p.0, seek.1), p.1)].filter { $0.1 > $0.0 } } }
            if let window = pieces.max(by: { $0.1.timeIntervalSince($0.0) < $1.1.timeIntervalSince($1.0) }) {
                let length = window.1.timeIntervalSince(window.0)
                if length >= Double(shortNapMinutes) * 60 { add(.shortNap, window, maxMinutes: shortNapMinutes) }
                if longNap, length / 2 >= Double(longNapMinutes) * 60 {
                    add(.longNap, (window.0, window.0.addingTimeInterval(length / 2)), maxMinutes: longNapMinutes)
                }
            }
        }
        add(.caffeine, clip(wakeAt, bed.addingTimeInterval(-caffeineCutoffHours * h)))
        if melatonin, way == .advance {
            let dlmo = low.addingTimeInterval(-dlmoBeforeTmin * h)
            add(.melatonin, clip(dlmo.addingTimeInterval(-melatoninEarliestBeforeDLMO * h), dlmo.addingTimeInterval(-melatoninLatestBeforeDLMO * h)))
        }
        // Training: inside the region that pushes the day's way, kept the clock's uncertainty from the turn to the
        // other way (the earlier of the two low points' turns when advancing, the later when delaying), awake, out of
        // the wind-down before bed, off naps, dark-light blocks and flights. The longest piece left, if 45 min or
        // more, cut to 3 h at its end farthest from the turn.
        if training, way != .none {
            let u = max(prevUncertainty, uncertainty) * h
            let lows = [previous, low.addingTimeInterval(-24 * h)]
            let region = way == .advance
                ? (previous.addingTimeInterval(max(trainingAdvanceFrom, prevUncertainty) * h), lows.min()!.addingTimeInterval(trainingAdvanceTurn * h - u))
                : (lows.max()!.addingTimeInterval(max(trainingDelayFrom * h, trainingDelayTurn * h + u)), low.addingTimeInterval(-(24 - trainingDelayTo) * h))
            var pieces = [clip(region.0, region.1, to: bed.addingTimeInterval(-windDownLead))].compactMap { $0 }
            let blocked = out.filter { [.shortNap, .longNap, .avoidLight].contains($0.kind) }.map { ($0.start, $0.end) }
                + flights.map { ($0.start, $0.end) }
            for b in blocked { pieces = pieces.flatMap { p in [(p.0, min(p.1, b.0)), (max(p.0, b.1), p.1)].filter { $0.1 > $0.0 } } }
            if let best = pieces.max(by: { $0.1.timeIntervalSince($0.0) < $1.1.timeIntervalSince($1.0) }),
               best.1.timeIntervalSince(best.0) >= Double(trainingMinMinutes) * 60 {
                let cap = trainingMaxHours * h
                add(.training, way == .advance ? (best.0, min(best.1, best.0.addingTimeInterval(cap)))
                    : (max(best.0, best.1.addingTimeInterval(-cap)), best.1))
            }
        }
        for f in flights { add(.stayAwake, clip(f.start, f.end)) }

        // Cut every item at take-off and landing so each piece is wholly on the plane or not.
        out = out.flatMap { item -> [Item] in
            if item.kind == .stayAwake { var i = item; i.inFlight = true; return [i] }
            let cuts = flights.flatMap { [$0.start, $0.end] }.filter { $0 > item.start && $0 < item.end }.sorted()
            let edges = [item.start] + cuts + [item.end]
            return zip(edges, edges.dropFirst()).map { s, e in
                var i = item; i.start = s; i.end = e
                i.inFlight = flights.contains { $0.start <= s && e <= $0.end }
                return i
            }
        }
        // Seek light on the ground, where the place is known: split at sunrise and sunset.
        out = out.flatMap { item -> [Item] in
            guard item.kind == .seekLight, !item.inFlight,
                  let place = placeAt(item.start.addingTimeInterval(item.end.timeIntervalSince(item.start) / 2)) else { return [item] }
            return daylight(item.start, item.end, place).map { s, e, day in
                var i = item; i.start = s; i.end = e; i.dark = !day; return i
            }
        }
        // Avoid light on the ground, where the place is known: whether the sun is up at any point of it.
        out = out.map { item in
            guard item.kind == .avoidLight, !item.inFlight,
                  let place = placeAt(item.start.addingTimeInterval(item.end.timeIntervalSince(item.start) / 2)) else { return item }
            var i = item; i.dark = !daylight(item.start, item.end, place).contains { $0.2 }; return i
        }
        let order = ItemKind.allCases
        return out.sorted { ($0.start, order.firstIndex(of: $0.kind)!) < ($1.start, order.firstIndex(of: $1.kind)!) }
    }

    /// `start`...`end` in runs of daylight and dark at the place, to 5 minutes.
    static func daylight(_ start: Date, _ end: Date, _ place: Place) -> [(Date, Date, Bool)] {
        var out: [(Date, Date, Bool)] = []
        var t = start
        while t < end {
            let next = min(end, t.addingTimeInterval(300))
            let mid = t.timeIntervalSince1970 + next.timeIntervalSince(t) / 2
            let day = SolarPosition.isDaylight(utc: mid, latitude: place.latitude, longitude: place.longitude)
            if let lastRun = out.last, lastRun.2 == day { out[out.count - 1].1 = next } else { out.append((t, next, day)) }
            t = next
        }
        return out
    }

    // MARK: Reminders

    /// Reminder moments for the whole schedule after `now`, sorted by time: a plan-start one, then light, wind-down,
    /// melatonin and the caffeine cut-off. A reminder that would fall in a sleep window moves to its wake; one
    /// that would then come after its item starts is dropped unless it is the cut-off. Throttled: `reminderGap`
    /// apart, at most `maxRemindersPerDay` per plan day, none in `quiet` (read in each day's zone), earlier
    /// kinds kept first. Taking the first N keeps the app inside the system's pending-notification limit.
    public static func reminders(_ s: Schedule, now: Date, quiet: QuietHours? = nil) -> [Reminder] {
        let items = s.days.flatMap { d in d.items.map { (day: d, item: $0) } }
        let sleeps = items.filter { $0.item.kind == .sleep }.map(\.item)
        func outOfBed(_ t: Date) -> Date { sleeps.first { $0.start <= t && t < $0.end }?.end ?? t }
        // A piece that continues one of its kind (cut at landing or at sunrise) gets no reminder of its own.
        func continues(_ i: Item) -> Bool { items.contains { $0.item.kind == i.kind && $0.item.end == i.start } }

        var candidates: [Reminder] = []
        if let day0 = s.days.first,
           let first = day0.items.first(where: { [.seekLight, .avoidLight, .sleep].contains($0.kind) }) {
            candidates.append(Reminder(kind: .planStart, fire: outOfBed(first.start.addingTimeInterval(-reminderLead)), itemID: first.id, day: 0))
        }
        for (day, item) in items where !continues(item) {
            let kind: ReminderKind, fire: Date
            switch item.kind {
            case .seekLight: (kind, fire) = (.seekLight, item.start.addingTimeInterval(-reminderLead))
            case .avoidLight: (kind, fire) = (.avoidLight, item.start.addingTimeInterval(-reminderLead))
            case .melatonin: (kind, fire) = (.melatonin, item.start.addingTimeInterval(-reminderLead))
            case .sleep: (kind, fire) = (.windDown, item.start.addingTimeInterval(-windDownLead))
            case .caffeine: (kind, fire) = (.caffeineCutoff, item.end)
            default: continue
            }
            let at = outOfBed(fire)
            if kind != .caffeineCutoff, at > item.start { continue }
            candidates.append(Reminder(kind: kind, fire: at, itemID: item.id, day: day.index))
        }

        func isQuiet(_ r: Reminder) -> Bool {
            guard let quiet else { return false }
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: s.days[r.day].zone) ?? .gmt
            let c = cal.dateComponents([.hour, .minute], from: r.fire)
            let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            return quiet.startMinute <= quiet.endMinute ? (m >= quiet.startMinute && m < quiet.endMinute)
                : (m >= quiet.startMinute || m < quiet.endMinute)
        }
        let order = ReminderKind.allCases
        var kept: [Reminder] = []
        for r in candidates.filter({ $0.fire > now && !isQuiet($0) })
            .sorted(by: { (order.firstIndex(of: $0.kind)!, $0.fire) < (order.firstIndex(of: $1.kind)!, $1.fire) }) {
            guard kept.filter({ $0.day == r.day }).count < maxRemindersPerDay,
                  kept.allSatisfy({ abs($0.fire.timeIntervalSince(r.fire)) >= reminderGap }) else { continue }
            kept.append(r)
        }
        return kept.sorted { $0.fire < $1.fire }
    }

    // MARK: The way home

    /// The plan home from a schedule: like `returnLeg(outbound:homeBaseline:bodyTminUTC:at:)`, starting from where the
    /// schedule's clock stood at `at` (the last night read or planned before it).
    public static func returnLeg(outbound: Trip, homeBaseline: Baseline, schedule: Schedule, at: Date) -> (trip: Trip, baseline: Baseline) {
        let wakeHours = homeBaseline.tminToWake * 3600
        let clock = schedule.days.last { $0.settledTmin.addingTimeInterval(wakeHours) <= at }?.settledTmin
            ?? schedule.days.first?.previousTmin
        var leg = returnLeg(outbound: outbound, homeBaseline: homeBaseline, bodyTminUTC: clock.map(utcHour) ?? homeBaseline.tminUTC, at: at)
        leg.trip.homePlace = outbound.destPlace
        leg.trip.destPlace = outbound.homePlace
        leg.trip.melatonin = outbound.melatonin
        return leg
    }
}
