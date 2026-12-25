import SwiftUI
import WhoopStore
import StrandAnalytics

// MARK: - Experiments (9 Nov 2026)
//
// The wearer tests one thing on their own nights: magnesium, no alcohol, a mask. Aura plans which nights are
// "on" and which are "off", says each evening which one tonight is, and when the nights are done says whether the
// difference is bigger than their own night-to-night spread. Lives on Trends; a Today card while one runs.

private extension ExperimentVerdict {
    var title: String {
        switch self {
        case .strong: String(localized: "A strong effect")
        case .clear: String(localized: "A clear effect")
        case .early: String(localized: "An early sign")
        case .noChange: "No change"
        case .notCalled: String(localized: "Too close to call")
        }
    }

    var line: String {
        switch self {
        case .strong: String(localized: "Twice your usual night-to-night spread, over enough nights to trust.")
        case .clear: String(localized: "Bigger than your usual night-to-night spread.")
        case .early: String(localized: "Pointing one way, but not enough nights to be sure.")
        case .noChange: String(localized: "Smaller than your usual night-to-night spread.")
        case .notCalled: String(localized: "The nights disagree too much to say.")
        }
    }
}

/// Words and colour for a finished or running report.
private struct NoopExperimentSummary {
    let title: String
    let line: String
    let tint: Color

    init(_ report: ExperimentReport, plan: ExperimentPlan) {
        switch report.status {
        case .running:
            title = String(localized: "Night \(min(report.nightsDone + 1, plan.plannedNights)) of \(plan.plannedNights)")
            line = String(localized: "The result comes after the last night.")
            tint = NoopHTMLColor.inkSoft
        case .noBaseline(let nights, _):
            title = "Learning your normal"
            line = String(localized: "Aura needs 10 nights of \(plan.outcome.title.midSentence) before the start to know your usual spread; it has \(nights).")
            tint = NoopHTMLColor.inkSoft
        case .tooFewNights:
            title = String(localized: "Not enough nights")
            line = String(localized: "Too few nights were logged on each side to compare.")
            tint = NoopHTMLColor.inkSoft
        case .notFollowed:
            title = String(localized: "Plan not followed")
            line = String(localized: "More nights went against the plan than followed it, so Aura can't say what it does.")
            tint = NoopHTMLColor.warm
        case .verdict(let v):
            title = v.title
            line = v.line
            if v.movedSomething, let better = report.better {
                tint = better ? NoopHTMLColor.green : NoopHTMLColor.warm
            } else {
                tint = NoopHTMLColor.inkSoft
            }
        }
    }
}

private extension String {
    /// A name inside a sentence: "Deep sleep" becomes "deep sleep", but "REM sleep" and "HRV" keep their capitals.
    var midSentence: String {
        let first = prefix { $0 != " " }
        if first.count > 1, first == first.uppercased() { return self }
        return prefix(1).lowercased() + dropFirst()
    }
}

private func itemName(_ id: String) -> String {
    // A fast as a test is the overnight one, at the wearer's own fasting goal.
    if id == FastLog.item { return String(localized: "\(NutritionGoals.load().fastGoalHours) h overnight fast") }
    return LogCatalog.item(id: id)?.name ?? id
}
private func itemSymbol(_ id: String) -> String { LogCatalog.item(id: id)?.symbol ?? "flask" }

/// "+12 min deep sleep with magnesium".
private func differenceLine(_ report: ExperimentReport, plan: ExperimentPlan) -> String? {
    guard let d = report.difference else { return nil }
    let sign = d > 0 ? "+" : d < 0 ? "−" : ""
    let amount = abs(d) >= 10 ? "\(Int(abs(d).rounded()))" : abs(d).formatted(.number.precision(.fractionLength(1)))
    let unit = plan.outcome.unit.isEmpty ? "" : " \(plan.outcome.unit)"
    return String(localized: "\(sign)\(amount)\(unit) \(plan.outcome.title.midSentence) on \(itemName(plan.itemID).lowercased()) nights")
}

/// Each outcome's own hue, so experiments are not one blue.
func experimentHue(_ key: String) -> Color {
    switch key {
    case "deepMin": Color(hex: 0x6F7FE8)
    case "remMin": Color(hex: 0xB59CF2)
    case "totalSleepMin": NoopHTMLColor.night
    case "avgHrv": NoopHTMLColor.aqua
    case "restingHr": NoopHTMLColor.blush
    case "recovery": NoopHTMLColor.green
    case "efficiency": Color(hex: 0x5FC6E8)
    default: NoopHTMLColor.warm
    }
}

/// The thing being tested: a hue per item, cycled; the same item keeps its colour on every screen.
func experimentItemHue(_ id: String) -> Color {
    let set: [Color] = [NoopHTMLColor.warm, NoopHTMLColor.blush, NoopHTMLColor.aqua, Color(hex: 0xB59CF2), NoopHTMLColor.green, Color(hex: 0x5FC6E8)]
    let i = (NoopExperimentStartSheet.suggested.firstIndex(of: id) ?? id.unicodeScalars.reduce(0) { $0 + Int($1.value) }) % set.count
    return set[i]
}

