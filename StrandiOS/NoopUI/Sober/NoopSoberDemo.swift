#if os(iOS)
import SwiftUI
import StrandAnalytics
import UserNotifications
import WhoopStore

/// `--noop-route sober --noop-sober-demo <state>`, in every build (the test phone runs Release): the page shows sample
/// counters held in memory, so each state can be pictured without touching the wearer's data. While they show, nothing of
/// Sober is read or written. States: `empty` (the question), `start` (Alcohol picked, with its safety note), `day1`,
/// `day23` (with a reason), `milestone` (30 days today), `three` (three counters, one still ahead), `year3`, `urge`,
/// `do-something`, `reach`, `passed`, `slip`, `had-some`,
/// `again` (two days after a start again, the chips of 40 days kept) and `year8` (eight years after an earlier 40 days, so its first chips have two dates and a long reason).
/// From batch 2: `start-cut`, `start-gambling`, `start-drugs`; the clock card in `morning`, `hard`, `evening`, `evening-done` and
/// `day-after` (opioids, a slip yesterday); `ask-drug`, `ask-vape`; `treat`; `goal`, `goal-again` (an ended counter for the same habit), `goal-new`, `goal-over`, `goal-phone`;
/// `looking-back`, `looking-back-few`, `own`; `break`, `ended` and `ended-only`; `urge-phone`, `do-gambling`, `reach-gambling`.
/// From batch 3, the notices: `notices`, `notices-off`, `notices-blocked`, `notices-new` (iOS not asked yet), `notices-details` and `notices-start`
/// hold the sheet's choices; `paused`, `returned` and `goal-hour` are pages; `check-on-me` and `check-blocked` the urge screen. Without the argument, nothing of it runs.
/// From batch 5, the lock: `locked` (the page), `urge-locked`, `do-locked`, `reach-locked` and `slip-locked` (the urge screen while locked), `lock-on` and
/// `lock-no-passcode` (the setting). In a picture nobody is asked for Face ID.
@MainActor
enum NoopSoberDemo {
    /// The state on show: the launch argument, or the one the picture walk is on.
    static var state: String? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--noop-sober-demo"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }()

    /// The page's states, for the picture walk. `start` goes first: it is the one the page reads as it appears.
    /// The start pages stand between others, so each is built anew with its own habit picked.
    static let pages = ["start", "day1", "start-cut", "day23", "start-gambling", "milestone", "start-drugs", "three", "year3", "year8", "again",
                        "morning", "hard", "evening", "evening-done", "day-after", "ask-drug", "ask-vape", "treat",
                        "goal", "goal-new", "goal-over", "goal-phone", "looking-back", "break", "paused", "returned", "goal-hour", "ended-only", "locked", "empty"]
    static let urges: [String: NoopSoberUrge.Step] = ["urge": .breathe, "do-something": .act, "reach": .reach, "passed": .passed, "had-some": .slip,
                                                      "urge-phone": .breathe, "do-gambling": .act, "reach-gambling": .reach,
                                                      "check-on-me": .breathe, "check-blocked": .breathe,
                                                      "urge-locked": .breathe, "do-locked": .act, "reach-locked": .reach, "slip-locked": .slip]
    /// The sheets of batch 2, each over the state it is pictured in: picture name, sheet name.
    static let sheets: [(state: String, shots: [(name: String, sheet: String)])] = [
        ("looking-back", [("sober-looking-back-full", "sober-looking-back"), ("sober-hours-learned", "sober-hours")]),
        ("looking-back-few", [("sober-looking-back-few", "sober-looking-back")]),
        ("treat", [("sober-hours", "sober-hours"), ("sober-treat-edit", "sober-treat"), ("sober-details-treat", "sober-details")]),
        ("ask-vape", [("sober-edit-vaping", "sober-edit"), ("sober-add", "sober-add"), ("sober-add-vaping", "sober-add-vaping")]),
        ("own", [("sober-pack", "sober-pack")]),
        ("day-after", [("sober-slip-opioids", "sober-slip")]),
        ("day23", [("sober-leave", "sober-leave"), ("sober-leave-end", "sober-leave-end"), ("sober-edit", "sober-edit")]),
        ("ended", [("sober-ended", "sober-ended"), ("sober-ended-one", "sober-ended-one"),
                   ("sober-ended-older", "sober-ended-older"), ("sober-bring-back", "sober-bring-back")]),
        ("goal", [("sober-goal-edit", "sober-goal-edit")]),
        ("notices", [("sober-notices", "sober-notices")]),
        ("notices-off", [("sober-notices-off", "sober-notices")]),
        ("notices-blocked", [("sober-notices-blocked", "sober-notices")]),
        ("notices-new", [("sober-notices-new", "sober-notices")]),
        ("notices-details", [("sober-notices-details", "sober-notices")]),
        ("notices-start", [("sober-notices-start", "sober-notices-start")]),
        ("day1", [("sober-lock", "sober-lock")]),
        ("lock-on", [("sober-lock-on", "sober-lock")]),
        ("lock-no-passcode", [("sober-lock-no-passcode", "sober-lock")]),
        ("goal-again", [("sober-goal-quit", "sober-goal-quit")]),
    ]

