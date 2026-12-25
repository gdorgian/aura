#if os(iOS)
import SwiftUI

// MARK: - A day worth sharing
//
// On a notable day — a very high or very low recovery, a very short, very long or near-perfect night, a big
// strain, a Sunday's week — Today shows one playful line with Share and a close. At most one
// a day: the first kind shown holds the day, and a close or a share puts it away until tomorrow. Each kind's
// lines rotate so the same one does not come back within two weeks. Nothing shows without a score.

enum AuraShareMoment: String, CaseIterable {
    case recovery, sleep, strain
    /// Sundays: the week in review (roadmap step 7, 4 Nov 2026).
    case week
    /// Recovery 20 or under.
    case lowRecovery
    /// Under five hours asleep.
    case shortNight
    /// Ten hours or more asleep.
    case longNight

    /// The bookkeeping keys: today's kind and whether it was put away, and the day each line was last shown.
    static let dayKey = "aura.share.moment.day"
    static let linesKey = "aura.share.moment.lines"
    /// No line comes back sooner than this, in days.
    static let rotationDays = 14

    static let store = UserDefaults.bookkeeping(moving: [dayKey, linesKey])

    /// The day as a whole number, so days apart is a subtraction.
    static func dayNumber(_ date: Date) -> Int { Calendar.current.ordinality(of: .day, in: .era, for: date) ?? 0 }

    /// Every kind today's numbers qualify for, strongest first. A missing score qualifies for nothing.
    static func found(_ r: NoopRingValues, weekReady: Bool, sunday: Bool) -> [AuraShareMoment] {
        var found: [AuraShareMoment] = []
        if sunday && weekReady { found.append(.week) }
        if let v = r.recovery {
            if v >= 85 { found.append(.recovery) }
            if v <= 20 { found.append(.lowRecovery) }
        }
        if let m = r.sleepMinutes, m > 0 {
            if m < 300 { found.append(.shortNight) }
            if m >= 600 { found.append(.longNight) }
            if let s = r.sleep, s >= 0.9, m >= 420, m < 600 { found.append(.sleep) }
        }
        if let v = r.strain, v >= 75 { found.append(.strain) }
        return found
    }

    /// Today's moment; nil on an ordinary day, and for the rest of a day whose moment was put away.
    static func current(_ r: NoopRingValues, weekReady: Bool = false, now: Date = Date(),
                        defaults: UserDefaults = store) -> AuraShareMoment? {
        let sunday = Calendar.current.component(.weekday, from: now) == 1
        #if DEBUG
        // `--noop-designed-cards`: a sleep worth sharing, for the win medals.
        if CommandLine.arguments.contains("--noop-designed-cards") { return .sleep }
        // `--aura-moment lowRecovery`: any kind, for checking its lines.
        if let i = CommandLine.arguments.firstIndex(of: "--aura-moment"), i + 1 < CommandLine.arguments.count,
           let kind = AuraShareMoment(rawValue: CommandLine.arguments[i + 1]) { return kind }
        #endif
        let found = found(r, weekReady: weekReady, sunday: sunday)
        guard let mark = Mark(defaults.string(forKey: dayKey)), mark.day == dayNumber(now) else { return found.first }
        // The day already has its moment: the same one while it still holds, none once put away.
        return !mark.away && found.contains(mark.kind) ? mark.kind : nil
    }

    /// What today's moment did: "day|kind|away".
    struct Mark: Equatable {
        let day: Int
        let kind: AuraShareMoment
        let away: Bool

        init(day: Int, kind: AuraShareMoment, away: Bool) {
            self.day = day
            self.kind = kind
            self.away = away
        }

        init?(_ text: String?) {
            let parts = text?.split(separator: "|").map(String.init) ?? []
            guard parts.count == 3, let day = Int(parts[0]), let kind = AuraShareMoment(rawValue: parts[1]) else { return nil }
            self.init(day: day, kind: kind, away: parts[2] == "1")
        }

        var text: String { "\(day)|\(kind.rawValue)|\(away ? 1 : 0)" }
    }