// MARK: Trends section

struct NoopExperimentsSection: View {
    @Environment(Repository.self) private var repo
    private let store = ExperimentStore.shared
    @Environment(\.noopAccent) private var accent
    @State private var reports: [String: ExperimentReport] = [:]
    @State private var starting = false
    @State private var open: StoredExperiment?
    @Environment(\.noopNeon) private var neon

    private var today: String { NoopCycleDay.today(repo) }

    var body: some View {
        NoopLabeledSection(title: "Experiments", color: NoopHTMLColor.night) {
            VStack(spacing: NoopSpace.cardGap) {
                if let running = store.running(today: today) {
                    runningCard(running)
                } else {
                    startCard
                }
                ForEach(store.finished(today: today).prefix(3)) { e in finishedRow(e) }
            }
        }
        // Stopping a test keeps the count, so the stopped ones are part of the key: a stale "Night 1 of 28" otherwise.
        .task(id: "\(store.all.count)-\(store.all.filter { $0.stoppedAfter != nil }.count)-\(repo.days.count)-\(today)") { await load() }
        #if DEBUG
        .onAppear {
            // `--noop-experiment start|open` opens the start sheet or the first experiment.
            let args = ProcessInfo.processInfo.arguments
            guard let i = args.firstIndex(of: "--noop-experiment"), i + 1 < args.count else { return }
            if args[i + 1] == "start" { starting = true } else { open = store.all.first }
        }
        #endif
        .sheet(isPresented: $starting) {
            NoopExperimentStartSheet().environment(repo).noopSheet([.large])
        }
        .sheet(item: $open) { e in
            NoopExperimentPage(experiment: e).environment(repo).noopSheet([.large])
        }
    }

    private func load() async {
        var out: [String: ExperimentReport] = [:]
        for e in store.all { out[e.id] = await repo.experimentReport(e, today: today) }
        reports = out
    }

    /// With nothing running: three things worth testing, in their own colours, and the invitation.
    private var startCard: some View {
        let picks = ["magnesium", "eyeMask", "lateMeal"]
        return Button { starting = true } label: {
            HStack(spacing: 14) {
                ZStack(alignment: .leading) {
                    ForEach(Array(picks.enumerated()), id: \.offset) { i, id in
                        Image(systemName: itemSymbol(id))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(experimentItemHue(id)))
                            .overlay(Circle().strokeBorder(neon?.plain.calmLeft ?? NoopHTMLColor.card, lineWidth: 2))
                            .offset(y: CGFloat(i) * 18 - 18)
                            .offset(x: CGFloat(i % 2) * 14)
                    }
                }
                .frame(width: 48, height: 72)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Test something on your sleep".noopLocalized)
                        .noopCardFont(.title(NoopType.body, weight: .regular))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("Magnesium, a mask, no late meals: Aura plans the nights and tells you if it works for you.".noopLocalized)
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            }
            .padding(NoopSpace.cardPadding)
            .noopCardGround(experimentCardFill(NoopHTMLColor.warm, Color(hex: 0x6F7FE8)))
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.warm.opacity(0.22), lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private func runningCard(_ e: StoredExperiment) -> some View {
        let night = ExperimentSchedule.night(on: today, plan: e.plan)
        let done = reports[e.id]?.nightsDone ?? 0
        let itemTint = experimentItemHue(e.plan.itemID)
        let tint = experimentHue(e.plan.outcome.key)
        return Button { open = e } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    Image(systemName: itemSymbol(e.plan.itemID))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(LinearGradient(colors: [itemTint, tint], startPoint: .topLeading, endPoint: .bottomTrailing)))
                        .shadow(color: itemTint.opacity(0.4), radius: 12, y: 3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.plan.title)
                            .noopCardFont(.title(NoopType.body, weight: .regular))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text("on \(e.plan.outcome.title.midSentence) · night \(min(done + 1, e.plan.plannedNights)) of \(e.plan.plannedNights)")
                            .noopCardFont(.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 0)
                    NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                }
                NoopTonightLine(night: night, itemID: e.plan.itemID, tint: itemTint)
                NoopExperimentProgress(done: done, total: e.plan.plannedNights, tint: tint)
            }
            .padding(NoopSpace.cardPadding)
            .noopCardGround(experimentCardFill(itemTint, tint))
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(itemTint.opacity(0.26), lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private func finishedRow(_ e: StoredExperiment) -> some View {
        let summary = reports[e.id].map { NoopExperimentSummary($0, plan: e.plan) }
        let itemTint = experimentItemHue(e.plan.itemID)
        return Button { open = e } label: {
            HStack(spacing: NoopSpace.s) {
                Image(systemName: itemSymbol(e.plan.itemID))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(itemTint)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(itemTint.opacity(0.16)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.plan.title)
                        .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(summary?.title ?? "")
                        .noopCardFont(.sans(NoopType.caption, weight: .medium))
                        .foregroundStyle(summary?.tint ?? NoopHTMLColor.copy)
                }
                Spacer(minLength: 0)
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .padding(.vertical, 10)
            .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

/// A card's fill in an experiment's two colours, fading into the card colour.
func experimentCardFill(_ a: Color, _ b: Color, sky: Bool = false) -> some View {
    RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
        .fill(LinearGradient(colors: [a.opacity(0.18), b.opacity(0.10), NoopHTMLColor.card(sky: sky)],
                             startPoint: .topLeading, endPoint: .bottomTrailing))
}

/// "Tonight: take magnesium" or "Tonight: skip it", the one line that matters each evening.
struct NoopTonightLine: View {
    let night: ExperimentNight
    let itemID: String
    var tint: Color = NoopHTMLColor.night

    var body: some View {
        let (text, tint): (String, Color) = switch night {
        case .on: (String(localized: "Tonight: \(itemName(itemID).lowercased()) night"), self.tint)
        case .off: (String(localized: "Tonight: skip \(itemName(itemID).lowercased())"), NoopHTMLColor.inkSoft)
        case .washout(let side): (side == .on ? String(localized: "Tonight: \(itemName(itemID).lowercased()), not counted yet") : String(localized: "Tonight: skip it, not counted yet"),
                                  NoopHTMLColor.copy)
        case .outside: (String(localized: "No experiment night tonight"), NoopHTMLColor.copy)
        }
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text(text.noopLocalized).lineLimit(1).minimumScaleFactor(0.8)
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(tint.opacity(0.12), in: Capsule())
    }
}

struct NoopExperimentProgress: View {
    let done: Int
    let total: Int
    var tint: Color = NoopHTMLColor.night
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.07))
                Capsule().fill(tint)
                    .frame(width: total > 0 && done > 0 ? max(5, geo.size.width * CGFloat(done) / CGFloat(total)) : 0)
            }
        }
        .frame(height: 5)
        .noopAnimation(NoopMotion.driftLong, value: done)
        .accessibilityLabel("\(done) of \(total) nights done")
    }
}