    /// What the notices' sheet shows in a picture, in the place of the wearer's choices and iOS's answer.
    static var notices: (choices: SoberNoticeChoices, status: UNAuthorizationStatus)? {
        let usual: Set<SoberNoticePlan.Kind> = [.hard, .chip, .after, .planned]
        func held(_ on: Set<SoberNoticePlan.Kind>, _ status: UNAuthorizationStatus, details: Bool = false) -> (choices: SoberNoticeChoices, status: UNAuthorizationStatus) {
            (SoberNoticeChoices(on: on, eveningAt: 21 * 60 + 30, details: details), status)
        }
        switch state {
        case "notices": return held(usual.union([.morning, .evening]), .authorized)
        case "notices-off": return held([], .authorized)
        case "notices-blocked": return held(usual, .denied)
        case "notices-new", "notices-start": return held(usual, .notDetermined)
        case "notices-details": return held(usual, .authorized, details: true)
        default: return nil
        }
    }

    static var picked: SoberPack? {
        switch state {
        case "start", "start-cut", "ended-only": .alcohol
        case "start-gambling": .gambling
        case "start-drugs": .drugs
        default: nil
        }
    }
    static var cuts: Bool { state == "start-cut" }

    /// The minute of the day a picture is taken in, so none depends on the clock.
    static var minute: Int? {
        switch state {
        case nil: nil
        case "morning", "day-after": 8 * 60
        case "hard": 19 * 60
        case "evening", "evening-done": 21 * 60 + 30
        default: 14 * 60
        }
    }

    /// Puts the counters of `next` in the store's place.
    static func hold(_ next: String) {
        state = next
        SoberLock.shared.held = switch next {
        case "locked", "urge-locked", "do-locked", "reach-locked", "slip-locked": .locked
        case "lock-on": .open
        case "lock-no-passcode": .noPasscode
        default: nil
        }
        SoberStore.shared.sample = shown(next, now: Int(Date().timeIntervalSince1970))
    }

    /// For an urge state, opens the screen on its step.
    static func openUrge(navigation: NoopNavigation, repo: Repository) async {
        guard let step = state.flatMap({ urges[$0] }) else { return }
        await SoberStore.shared.reload(repo)
        navigation.openSoberUrge(repo: repo)
        navigation.soberUrge?.step = step
    }

    /// The stage, for the picture walk: a chip in the hand by its front or back, and the moment where it comes to rest.
    static let lifts = ["sober-chip", "sober-chip-back", "sober-chip-georgian", "sober-chip-second",
                        "sober-moment-day", "sober-moment-30", "sober-moment-year", "sober-moment-two"]