    /// The moment showed today: it holds the day, and its line is logged for the rotation. Writes once a day.
    func shown(now: Date = Date(), defaults: UserDefaults = Self.store) {
        let day = Self.dayNumber(now)
        if let mark = Mark(defaults.string(forKey: Self.dayKey)), mark.day == day { return }
        defaults.setIfChanged(Mark(day: day, kind: self, away: false).text, forKey: Self.dayKey)
        var log = (defaults.dictionary(forKey: Self.linesKey) as? [String: Int]) ?? [:]
        log["\(rawValue).\(lineIndex(day: day, defaults: defaults))"] = day
        defaults.setIfChanged(log, forKey: Self.linesKey)
    }

    /// Closed or shared: nothing more until tomorrow.
    func putAway(now: Date = Date(), defaults: UserDefaults = Self.store) {
        defaults.setIfChanged(Mark(day: Self.dayNumber(now), kind: self, away: true).text, forKey: Self.dayKey)
    }

    /// Which of the kind's lines today shows: the day's turn in the list, skipping any line shown in the last two
    /// weeks (today's own stays), else the one shown longest ago.
    func lineIndex(day: Int, defaults: UserDefaults = Self.store) -> Int {
        let n = lines.count
        let log = (defaults.dictionary(forKey: Self.linesKey) as? [String: Int]) ?? [:]
        let order = (0..<n).map { (abs(day) + $0) % n }
        func last(_ i: Int) -> Int? { log["\(rawValue).\(i)"] }
        if let free = order.first(where: { i in last(i).map { $0 == day || day - $0 >= Self.rotationDays } ?? true }) {
            return free
        }
        return order.min { (last($0) ?? .min) < (last($1) ?? .min) } ?? 0
    }

    /// The line for today: a short title and the line under it.
    func line(day: Int, defaults: UserDefaults = Self.store) -> (title: String, message: String) {
        lines[lineIndex(day: day, defaults: defaults)]
    }

    var origin: AuraShareOrigin {
        switch self {
        case .recovery, .lowRecovery: .metric(.recovery)
        case .sleep, .shortNight, .longNight: .sleep
        case .strain: .metric(.strain)
        case .week: .week
        }
    }

    /// The score's own colour, as its header draws it.
    func tint(_ r: NoopRingValues) -> Color {
        let family = NoopHeroFamily.current
        switch self {
        case .recovery, .lowRecovery: return family.dayColor(.recovery, r.recovery ?? 67)
        case .sleep, .shortNight, .longNight: return family.dayColor(.sleep, (r.sleep ?? 0.85) * 100)
        case .strain: return family.dayColor(.strain, r.strain ?? 0)
        case .week: return NoopHTMLColor.blue
        }
    }

    /// The symbol on the moment's win medal.
    var symbol: String {
        switch self {
        case .recovery: "bolt.heart.fill"
        case .lowRecovery: "battery.25"
        case .sleep: "moon.zzz.fill"
        case .shortNight: "moon.fill"
        case .longNight: "bed.double.fill"
        case .strain: "flame.fill"
        case .week: "calendar"
        }
    }