// MARK: Start

struct NoopExperimentStartSheet: View {
    @Environment(Repository.self) private var repo
    @Environment(\.dismiss) private var dismiss

    static let suggested = ["magnesium", "alcohol", "lateMeal", FastLog.item, "melatonin", "eyeMask", "mouthTape", "deviceInBed"]

    enum Plan: String, CaseIterable { case alternating, blocks, beforeAfter
        var title: String {
            switch self { case .alternating: String(localized: "Every other night"); case .blocks: String(localized: "A week on, a week off"); case .beforeAfter: String(localized: "Before, then after") }
        }
        var detail: String {
            switch self {
            case .alternating: String(localized: "Best for things that wear off by morning, like a supplement or a mask.")
            case .blocks: String(localized: "For things that build up over days, with a night between left out.")
            case .beforeAfter: String(localized: "Two weeks as you are, then two weeks with it. The weakest test: other things change too.")
            }
        }
    }

    @State private var item = "magnesium"
    @State private var outcomeKey = "deepMin"
    @State private var plan: Plan = .alternating
    @State private var nights = 28
    @State private var problem: String?
    @State private var showingAll = false

    /// Things a night can be with or without; answers about the night itself (mood, waking) are not tests.
    private static let notTests: Set<String> = ["mood", "wokenUp", "wokeUp", "woken", "intimacy"]

    private var items: [String] {
        guard showingAll else { return Self.suggested }
        let night = LogCatalog.items.filter { $0.when == .night && !Self.notTests.contains($0.id) && !$0.name.lowercased().contains("woken") }
        return Self.suggested + night.map(\.id).filter { !Self.suggested.contains($0) }
    }

    private var outcome: ExperimentOutcome { ExperimentOutcomes.outcome(outcomeKey) ?? ExperimentOutcomes.all[0] }
    private var today: String { NoopCycleDay.today(repo) }

    private var layout: ExperimentLayout {
        switch plan {
        case .alternating: .alternating
        case .blocks: .blocks(nights: 7)
        case .beforeAfter: .beforeAfter(baseline: nights / 2)
        }
    }