    static func lift(_ name: String) -> NoopChipLift? {
        let now = Int(Date().timeIntervalSince1970)
        func chip(_ days: Int, _ target: DetoxLog.Target = .kind(.alcohol), again: Int? = nil, reason: String? = nil, language: String? = nil) -> NoopChipShown {
            NoopChipShown(chip: SoberChip(days: days), target: target,
                          back: NoopChipBack(earned: again == nil ? now : now - 200 * SoberMath.day, again: again, reason: reason, language: language),
                          earned: now, again: again != nil)
        }
        switch name {
        case "sober-chip": return NoopChipLift(chip: chip(1_825))
        case "sober-chip-back": return NoopChipLift(chip: chip(365, reason: longReason), turned: true)
        case "sober-chip-georgian":
            return NoopChipLift(chip: chip(730, reason: "მინდა, დილით შვილებთან ერთად ვიყო და ყველაფერი მახსოვდეს.", language: "ka"), turned: true)
        case "sober-chip-second":
            return NoopChipLift(chip: chip(30, again: now, reason: String(localized: "I want to be there in the mornings.")), turned: true)
        case "sober-moment-day": return NoopChipLift(chip: chip(1), way: .rest)
        case "sober-moment-30": return NoopChipLift(chip: chip(30), way: .rest)
        case "sober-moment-year": return NoopChipLift(chip: chip(365), way: .rest)
        case "sober-moment-two": return NoopChipLift(chip: chip(90), second: chip(30, .kind(.sugar)), way: .rest)
        default: return nil
        }
    }

    /// Longer than a chip's back holds, so the cut shows.
    private static let longReason = "I want to be there in the mornings, remember every evening, and be someone my children can call at any hour of the night."

    /// Back to the wearer's own counters.
    static func end(repo: Repository) async {
        state = nil
        SoberStore.shared.sample = nil
        SoberLock.shared.held = nil
        await SoberStore.shared.reload(repo)
    }

    /// Nights before and since, for a counter old enough to have them.
    static func comparison(_ counter: DetoxLog.State) -> DetoxLog.Comparison? {
        guard SoberStore.shared.sample != nil else { return nil }
        let days = counter.days(now: Int(Date().timeIntervalSince1970))
        guard days >= DetoxLog.minNights else { return DetoxLog.Comparison(duringNights: min(days, 6), beforeNights: 28, changes: []) }
        return DetoxLog.Comparison(duringNights: min(days, 1_000), beforeNights: 28, changes: [
            .init(metric: .hrv, before: 48, during: 56), .init(metric: .restingHR, before: 58, during: 54),
            .init(metric: .sleep, before: 412, during: 441), .init(metric: .recovery, before: 58, during: 66),
        ])
    }