    /// Aura's own lines: kind, never shaming.
    var lines: [(title: String, message: String)] {
        switch self {
        case .recovery: [
            (String(localized: "Fully charged and ready"), String(localized: "Your body did its homework overnight.")),
            (String(localized: "Green light, open road"), String(localized: "A good day to push, or to show off.")),
            (String(localized: "Recovery says: let's go"), String(localized: "Days like this are rare. Use it well.")),
            (String(localized: "Main character energy"), String(localized: "Your body is ready for whatever today brings.")),
            (String(localized: "Battery: suspiciously full"), String(localized: "Whatever you did yesterday, do it again.")),
            (String(localized: "Peak form unlocked"), String(localized: "Worth a share, and worth a hard session.")),
            (String(localized: "Your body sent a thank-you note"), String(localized: "All that rest paid off.")),
        ]
        case .lowRecovery: [
            (String(localized: "Battery saver mode: on"), String(localized: "Your body asked for a slow day. Let it have one.")),
            (String(localized: "Recovery is running on fumes"), String(localized: "A weather report, not a verdict. Take it easy.")),
            (String(localized: "Today is a sofa-shaped day"), String(localized: "Low tank, no shame. Rest counts as training.")),
            (String(localized: "Your body filed for a day off"), String(localized: "Approve it: easy moves, early night.")),
            (String(localized: "Recovery is buffering"), String(localized: "Water, daylight and an early bed help it load.")),
            (String(localized: "Low battery, high wisdom"), String(localized: "The smart move today is the gentle one.")),
            (String(localized: "Running on one bar"), String(localized: "Everyone gets these days. Tomorrow is often kinder.")),
            (String(localized: "Plot twist: rest day"), String(localized: "Your body wrote today's plan. Follow it.")),
        ]
        case .sleep: [
            (String(localized: "Sleep: nailed it"), String(localized: "A near-perfect night. Frame it, or share it.")),
            (String(localized: "A textbook night"), String(localized: "Long enough, deep enough, steady enough.")),
            (String(localized: "Gold-medal sleeping"), String(localized: "Your pillow deserves a raise.")),
            (String(localized: "Dream team performance"), String(localized: "A night like this is worth a little bragging.")),
            (String(localized: "Slept like it was your job"), String(localized: "And you got promoted.")),
            (String(localized: "Night shift: top marks"), String(localized: "This is what good sleep looks like.")),
        ]
        case .shortNight: [
            (String(localized: "Sleep took the express train"), String(localized: "A short night. Go gentle, and head to bed a little early.")),
            (String(localized: "Tonight: the director's cut"), String(localized: "Last night was the trailer. Give tonight the full length.")),
            (String(localized: "The pillow barely met you"), String(localized: "It happens. An early night is the best fix.")),
            (String(localized: "Speed-run sleep"), String(localized: "Short nights add up. Tonight, give it a full one.")),
            (String(localized: "Running on a power nap"), String(localized: "Easy on the hard stuff today. It happens to everyone.")),
            (String(localized: "Short night, long day"), String(localized: "Daylight, water and a kind pace will help.")),
        ]
        case .longNight: [
            (String(localized: "Hibernation complete"), String(localized: "A long night. Your body clearly had plans for it.")),
            (String(localized: "The bed won this round"), String(localized: "A big night of sleep. Notice how today feels.")),
            (String(localized: "Double-digit sleep. Respect."), String(localized: "Your body took everything it needed.")),
            (String(localized: "Snooze level: legendary"), String(localized: "Catching up on sleep is allowed.")),
            (String(localized: "Fully rebooted"), String(localized: "That was a long one. Enjoy the clear head.")),
            (String(localized: "Sleep marathon finished"), String(localized: "Long nights often mean your body was catching up.")),
        ]
        case .strain: [
            (String(localized: "You absolutely went for it"), String(localized: "A big strain day. Refuel, then rest well.")),
            (String(localized: "Your legs have filed a complaint"), String(localized: "A huge day. Tonight's sleep is part of the work.")),
            (String(localized: "Today was a lot, in a good way"), String(localized: "Food, water, early bed. You earned all three.")),
            (String(localized: "Effort level: legendary"), String(localized: "Worth a share. Then worth a long night.")),
            (String(localized: "That one goes in the books"), String(localized: "Big days build you when you rest after them.")),
            (String(localized: "Sofa: earned"), String(localized: "A day this big asks for a calm evening.")),
        ]
        case .week: [
            (String(localized: "Your week, wrapped"), String(localized: "Seven days in one card. Share it?")),
            (String(localized: "Week in review: ready"), String(localized: "See how the last seven days added up.")),
            (String(localized: "Seven days, one picture"), String(localized: "Your week at a glance, ready to share.")),
            (String(localized: "The weekly recap is in"), String(localized: "Recovery, sleep and strain, all seven days.")),
            (String(localized: "Another week in the books"), String(localized: "A look back before the next one starts.")),
            (String(localized: "Sunday summary time"), String(localized: "Your week in one card.")),
        ]
        }
    }
}