    var body: some View {
        let tint = experimentHue(outcomeKey)
        let itemTint = experimentItemHue(item)
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                hero(itemTint: itemTint, tint: tint)

                step("Test") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(items, id: \.self) { id in itemTile(id) }
                            if !showingAll {
                                Button { noopWithAnimation(NoopMotion.reveal) { showingAll = true } } label: {
                                    VStack(spacing: 8) {
                                        Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
                                            .frame(width: 46, height: 46).background(Circle().fill(Color.white.opacity(0.06)))
                                        Text("More").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                                    }
                                    .foregroundStyle(NoopHTMLColor.copy)
                                    .frame(width: 86, height: 104)
                                }
                                .buttonStyle(NoopHTMLPressStyle())
                            }
                        }
                        .padding(.horizontal, NoopSpace.l)
                    }
                    .padding(.horizontal, -NoopSpace.l)
                }

                step("Watch") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(ExperimentOutcomes.all, id: \.key) { o in
                                let h = experimentHue(o.key), on = outcomeKey == o.key
                                Button { withAnimation(.smooth(duration: 0.25)) { outcomeKey = o.key } } label: {
                                    HStack(spacing: 7) {
                                        Circle().fill(h).frame(width: 8, height: 8)
                                        Text(o.title).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                    }
                                    .foregroundStyle(on ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                                    .padding(.horizontal, 14).frame(height: 40)
                                    .background(Capsule().fill(on ? h.opacity(0.22) : Color.white.opacity(0.05)))
                                    .overlay(Capsule().strokeBorder(on ? h.opacity(0.6) : .clear, lineWidth: 1))
                                }
                                .buttonStyle(NoopHTMLPressStyle())
                            }
                        }
                        .padding(.horizontal, NoopSpace.l)
                    }
                    .padding(.horizontal, -NoopSpace.l)
                    baselineLine
                }

                step("Plan") {
                    NoopTabs(options: [("Alternate", Plan.alternating), ("Weekly", Plan.blocks), ("Before/after", Plan.beforeAfter)], selection: $plan,
                             tints: Dictionary(uniqueKeysWithValues: Plan.allCases.map { ($0, tint) }))
                    Text(plan.detail.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                    NoopTabs(options: [("2 weeks", 14), ("4 weeks", 28), ("6 weeks", 42)], selection: $nights,
                             tints: [14: tint, 28: tint, 42: tint])
                        .padding(.top, 4)
                    nightStrip(itemTint: itemTint)
                }

                if let problem {
                    Text(problem.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.warm)
                }
                NoopActionButton(title: "Start tonight", systemImage: "flask") { start() }
                    .environment(\.noopAccent, NoopAccent.of(tint))
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: "New experiment") { dismiss() } }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
        .sensoryFeedback(.selection, trigger: item)
        .sensoryFeedback(.selection, trigger: outcomeKey)
        .sensoryFeedback(.selection, trigger: plan)
    }

    /// The question the test asks, in one line, over a glow in the two colours involved.
    private func hero(itemTint: Color, tint: Color) -> some View {
        HStack(spacing: 16) {
            Image(systemName: itemSymbol(item))
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(Circle().fill(LinearGradient(colors: [itemTint, tint], startPoint: .topLeading, endPoint: .bottomTrailing)))
                .shadow(color: itemTint.opacity(0.45), radius: 16, y: 4)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 4) {
                Text("Does \(itemName(item).lowercased()) change your \(outcome.title.midSentence)?")
                    .font(NoopHTMLFont.outfit(NoopType.body + 2, weight: .regular))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                Text("Aura plans the nights and tells you when there is an answer.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(NoopThemeFade([itemTint.opacity(0.22), tint.opacity(0.14)], from: .topLeading, to: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(itemTint.opacity(0.28), lineWidth: 0.5))
        .animation(.smooth(duration: 0.35), value: item)
        .animation(.smooth(duration: 0.35), value: outcomeKey)
    }

    private func itemTile(_ id: String) -> some View {
        let h = experimentItemHue(id), on = item == id
        return Button { withAnimation(.smooth(duration: 0.25)) { item = id } } label: {
            VStack(spacing: 8) {
                Image(systemName: itemSymbol(id)).font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(on ? .white : h)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(on ? h : h.opacity(0.16)))
                Text(itemName(id)).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(on ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                    .lineLimit(2).multilineTextAlignment(.center)
                    .frame(height: 34, alignment: .top)
            }
            .frame(width: 86, height: 104)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(on ? h.opacity(0.14) : Color.white.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(on ? h.opacity(0.55) : .clear, lineWidth: 1))
            .scaleEffect(on ? 1 : 0.97)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The plan as nights: filled for "with", faint for "without", empty for a night left out.
    private func nightStrip(itemTint: Color) -> some View {
        let cols = 14
        let rows = (nights + cols - 1) / cols
        let counted = ExperimentSchedule.countedNights(ExperimentPlan(
            id: "preview", title: "", itemID: item, outcome: outcome, layout: layout,
            washout: plan == .alternating ? 0 : 1, minimumPerSide: 1, plannedNights: nights, startDay: today))
        return VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 5) {
                ForEach(0..<rows, id: \.self) { r in
                    HStack(spacing: 5) {
                        ForEach(0..<cols, id: \.self) { c in
                            let i = r * cols + c
                            Group {
                                if i < nights {
                                    switch ExperimentSchedule.night(at: i, layout: layout, washout: plan == .alternating ? 0 : 1) {
                                    case .on: RoundedRectangle(cornerRadius: 4, style: .continuous).fill(itemTint)
                                    case .off: RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white.opacity(0.14))
                                    default: RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                                    }
                                } else { Color.clear }
                            }
                            .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                        }
                    }
                }
            }
            .animation(.smooth(duration: 0.3), value: plan)
            .animation(.smooth(duration: 0.3), value: nights)
            HStack(spacing: 14) {
                legend(itemTint, filled: true, "\(counted.on) with")
                legend(Color.white.opacity(0.14), filled: true, "\(counted.off) without")
                Spacer()
                Text("Longer finds smaller effects").font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
            }
        }
        .padding(.top, 6)
    }

    private func legend(_ c: Color, filled: Bool, _ t: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(c).frame(width: 10, height: 10)
            Text(t).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
        }
    }

    private func step<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel(title)
            content()
        }
    }

    private var baselineLine: some View {
        let noise = repo.experimentBaseline(outcome, before: today)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: noise.isReady ? "checkmark.circle.fill" : "hourglass")
                .foregroundStyle(noise.isReady ? NoopHTMLColor.green : NoopHTMLColor.warm)
            Text((noise.isReady
                  ? String(localized: "Aura knows your usual \(outcome.title.midSentence) from \(noise.nights) nights.")
                  : String(localized: "Aura has \(noise.nights) of the 10 nights it needs to know your usual \(outcome.title.midSentence). You can start; the result waits for them.")).noopLocalized)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(NoopHTMLFont.sans(NoopType.caption))
        .foregroundStyle(NoopHTMLColor.copy)
    }

    private func start() {
        let layout: ExperimentLayout = switch plan {
        case .alternating: .alternating
        case .blocks: .blocks(nights: 7)
        case .beforeAfter: .beforeAfter(baseline: nights / 2)
        }
        let washout = plan == .alternating ? 0 : 1
        let built = ExperimentPlan(id: "exp-" + UUID().uuidString, title: itemName(item), itemID: item, outcome: outcome,
                                   layout: layout, washout: washout, minimumPerSide: max(5, nights / 4),
                                   plannedNights: nights, startDay: today)
        do {
            try ExperimentSchedule.validate(built)
        } catch {
            problem = String(localized: "That plan leaves too few nights on one side. Try a longer test.")
            NoopHaptics.play(.cancel)
            return
        }
        ExperimentStore.shared.start(built)
        NoopHaptics.play(.save)
        dismiss()
    }
}