    private static func shown(_ state: String, now: Int) -> SoberStore.Shown {
        func counter(_ target: DetoxLog.Target, hours: Double, setup: DetoxLog.Setup = .init()) -> DetoxLog.State {
            let start = now - Int(hours * 3_600)
            let row = LogEntryRow(id: DetoxLog.idPrefix + "demo-" + target.key, deviceId: LogBook.deviceId, item: DetoxLog.item,
                                  day: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(start))), start: start, answer: true,
                                  source: LogBook.Source.sheet.rawValue, note: target.key, createdAt: start)
            return DetoxLog.State(row: row, target: target, setup: setup, started: start, lastSlip: nil, slips: 0, noted: 0, longest: max(0, now - start))
        }
        let cost = DetoxLog.Setup(moneyPerDay: 9, currency: "EUR", minutesPerDay: 70)
        let plan = SoberPlan(reason: String(localized: "I want to be there in the mornings."), plan: String(localized: "I put my shoes on and walk to the park."),
                             person: .init(name: "Maria", phone: "+30 210 000 0000"))
        var asked = SoberPlan()
        asked.vapeAsked = true
        let main: DetoxLog.State
        switch state {
        case "empty", "start", "start-cut", "start-gambling", "start-drugs": return .init()
        case "day1": return .init(counters: [counter(.kind(.smoking), hours: 6.4)], plans: [DetoxLog.idPrefix + "demo-smoking": asked])
        case "evening-done":
            main = counter(.kind(.alcohol), hours: 23 * 24 + 6.2, setup: cost)
            return .init(counters: [main], plans: [main.id: plan], days: [NoopCycleDay.day(): SoberDay(promise: true, felt: .okay)])
        case "day-after":
            var fresh = counter(.own("Opioids"), hours: 12 * 24)
            fresh.lastSlip = now - SoberMath.day
            fresh.slips = 1
            fresh.closed = [.init(from: fresh.started, to: now - SoberMath.day)]
            fresh.longest = 11 * SoberMath.day
            return .init(counters: [fresh], plans: [fresh.id: plan], moments: [fresh.id: [.init(at: now - SoberMath.day, kind: .slip, trigger: .stress)]])
        case "ask-drug": return .init(counters: [counter(.kind(.drugs), hours: 60 * 24)])
        case "ask-vape": return .init(counters: [counter(.kind(.smoking), hours: 60 * 24)])
        case "break": return .init(counters: [counter(.kind(.sugar), hours: 4 * 24 + 9)], resting: [counter(.kind(.alcohol), hours: 23 * 24 + 6.2)])
        case "ended", "ended-only":
            func ended(_ target: DetoxLog.Target, from: Int, to: Int) -> LogEntryRow {
                var row = counter(target, hours: Double(from * 24)).row
                row.end = now - to * SoberMath.day
                return row
            }
            var older = ended(.kind(.alcohol), from: 260, to: 230)
            older.id += "-older"
            let rows = [ended(.kind(.alcohol), from: 64, to: 20), ended(.own("Phone"), from: 150, to: 141), older]
            return .init(counters: state == "ended" ? [counter(.kind(.sugar), hours: 4 * 24 + 9)] : [], plans: [rows[0].id: plan], ended: rows)
        case "own": return .init(counters: [counter(.own("Late snacks"), hours: 9 * 24)])
        case "treat":
            main = counter(.kind(.alcohol), hours: 23 * 24 + 6.2, setup: cost)
            var written = plan
            written.treat = .init(name: String(localized: "New running shoes"), price: 320, currency: "EUR")
            return .init(counters: [main], plans: [main.id: written])
        case "looking-back":
            main = counter(.kind(.alcohol), hours: 84 * 24, setup: cost)
            return .init(counters: [main], plans: [main.id: plan], moments: [main.id: moments(now)],
                         hours: [main.id: .init(all: .init(start: 18, inside: 11, of: 20))])
        case "looking-back-few":
            main = counter(.kind(.alcohol), hours: 9 * 24, setup: cost)
            return .init(counters: [main], plans: [main.id: plan], moments: [main.id: [.init(at: now - 3 * SoberMath.day, kind: .noted)]])
        case "goal": return .init(goals: [goal(.kind(.alcohol), .init(limit: 6, unit: .drinks, freeDays: 2, usual: 14, price: 5, currency: "EUR"),
                                               days: 40, used: [0, 2, 1], planned: 1, kept: 180, now: now)])
        case "goal-hour":
            var timed = goal(.kind(.alcohol), .init(limit: 6, unit: .drinks), days: 12, used: [1], planned: 2, now: now)
            timed.plannedHour = [NoopCycleDay.day(): 19]
            return .init(goals: [timed])
        case "paused":
            main = counter(.kind(.alcohol), hours: 23 * 24 + 6.2, setup: cost)
            var set = plan
            set.hour = 18
            return .init(counters: [main], plans: [main.id: set])
        case "goal-again":
            var old = counter(.kind(.alcohol), hours: 64 * 24).row
            old.end = now - 20 * SoberMath.day
            return .init(goals: [goal(.kind(.alcohol), .init(limit: 6, unit: .drinks, freeDays: 2), days: 12, used: [0, 2, 1], now: now)], ended: [old])
        case "goal-new": return .init(goals: [goal(.kind(.smoking), .init(limit: 40, unit: .cigarettes), days: 0, used: [], now: now)])
        case "goal-over": return .init(goals: [goal(.kind(.caffeine), .init(limit: 7, unit: .cups), days: 12, used: [3, 3, 3], now: now)])
        case "goal-phone": return .init(goals: [goal(.own("Phone"), .init(limit: 14, unit: .hours), days: 12, used: [2, 3], now: now)])
        case "urge-phone": return .init(counters: [counter(.own("Phone"), hours: 5 * 24)])
        case "do-gambling", "reach-gambling": return .init(counters: [counter(.own("Gambling"), hours: 5 * 24)])
        case "milestone": main = counter(.kind(.alcohol), hours: 30 * 24 + 2, setup: cost)
        case "year8":
            var old = counter(.kind(.alcohol), hours: Double(8 * 365 + 12) * 24, setup: cost)
            old.closed = [.init(from: old.started - 60 * SoberMath.day, to: old.started - 20 * SoberMath.day)]
            var written = plan
            written.reason = longReason
            written.reasonOnChips = true
            return .init(counters: [old], plans: [old.id: written])
        case "again":
            var fresh = counter(.kind(.alcohol), hours: 42 * 24 + 5, setup: cost)
            fresh.lastSlip = now - 2 * SoberMath.day - 3_600
            fresh.slips = 1
            fresh.closed = [.init(from: fresh.started, to: fresh.lastSlip ?? now)]
            fresh.longest = 40 * SoberMath.day
            return .init(counters: [fresh], plans: [fresh.id: plan])
        case "year3": main = counter(.kind(.alcohol), hours: Double(3 * 365 + 42) * 24 + 5, setup: cost)
        case "three":
            main = counter(.kind(.alcohol), hours: 23 * 24 + 6.2, setup: cost)
            return .init(counters: [main, counter(.kind(.sugar), hours: 4 * 24 + 9), counter(.own("Social media"), hours: -38)],
                         plans: [main.id: plan])
        default: main = counter(.kind(.alcohol), hours: 23 * 24 + 6.2, setup: cost)
        }
        return .init(counters: [main], plans: [main.id: plan])
    }
}

