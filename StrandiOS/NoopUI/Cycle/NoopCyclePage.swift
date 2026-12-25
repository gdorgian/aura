import SwiftUI
import StrandAnalytics
import WhoopStore

/// The Cycle page (Today › Cycle tile): where you are in the cycle and when the next period may come first, then
/// what this phase means, how your body runs in each phase, and your last six cycles. Clear glass over a still field
/// in the phase's colour. Awareness only: no fertile window, and a forecast is always a window of days.
struct NoopCyclePage: View {
    var navigation: NoopNavigation
    @Environment(AppModel.self) private var model
    @Environment(Repository.self) private var repo
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var data: CycleData?
    @State private var loggingDay: String?

    /// What the page shows, worked out once per load.
    struct CycleData: Equatable {
        var periods: [CycleTracking.Period]
        var body: [CycleTracking.PhaseBody]
        var summary: CycleTracking.Summary
        /// Today's logs, as the hero's last line says them.
        var todayLogs: [String]
        var lutealShift: Double?
    }

    private var status: CycleTracking.Status? { model.cycleStatus }
    private var tint: Color { NoopCycleText.color(status?.phase) }

    var body: some View {
        NoopScreen(topInset: 56) {
            VStack(alignment: .leading, spacing: NoopSpace.sectionGap) {
                NoopBackHeader(label: "Today", title: "Cycle") { navigation.back(or: .today) }
                    .padding(.horizontal, -2)
                hero
                if let data {
                    phaseCard
                    nextCard
                    NoopCycleBodyCard(phases: data.body, current: status?.phase, lutealShift: data.lutealShift,
                                      hormonal: CycleLog.mode == .hormonal)
                    NoopCycleHistoryCard(summary: data.summary)
                    Text(CyclePhaseEngine.awarenessLine.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, NoopSpace.xxs)
                }
            }
            .noopAnimation(NoopMotion.fade, value: data == nil)
        }
        .background { NoopCycleField(tint: tint).equatable().ignoresSafeArea() }
        .sheet(item: Binding(get: { loggingDay.map(NoopCycleLogDay.init) }, set: { loggingDay = $0?.day })) { day in
            NoopCycleLogSheet(day: day.day).environment(repo).noopSheet()
        }
        .noopFrontTask(id: navigation.logRevision) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .noopCycleChanged)) { _ in Task { await load() } }
    }

    // MARK: Hero

    /// The answer first: the phase and the day, the wheel, and one tap to log today.
    private var hero: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            HStack(alignment: .center, spacing: NoopSpace.m) {
                VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                    Text(status?.phase.map(NoopCycleText.phaseTitle) ?? String(localized: "Your cycle"))
                        .font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let day = status?.cycleDay {
                        Text(String(localized: "Day \(day)"))
                            .font(NoopHTMLFont.outfit200(48)).tracking(-1.2).monospacedDigit()
                            .foregroundStyle(NoopHTMLColor.ink)
                            .contentTransition(.numericText(value: Double(day)))
                    }
                    Text(NoopCycleText.nextLine(status))
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(tint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                NoopCycleWheel(day: status?.cycleDay, length: status?.cycleLength ?? CycleLog.cycleLength,
                               periodLength: data?.periods.last?.length(usual: CycleLog.periodLength) ?? CycleLog.periodLength,
                               phases: CycleLog.mode == .natural, reduceMotion: reduceMotion)
                    .frame(width: 112, height: 112)
                    .accessibilityHidden(true)
            }
            if let logs = data?.todayLogs, !logs.isEmpty {
                Text(String(localized: "Today: \(logs.formatted(.list(type: .and)))"))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
            NoopActionButton(title: data?.todayLogs.isEmpty == false ? "Edit today’s log" : "Log today", systemImage: "plus") {
                loggingDay = Repository.localDayKey(Date())
            }
            .environment(\.noopAccent, NoopAccent(fill: tint))
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: This phase

    @ViewBuilder private var phaseCard: some View {
        if CycleLog.mode == .hormonal, status?.phase != .menstrual {
            card(title: "Hormonal birth control") {
                Text("Hormonal birth control evens out the cycle's hormones, so Aura doesn't name a phase between bleeds. Your logs and your nights are still here.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if let phase = status?.phase {
            card(title: NoopCycleText.phaseTitle(phase)) {
                Text(NoopCycleText.phaseBody(phase))
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: NoopSpace.xs) {
                    Image(systemName: "waveform.path.ecg").font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                    Text(NoopCycleText.hormones(phase))
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let source = status?.phaseSource {
                    Text(NoopCycleText.source(source))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            card(title: "Getting started") {
                Text("Log the first day of your next period and Aura places you in your cycle. Until then it reads your nights.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Next period

    private var nextCard: some View {
        card(title: "Your next period") {
            if let window = status?.nextPeriod {
                Text(NoopCycleText.window(window))
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                Text(status?.lengthLearned == true
                     ? String(localized: "From your last cycles, about \(status?.cycleLength ?? 0) days each.")
                     : String(localized: "From the usual length you gave, \(status?.cycleLength ?? 0) days. Aura uses your own once it has two periods."))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(NoopCycleText.paused(status))
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func card<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            content()
        }
        .padding(NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
    }

    // MARK: Data

    private func load() async {
        // Health's periods first, at most hourly: what another app logged since shows here.
        await CycleHealth.refreshIfStale(repo: repo)
        let rows = await repo.cycleRows()
        let periods = await repo.cyclePeriods(rows: rows)
        await model.refreshCycleStatus()
        let nights = repo.days.map {
            CycleTracking.Night(day: $0.day, tempDev: $0.skinTempDevC, rhr: $0.restingHr.map(Double.init), hrv: $0.avgHrv)
        }
        let today = Repository.localDayKey(Date())
        let todayLogs = rows.filter { $0.day == today && $0.answer != false }.compactMap { row -> String? in
            if row.item == CycleLog.periodItem { return CycleLog.flow(row).map(CycleLog.flowName) ?? String(localized: "Period day") }
            return CycleLog.symptom(row.item)?.name.noopLocalized
        }
        let next = CycleData(
            periods: periods,
            body: CycleTracking.bodyByPhase(nights: nights, periods: periods, typicalCycle: CycleLog.cycleLength,
                                           typicalPeriod: CycleLog.periodLength),
            summary: CycleTracking.summary(periods: periods),
            todayLogs: todayLogs,
            lutealShift: CycleLog.mode == .natural
                ? CycleTracking.lutealShift(nights: nights, periods: periods, typicalCycle: CycleLog.cycleLength,
                                            typicalPeriod: CycleLog.periodLength)
                : nil)
        if next != data { data = next }
    }
}

/// The day the cycle log is open for.
private struct NoopCycleLogDay: Identifiable {
    let day: String
    var id: String { day }
}

/// A still field in the phase's colour, strongest behind the wheel, for the glass to show. No motion.
struct NoopCycleField: View, Equatable {
    let tint: Color

    var body: some View {
        ZStack {
            RadialGradient(colors: [tint.opacity(0.30), tint.opacity(0)], center: UnitPoint(x: 0.78, y: 0.18),
                           startRadius: 0, endRadius: 360)
            LinearGradient(colors: [tint.opacity(0), tint.opacity(0.10)], startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The cycle as a ring of its days, each phase in its colour, with today marked. Drawn once; the marker eases to
/// today when the page opens.
struct NoopCycleWheel: View {
    let day: Int?
    let length: Int
    let periodLength: Int
    /// False on hormonal birth control: only the period is coloured.
    let phases: Bool
    let reduceMotion: Bool
    @State private var shown = false

    var body: some View {
        let total = Double(max(length, day ?? 0, 1))
        let ovulation = Double(length - 14)
        ZStack {
            Circle().stroke(Color.white.opacity(0.08), lineWidth: 10)
            arc(0, Double(periodLength), NoopCycleText.color(.menstrual), total)
            if phases {
                arc(Double(periodLength), ovulation - 2, NoopCycleText.color(.follicular), total)
                arc(ovulation - 2, ovulation + 1, NoopCycleText.color(.ovulation), total)
                arc(ovulation + 1, Double(length), NoopCycleText.color(.luteal), total)
            }
            if let day {
                let at = (Double(day) - 0.5) / total
                Circle().fill(.white).frame(width: 14, height: 14)
                    .shadow(color: .black.opacity(0.35), radius: 3)
                    .offset(y: -50)
                    .rotationEffect(.degrees(360 * (shown ? at : 0)))
            }
        }
        .padding(6)
        .onAppear {
            guard !shown else { return }
            if reduceMotion { shown = true } else { withAnimation(.spring(duration: 0.9, bounce: 0.15)) { shown = true } }
        }
    }

    private func arc(_ from: Double, _ to: Double, _ color: Color, _ total: Double) -> some View {
        Circle()
            .trim(from: max(0, from / total) + 0.004, to: max(0, min(1, to / total)) - 0.004)
            .stroke(color.opacity(0.9), style: StrokeStyle(lineWidth: 10, lineCap: .butt))
            .rotationEffect(.degrees(-90))
    }
}

/// The page's and the tile's words for the cycle.
enum NoopCycleText {
    static func color(_ phase: CycleTracking.Phase?) -> Color {
        switch phase {
        case .menstrual: Color(hex: 0xFF5C8A)
        case .follicular: Color(hex: 0x6FE0C0)
        case .ovulation: Color(hex: 0xFFD36E)
        case .luteal: Color(hex: 0xB78CFF)
        case nil: Color(hex: 0xFF7EB6)
        }
    }

    static func phaseTitle(_ phase: CycleTracking.Phase) -> String {
        switch phase {
        case .menstrual: String(localized: "Menstrual phase")
        case .follicular: String(localized: "Follicular phase")
        case .ovulation: String(localized: "Around ovulation")
        case .luteal: String(localized: "Luteal phase")
        }
    }

    /// The tile's one word.
    static func phaseShort(_ phase: CycleTracking.Phase) -> String {
        switch phase {
        case .menstrual: String(localized: "Menstrual")
        case .follicular: String(localized: "Follicular")
        case .ovulation: String(localized: "Ovulation")
        case .luteal: String(localized: "Luteal")
        }
    }

    static func phaseBody(_ phase: CycleTracking.Phase) -> String {
        switch phase {
        case .menstrual:
            String(localized: "Your period. Both main hormones are at their lowest, which is what starts the bleed. Energy often dips in the first days, so an easier session is a fair choice.")
        case .follicular:
            String(localized: "After your period the body gets an egg ready. Estrogen climbs, and many people feel their energy and mood lift. Your temperature sits at its lower level.")
        case .ovulation:
            String(localized: "Estrogen peaks and a surge of luteinising hormone releases an egg. Your temperature starts to rise in the days after.")
        case .luteal:
            String(localized: "Progesterone rises after ovulation. Your skin is a little warmer, your resting heart rate a little higher and your HRV a little lower. That is normal for this phase.")
        }
    }

    static func hormones(_ phase: CycleTracking.Phase) -> String {
        switch phase {
        case .menstrual: String(localized: "Estrogen low · progesterone low")
        case .follicular: String(localized: "Estrogen rising · progesterone low")
        case .ovulation: String(localized: "Estrogen at its peak · LH surge")
        case .luteal: String(localized: "Progesterone high · estrogen moderate")
        }
    }

    static func source(_ source: CycleTracking.PhaseSource) -> String {
        switch source {
        case .logged: String(localized: "From the period you logged.")
        case .body: String(localized: "Read from your nights: skin temperature, resting heart rate and HRV.")
        case .calendar: String(localized: "Estimated from your last period and your cycle length.")
        }
    }

    /// The hero's line under the day.
    static func nextLine(_ status: CycleTracking.Status?) -> String {
        guard let status else { return String(localized: "Log your period to begin") }
        switch status.paused {
        case .hormonal: return String(localized: "No forecast on hormonal birth control")
        case .irregular: return String(localized: "Forecast paused: cycles vary a lot")
        case .late: return String(localized: "Period later than expected")
        case nil: break
        }
        guard let window = status.nextPeriod, let today = date(Repository.localDayKey(Date())),
              let first = date(window.earliest), let last = date(window.latest),
              let from = Calendar.current.dateComponents([.day], from: today, to: first).day,
              let to = Calendar.current.dateComponents([.day], from: today, to: last).day else {
            return String(localized: "Log your period to begin")
        }
        if from <= 0 { return String(localized: "Next period could start any day") }
        return String(localized: "Next period in \(from)–\(to) days")
    }

    static func window(_ window: CycleTracking.Window) -> String {
        guard let a = date(window.earliest), let b = date(window.latest) else { return "" }
        return (a..<b).formatted(.interval.month(.abbreviated).day())
    }

    static func paused(_ status: CycleTracking.Status?) -> String {
        switch status?.paused {
        case .hormonal:
            return String(localized: "Aura doesn't forecast periods on hormonal birth control. Log your bleeds and they show here.")
        case .irregular:
            return String(localized: "Your last cycles differ by more than \(CycleTracking.irregularSpread) days, so a window would mislead. Aura keeps learning from each period you log.")
        case .late:
            return String(localized: "Your period is \(status?.daysLate ?? 0) days past Aura's window. The forecast waits until it starts. Stress, travel and illness can all delay a period; if you are worried, talk to a doctor.")
        case nil:
            return String(localized: "Log the first day of your period and Aura forecasts the next one as a window of days.")
        }
    }

    static func date(_ day: String) -> Date? { dayKey.date(from: day) }

    private static let dayKey: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