// MARK: One experiment

struct NoopExperimentPage: View {
    let experiment: StoredExperiment
    @Environment(Repository.self) private var repo
    @Environment(\.dismiss) private var dismiss
    @State private var report: ExperimentReport?
    @State private var logged: Set<String> = []
    @State private var confirmingStop = false

    private var plan: ExperimentPlan { experiment.plan }
    private var today: String { NoopCycleDay.today(repo) }
    /// The start sheet's two colours: the item's and the watched signal's.
    private var itemTint: Color { experimentItemHue(plan.itemID) }
    private var tint: Color { experimentHue(plan.outcome.key) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                if let report {
                    resultCard(report)
                    if !experiment.isFinished(today: today) {
                        NoopTonightLine(night: ExperimentSchedule.night(on: today, plan: plan), itemID: plan.itemID, tint: itemTint)
                    }
                    calendar
                    sides(report)
                } else {
                    // The result card and the calendar as shapes while the nights are read.
                    VStack(alignment: .leading, spacing: NoopSpace.m) {
                        NoopSkeletonBlock(height: 150, radius: NoopRadius.card)
                        NoopSkeletonBlock(height: 210, radius: NoopRadius.card)
                    }
                    .noopSkeleton()
                }
                Text("How it works: each night is on or off. When the nights are done, Aura compares the two and only calls it a change if the gap is bigger than your own usual night-to-night spread, measured over the 4 weeks before you started.".noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
                if experiment.isFinished(today: today) {
                    Button("Delete this experiment", role: .destructive) {
                        ExperimentStore.shared.remove(experiment.id)
                        dismiss()
                    }
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopPageInk(NoopHTMLColor.red))
                } else {
                    Button("Stop early") { confirmingStop = true }
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.warm)
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: plan.title) { dismiss() } }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
        .confirmationDialog("Stop this experiment?", isPresented: $confirmingStop, titleVisibility: .visible) {
            Button("Stop", role: .destructive) {
                ExperimentStore.shared.stop(experiment.id, lastNight: CorrelationEngine.shiftDay(today, by: -1) ?? today)
                dismiss()
            }
        } message: {
            Text("The nights so far are kept. A stopped test can say at most \"an early sign\".")
        }
        .task {
            report = await repo.experimentReport(experiment, today: today)
            logged = await repo.experimentNightsDone(plan, to: experiment.lastDay)
        }
    }

    /// The answer so far, over a glow in the item's and the signal's colours.
    private func resultCard(_ r: ExperimentReport) -> some View {
        let s = NoopExperimentSummary(r, plan: plan)
        let verdictTint = s.tint == NoopHTMLColor.inkSoft ? tint : s.tint
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: 14) {
                Image(systemName: itemSymbol(plan.itemID))
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54)
                    .background(Circle().fill(LinearGradient(colors: [itemTint, tint], startPoint: .topLeading, endPoint: .bottomTrailing)))
                    .shadow(color: itemTint.opacity(0.45), radius: 14, y: 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(plan.outcome.title) · \(plan.plannedNights) nights".noopCaps)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                        .noopCapsTracking(1.3)
                        .foregroundStyle(tint)
                    Text(s.title.noopLocalized)
                        .font(NoopHTMLFont.outfit(NoopType.title2, weight: .light))
                        .foregroundStyle(s.tint == NoopHTMLColor.inkSoft ? NoopHTMLColor.ink : s.tint)
                        .contentTransition(.numericText())
                }
            }
            if case .verdict = r.status, let line = differenceLine(r, plan: plan) {
                Text(line)
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit()
                    .padding(.top, 4)
            }
            Text(s.line.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            if case .verdict = r.status, let range = r.range, let spread = r.noise.spread {
                NoopEffectRange(difference: r.difference ?? 0, range: range, spread: spread, tint: verdictTint)
                    .frame(height: 44)
                    .padding(.top, NoopSpace.xs)
            } else {
                NoopExperimentProgress(done: r.nightsDone, total: plan.plannedNights, tint: tint).padding(.top, NoopSpace.xs)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(NoopThemeFade([itemTint.opacity(0.22), tint.opacity(0.14)], from: .topLeading, to: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(itemTint.opacity(0.28), lineWidth: 0.5))
    }

    /// Every night of the plan, seven to a row, in the start sheet's language: filled is with, faint is without,
    /// outlined is a night left out. Nights still ahead are dimmer; a tick means the item was logged; tonight
    /// carries a ring.
    private var calendar: some View {
        let counted = ExperimentSchedule.countedNights(plan)
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: 14) {
                legend(itemTint, "\(counted.on) with")
                legend(Color.white.opacity(0.14), "\(counted.off) without")
                Spacer()
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 10) {
                ForEach(0..<plan.plannedNights, id: \.self) { i in nightDot(i) }
            }
        }
        .padding(NoopSpace.cardPadding)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color).frame(width: 10, height: 10)
            Text(text.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
        }
    }

    private func nightDot(_ i: Int) -> some View {
        let day = CorrelationEngine.shiftDay(plan.startDay, by: i) ?? plan.startDay
        let night = ExperimentSchedule.night(on: day, plan: plan, stoppedAfter: experiment.stoppedAfter)
        let past = day <= today
        let isOn: Bool = if case .on = night { true } else { false }
        let isOff: Bool = if case .off = night { true } else { false }
        return VStack(spacing: 3) {
            ZStack {
                if isOn {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(itemTint.opacity(past ? 1 : 0.4))
                } else if isOff {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(past ? 0.18 : 0.08))
                } else {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.2), lineWidth: 1)
                }
                if day == today {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(NoopHTMLColor.ink, lineWidth: 1.5).padding(-3)
                }
            }
            .frame(width: 26, height: 26)
            Image(systemName: "checkmark")
                .font(.system(size: 8, weight: .heavy))
                .foregroundStyle(NoopHTMLColor.green)
                .opacity(logged.contains(day) ? 1 : 0)
        }
        .accessibilityElement()
        .accessibilityLabel("Night \(i + 1), \(isOn ? String(localized: "on") : isOff ? String(localized: "off") : String(localized: "left out"))\(logged.contains(day) ? String(localized: ", logged") : "")")
    }

    private func sides(_ r: ExperimentReport) -> some View {
        HStack(alignment: .top, spacing: NoopSpace.cardGap) {
            side("On nights", r.on, color: itemTint, against: String(localized: "\(r.on.counted) counted · \(r.on.skipped) not logged"))
            side("Off nights", r.off, color: nil, against: String(localized: "\(r.off.counted) counted · \(r.off.skipped) done anyway"))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// One side of the test; the "with" side carries the item's colour. `against`: the count line when nights went
    /// against the plan.
    private func side(_ title: String, _ s: ExperimentSideSummary, color: Color?, against: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color ?? Color.white.opacity(0.18)).frame(width: 8, height: 8)
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
            }
            Text(s.mean.map { "\(Int($0.rounded())) \(plan.outcome.unit)" } ?? "—")
                .font(NoopHTMLFont.outfit(NoopType.title2, weight: .light))
                .foregroundStyle(color ?? NoopHTMLColor.ink)
                .monospacedDigit()
            Text(s.skipped > 0 ? against : String(localized: "\(s.counted) counted"))
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopQuietInk())
        }
        .padding(NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                .fill(NoopThemeFade([(color ?? .white).opacity(color == nil ? 0.03 : 0.14)], from: .topLeading, to: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
            .strokeBorder((color ?? .clear).opacity(0.25), lineWidth: 0.5))
    }
}