private extension NoopSoberDemo {
    /// A goal `days` old. `used` is what was had on this week's first days; those after today are left out.
    static func goal(_ target: DetoxLog.Target, _ setup: SoberGoal.Setup, days: Int, used: [Double], planned: Double? = nil, kept: Double? = nil,
                     now: Int) -> SoberGoal.State {
        let at = Date(timeIntervalSince1970: TimeInterval(now)), start = at.addingTimeInterval(-Double(days) * 86_400)
        let week = SoberGoal.weekDays(at, calendar: .current), today = NoopCycleDay.day()
        // A week that began today shows all of it on today, so the figure is the same any day.
        var had: [String: Double] = [:]
        for (i, amount) in used.enumerated() { had[min(week[i], today), default: 0] += amount }
        return .init(row: SoberGoal.goalRow(target, setup: setup, start: start, day: Repository.localDayKey(start)), target: target, setup: setup, week: week,
                     used: had, planned: planned.map { [today: $0] } ?? [:], kept: kept)
    }

    /// A quarter with 24 urges, most in the evening, one slip and one noted.
    static func moments(_ now: Int) -> [SoberMoment] {
        let midnight = Int(Calendar.current.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(now))).timeIntervalSince1970)
        let hours = [18, 19, 20, 13, 18, 19, 8, 20, 19, 22, 18, 16, 19, 20, 11, 18, 21, 19, 9, 18, 20, 15, 19, 18]
        let triggers: [SoberUrge.Trigger?] = [.stress, .people, nil, .stress, .tired, .bored], helped: [SoberUrge.Help?] = [.moving, .breathing, nil, .moving, .someone]
        return hours.enumerated().map { i, hour in
            SoberMoment(at: midnight - (1 + i * 3) * SoberMath.day + hour * 3_600, kind: i == 6 ? .slip : i == 14 ? .noted : i % 5 == 4 ? .urge : .passed,
                        trigger: triggers[i % 6], helped: helped[i % 5])
        }.reversed()
    }
}

/// Every chip with a design of its own and one year between them, for the picture walk: at 300 pt in two parts (the walk scrolls
/// eight screens at most), or all of them at the three small sizes.
struct NoopChipGallery: View {
    enum Part: String { case days, years, small }
    let part: Part
    private static let early = [1, 3, 7, 14, 30, 60, 90, 180], late = (Array(1...10) + [13, 15, 20, 25, 30, 40, 50]).map { $0 * 365 }
    private var small: Bool { part == .small }
    private var shown: [Int] { switch part { case .days: Self.early; case .years: Self.late; case .small: Self.early + Self.late } }

    var body: some View {
        ScrollView {
            VStack(spacing: small ? NoopSpace.s : NoopSpace.l) {
                ForEach(shown, id: \.self) { days in
                    let chip = SoberChip(days: days)
                    if small {
                        HStack(spacing: NoopSpace.l) {
                            ForEach([96, 56, 36] as [CGFloat], id: \.self) { NoopChipStill(chip: chip, size: $0) }
                        }
                    } else {
                        NoopChipStill(chip: chip, size: 300)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, NoopSpace.xl)
        }
        .noopPageSheetHeader("Your chips")
        .background(NoopCanvasFill())
    }
}
#endif