/// The line itself: the moment, Share, and a close. Sits between Today's header and the rings, pointing down at them.
struct AuraShareMomentBanner: View {
    let rings: NoopRingValues
    let record: NoopDayRecord
    /// The last seven days, when there is a week worth showing.
    let week: AuraShareWeek?
    @State private var moment: AuraShareMoment?
    /// Today's line for the moment, read once with it.
    @State private var line: (title: String, message: String)?

    /// The moment is chosen here, not in `onAppear`: with no moment the banner draws nothing, and nothing
    /// drawn never appears, so it was never chosen.
    init(rings: NoopRingValues, record: NoopDayRecord, week: AuraShareWeek?) {
        self.rings = rings
        self.record = record
        self.week = week
        let moment = AuraShareMoment.current(rings, weekReady: week?.isReady == true)
        _moment = State(initialValue: moment)
        _line = State(initialValue: moment?.line(day: AuraShareMoment.dayNumber(Date())))
    }
    @State private var open = false
    @Environment(\.noopSkyBehind) private var skyBehind
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Group {
            if let moment, let line {
                let shape = AuraMomentBubble()
                HStack(spacing: NoopSpace.s) {
                    // The win medal the stack card wore, in the trophy case's struck metal, at chip size.
                    NoopMedal(title: "", symbol: moment.symbol, enamel: moment.tint(rings), state: .earned(.five), size: .chip)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.title)
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text(line.message)
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                    }
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    NoopActionButton(title: "Share", size: .small, fullWidth: false) {
                        moment.putAway()
                        open = true
                    }
                    Button { putAway(moment) } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                            .foregroundStyle(NoopHTMLColor.faint)
                            .frame(width: 28, height: 28)
                            .noopHitTarget()
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityLabel("Not now")
                }
                .padding(.leading, NoopSpace.m).padding(.trailing, NoopSpace.xs).padding(.vertical, NoopSpace.xs)
                .padding(.bottom, AuraMomentBubble.pointer)
                // See-through over the weather sky, as Today's cards are; no live glass for one line.
                .background(shape.fill(NoopHTMLColor.card(sky: skyBehind && !reduceTransparency)))
                .overlay(shape.stroke(moment.tint(rings).opacity(0.25), lineWidth: 0.5))
                .padding(.bottom, NoopSpace.s)
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                .auraShareSheet(isPresented: $open) {
                    .build(origin: moment.origin, record: record, week: week)
                }
            }
        }
        // It holds the day from the first time it shows: one moment a day, and its line logged for the rotation.
        .onAppear { moment?.shown() }
        .onChange(of: rings) { _, r in
            guard moment == nil, let next = AuraShareMoment.current(r, weekReady: week?.isReady == true) else { return }
            line = next.line(day: AuraShareMoment.dayNumber(Date()))
            noopWithAnimation(NoopMotion.reveal) { moment = next }
            next.shown()
        }
    }

    /// Closed: gone until tomorrow.
    private func putAway(_ moment: AuraShareMoment) {
        moment.putAway()
        noopWithAnimation(NoopMotion.fadeOut) { self.moment = nil }
    }
}

/// The banner's outline: a rounded card with a small pointer at the middle of its foot, down at the rings.
struct AuraMomentBubble: Shape {
    /// How far the pointer reaches below the card.
    static let pointer: CGFloat = 7

    func path(in rect: CGRect) -> Path {
        let r = min(NoopRadius.card, (rect.height - Self.pointer) / 2)
        let foot = rect.maxY - Self.pointer, mid = rect.midX, half = Self.pointer * 1.3
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: rect.maxX, y: foot - r))
        p.addArc(center: CGPoint(x: rect.maxX - r, y: foot - r), radius: r, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: mid + half, y: foot))
        p.addLine(to: CGPoint(x: mid, y: rect.maxY))
        p.addLine(to: CGPoint(x: mid - half, y: foot))
        p.addLine(to: CGPoint(x: rect.minX + r, y: foot))
        p.addArc(center: CGPoint(x: rect.minX + r, y: foot - r), radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}
#endif