/// The difference with its 95 % range, against the wearer's usual spread (the grey band around zero).
struct NoopEffectRange: View {
    let difference: Double
    let range: ClosedRange<Double>
    let spread: Double
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let reach = max(abs(range.lowerBound), abs(range.upperBound), spread * 2.5, 0.001)
            let x = { (v: Double) in geo.size.width / 2 + geo.size.width / 2 * CGFloat(v / reach) * 0.92 }
            ZStack(alignment: .topLeading) {
                Capsule().fill(Color.white.opacity(0.06)).frame(height: 10).offset(y: 6)
                Rectangle().fill(Color.white.opacity(0.12))
                    .frame(width: max(2, x(spread) - x(-spread)), height: 22)
                    .offset(x: x(-spread))
                Rectangle().fill(Color.white.opacity(0.4)).frame(width: 1.5, height: 22).offset(x: x(0) - 0.75)
                Capsule().fill(tint.opacity(0.85))
                    .frame(width: max(6, x(range.upperBound) - x(range.lowerBound)), height: 10)
                    .offset(x: x(range.lowerBound), y: 6)
                Circle().fill(.white).frame(width: 14, height: 14)
                    .shadow(color: .black.opacity(0.4), radius: 3)
                    .offset(x: x(difference) - 7, y: 4)
                Text("your usual spread".noopLocalized)
                    .noopCardFont(.sans(11, weight: .medium))
                    .foregroundStyle(.noopCardFaint)
                    .offset(x: max(0, x(0) - 48), y: 28)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Difference \(Int(difference.rounded())), likely between \(Int(range.lowerBound.rounded())) and \(Int(range.upperBound.rounded()))")
    }
}

// MARK: Today card

/// On Today while an experiment runs: which night tonight is, the week ahead, and on an "on" night one
/// tap to log doing it. In the start sheet's colours: the item's hue and the watched signal's hue.
struct NoopExperimentTodayCard: View {
    @Environment(\.noopSkyBehind) private var skyBehind
    var navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    private let store = ExperimentStore.shared
    @State private var loggedTonight = false
    @State private var open: StoredExperiment?
    @State private var starting = false

    private var today: String { NoopCycleDay.today(repo) }

    @Environment(\.noopKit) private var kit

    var body: some View {
        Group {
            if let e = store.running(today: today) {
                running(e)
            } else {
                invite
            }
        }
        .sheet(isPresented: $starting) {
            NoopExperimentStartSheet().environment(repo).noopSheet([.large])
        }
    }

    /// With nothing running the slot still says what it is for and how to start: a slot is never blank.
    private var invite: some View {
        let picks = ["magnesium", "eyeMask", "lateMeal"]
        return Button { starting = true } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    ZStack(alignment: .leading) {
                        ForEach(Array(picks.enumerated()), id: \.offset) { i, id in
                            Image(systemName: itemSymbol(id))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(Circle().fill(experimentItemHue(id).opacity(kit?.dotted == true ? 0 : 1)))
                                .overlay(Circle().strokeBorder(NoopThemeFill(), lineWidth: kit?.dotted == true ? 0 : 2))
                                .offset(x: CGFloat(i) * (kit?.dotted == true ? 30 : 22))
                        }
                    }
                    .frame(width: kit?.dotted == true ? 96 : 80, alignment: .leading)
                    .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    Text("Start".noopLocalized).lineLimit(1).minimumScaleFactor(0.8)
                        .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(kit?.filled == true ? .black : NoopHTMLColor.ink)
                        .padding(.horizontal, 16)
                        .frame(height: 32)
                        .background(Capsule().fill(kit?.filled == true ? AnyShapeStyle(.white) : AnyShapeStyle(LinearGradient(colors: [NoopHTMLColor.warm.opacity(0.55), Color(hex: 0x6F7FE8).opacity(0.7)],
                                                                  startPoint: .leading, endPoint: .trailing))))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Test one thing on your sleep".noopLocalized)
                        .noopCardFont(.title(NoopType.body, weight: .regular))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("Magnesium, a mask, no late meals: Aura plans the nights and tells you if it works.".noopLocalized)
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(NoopSpace.cardPadding)
            .noopCardGround(experimentCardFill(NoopHTMLColor.warm, Color(hex: 0x6F7FE8), sky: skyBehind))
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.warm.opacity(0.22), lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    @ViewBuilder private func running(_ e: StoredExperiment) -> some View {
        let night = ExperimentSchedule.night(on: today, plan: e.plan)
        let isOn: Bool = if case .on = night { true } else if case .washout(.on) = night { true } else { false }
        let itemTint = experimentItemHue(e.plan.itemID)
        let tint = experimentHue(e.plan.outcome.key)
        let index = dayIndex(today, from: e.plan.startDay)
        Button { open = e } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    Image(systemName: itemSymbol(e.plan.itemID))
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(Circle().fill(LinearGradient(colors: [itemTint, tint], startPoint: .topLeading, endPoint: .bottomTrailing)))
                        .shadow(color: itemTint.opacity(0.4), radius: 12, y: 3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Experiment".noopLocalized.noopCaps)
                            .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold))
                            .noopCapsTracking(1.3)
                            .foregroundStyle(itemTint)
                        Text("Does \(itemName(e.plan.itemID).lowercased()) change your \(e.plan.outcome.title.midSentence)?")
                            .noopCardFont(.title(NoopType.body, weight: .regular))
                            .foregroundStyle(NoopHTMLColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                weekAhead(e, index: index, itemTint: itemTint)
                HStack {
                    NoopTonightLine(night: night, itemID: e.plan.itemID, tint: itemTint)
                    Spacer(minLength: 0)
                    if isOn {
                        Button { log(e) } label: {
                            Label(loggedTonight ? String(localized: "Done") : String(localized: "Log it"), systemImage: loggedTonight ? "checkmark" : "plus")
                                .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(loggedTonight ? NoopHTMLColor.green : .white)
                                .contentTransition(.symbolEffect(.replace))
                                .padding(.horizontal, 14)
                                .frame(height: 32)
                                .background(Capsule().fill(loggedTonight ? NoopHTMLColor.green.opacity(0.14) : itemTint.opacity(0.85)))
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(NoopPlainHitStyle())
                        .disabled(loggedTonight)
                    }
                }
                HStack(spacing: 10) {
                    NoopExperimentProgress(done: min(index, e.plan.plannedNights), total: e.plan.plannedNights, tint: tint)
                    Text("Night \(min(index + 1, e.plan.plannedNights)) of \(e.plan.plannedNights)")
                        .noopCardFont(.sans(NoopType.caption, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .monospacedDigit()
                        .fixedSize()
                }
            }
            .padding(NoopSpace.cardPadding)
            .noopCardGround(experimentCardFill(itemTint, tint, sky: skyBehind))
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(itemTint.opacity(0.26), lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .task(id: "\(e.id)-\(today)") {
            let rows = await repo.logEntries(day: today)
            loggedTonight = rows.contains { $0.item == e.plan.itemID && $0.answer != false }
                && (e.plan.itemID != FastLog.item || rows.contains { $0.id.hasPrefix(FastLog.idPrefix) && $0.end == nil })
        }
        .sheet(item: $open) { e in
            NoopExperimentPage(experiment: e).environment(repo).noopSheet([.large])
        }
    }

    /// Tonight and the six nights after it, as in the start sheet: filled is with, faint is without,
    /// outlined is a night left out. Tonight carries a ring.
    private func weekAhead(_ e: StoredExperiment, index: Int, itemTint: Color) -> some View {
        let start = Repository.dayKeyDate(today) ?? Date()
        return HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { k in
                let date = Calendar.current.date(byAdding: .day, value: k, to: start) ?? start
                let n = ExperimentSchedule.night(at: index + k, layout: e.plan.layout, washout: e.plan.washout)
                VStack(spacing: 5) {
                    Group {
                        switch n {
                        case .on: RoundedRectangle(cornerRadius: 6, style: .continuous).fill(itemTint)
                        case .off: RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.12))
                        case .washout: RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.2), lineWidth: 1)
                        case .outside: Color.clear
                        }
                    }
                    .frame(height: 22)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(k == 0 ? Color.white.opacity(0.85) : .clear, lineWidth: 1.5).padding(-3))
                    Text(k == 0 ? String(localized: "Tonight") : date.formatted(.dateTime.weekday(.abbreviated)))
                        .noopCardFont(.sans(NoopType.eyebrow, weight: k == 0 ? .semibold : .regular))
                        .foregroundStyle(k == 0 ? AnyShapeStyle(NoopHTMLColor.ink) : AnyShapeStyle(.noopCardFaint))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 3)
        .accessibilityHidden(true)
    }

    /// Nights since the start: 0 on the first night.
    private func dayIndex(_ day: String, from start: String) -> Int {
        guard let d = Repository.dayKeyDate(day), let s = Repository.dayKeyDate(start) else { return 0 }
        return max(0, Calendar.current.dateComponents([.day], from: s, to: d).day ?? 0)
    }


    private func log(_ e: StoredExperiment) {
        NoopHaptics.play(.add)
        noopWithAnimation(NoopMotion.pop) { loggedTonight = true }
        Task {
            // Tonight's fast starts now; any other thing is a logged answer.
            if e.plan.itemID == FastLog.item { await repo.startFast(day: today, source: .tap) }
            else { _ = await repo.addLogEntry(item: e.plan.itemID, day: today, start: Int(Date().timeIntervalSince1970), answer: true, source: .tap) }
            navigation.logRevision += 1   // the Timeline on Today reloads on this
        }
    }
}
