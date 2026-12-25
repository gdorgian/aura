#if os(iOS)
import SwiftUI
import StrandAnalytics
import WhoopStore

// MARK: - Sober: ending a counter, and bringing it back (23 Dec 2026)
//
// Someone may want out in a hard hour. The page shows what they have and asks what is going on, since an urge, a slip and
// a need for quiet each have a better answer than ending. Every way out is named for what it does, nothing pleads, and
// ending keeps everything. Only "Delete forever", inside an ended counter, removes anything.

/// The days, the greatest chip and the reason: the same head for leaving and for an ended counter.
private struct NoopSoberKept: View {
    let counter: DetoxLog.State
    let plan: SoberPlan?
    let now: Int

    var body: some View {
        let last = counter.last(now: now)
        // The same chips the case shows, one given a day before its anniversary too.
        let chip = counter.chips(now: last, given: NoopChipMarks().given(counter, now: last)).last?.chip
        HStack(alignment: .center, spacing: NoopSpace.m) {
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                Label(counter.target.title.noopLocalized, systemImage: counter.target.symbol)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(counter.target.tint)
                Text(verbatim: NoopSoberText.free(seconds: counter.seconds(now: last)))
                    .font(NoopHTMLFont.outfit(NoopType.title1, weight: .light)).tracking(-0.8).foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            }
            Spacer(minLength: 0)
            if let chip {
                NoopChipStill(chip: chip, size: 72).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        if let reason = plan?.reason {
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                NoopSectionLabel("Your reason", color: NoopHTMLColor.copy)
                Text(verbatim: reason)
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct NoopSoberLeaveSheet: View {
    enum Choice { case urge, slip, rest, end }
    let counter: DetoxLog.State
    let plan: SoberPlan?
    let now: Int
    let choose: (Choice) -> Void
    let keep: () -> Void
    @State private var ending: Bool

    init(counter: DetoxLog.State, plan: SoberPlan?, now: Int, ending: Bool = false, choose: @escaping (Choice) -> Void, keep: @escaping () -> Void) {
        self.counter = counter
        self.plan = plan
        self.now = now
        self.choose = choose
        self.keep = keep
        _ending = State(initialValue: ending)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                NoopSoberKept(counter: counter, plan: plan, now: now)
                if ending { end } else { ask }
            }
            .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.xl)
        }
        .scrollIndicators(.hidden)
        .noopAnimation(NoopMotion.swap, value: ending)
        .noopPageSheetHeader("End this counter")
        .noopSheet()
    }

    private var ask: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            title("What's going on?")
            VStack(spacing: 0) {
                if counter.waits(now: now) == nil {
                    row("I have an urge", "Opens the breath, and what helps you.", "wind") { choose(.urge) }
                    Divider().overlay(NoopHTMLColor.border)
                    row("I slipped", "Your chips and your longest run stay.", "arrow.counterclockwise") { choose(.slip) }
                    Divider().overlay(NoopHTMLColor.border)
                }
                row("I need a break from it", "It leaves Today and stays quiet. The days keep counting until you bring it back.", "moon.zzz.fill") { choose(.rest) }
                Divider().overlay(NoopHTMLColor.border)
                row("I want to end it", "The count stops. Everything so far is kept.", "stop.circle") { ending = true }
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .modifier(NoopStackSurface())
        }
    }

    private var end: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            title("What stays when you end it")
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                kept("Your days so far", "calendar")
                kept("Your chips", "circle.circle.fill")
                kept("What you wrote", "text.alignleft")
            }
            .noopSoberCard()
            Text("You can bring it back at any time, from Ended counters on the Sober page.")
                .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            NoopActionButton(title: "Keep going") {
                NoopHaptics.play(.tick)
                keep()
            }
            .environment(\.noopAccent, NoopAccent(fill: counter.target.tint, ink: NoopHTMLColor.canvas))
            NoopSoberHold(title: "End counter", hint: "Hold to end the counter", question: "End this counter?", done: .save) { choose(.end) }
        }
    }

    private func title(_ key: String) -> some View {
        Text(key.noopLocalized)
            .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular)).foregroundStyle(NoopHTMLColor.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ title: String, _ detail: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            NoopHaptics.play(.tick)
            action()
        } label: {
            NoopDiscRow(symbol: symbol, tint: counter.target.tint, title: title, detail: detail) {
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private func kept(_ text: String, _ symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(counter.target.tint).frame(width: 22)
                .accessibilityHidden(true)
            Text(text.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A button held for three seconds: the ring fills and the hand feels it rise; letting go takes it back. With VoiceOver or
/// Switch Control it is a plain button and a second question; any other assistive tap gets that question too.
struct NoopSoberHold: View {
    let title: String
    let hint: String
    let question: String
    let done: NoopHaptics.Kind
    let action: () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @Environment(\.scenePhase) private var scenePhase
    @State private var holding = false
    @State private var asking = false

    private static let seconds = 3.0

    var body: some View {
        Group {
            if voiceOver || switchControl {
                NoopActionButton(title: title, variant: .plain) { asking = true }
            } else {
                HStack(spacing: NoopSpace.s) {
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.18), lineWidth: 3)
                        Circle().trim(from: 0, to: holding ? 1 : 0)
                            .stroke(NoopHTMLColor.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            // Reduce Motion keeps this one: it shows how long is left to hold.
                            .animation(holding ? .linear(duration: Self.seconds) : .easeOut(duration: 0.2), value: holding)
                    }
                    .frame(width: 26, height: 26)
                    Text(hint.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 56)
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: Self.seconds, maximumDistance: 60) {
                    finish()
                } onPressingChanged: { pressing in
                    holding = pressing
                    if pressing { NoopHaptics.breath(inhale: true, seconds: Self.seconds) } else { NoopHaptics.stopBreath() }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(title.noopLocalized))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { asking = true }
            }
        }
        .onDisappear { NoopHaptics.stopBreath() }
        .onChange(of: scenePhase) { _, phase in SoberLock.closeQuestions(phase) { asking = false } }
        .confirmationDialog(question.noopLocalized, isPresented: $asking, titleVisibility: .visible) {
            Button(title.noopLocalized, role: .destructive) { finish() }
        }
    }

    private func finish() {
        NoopHaptics.stopBreath()
        NoopHaptics.play(done)
        action()
    }
}

/// The ended counters, the last ended first, and one of them opened.
struct NoopSoberEndedSheet: View {
    enum Step: Equatable { case list, open(String), ask(String), slip(String) }
    let plans: [String: SoberPlan]
    /// Whether the habit is counted already, by a counter or a goal.
    let isTaken: (DetoxLog.State) -> Bool
    let bringBack: (DetoxLog.State) -> Void
    let slipped: (_ counter: DetoxLog.State, _ kept: Bool, _ at: Date, _ trigger: SoberUrge.Trigger?) -> Void
    let delete: (DetoxLog.State) -> Void
    @Environment(Repository.self) private var repo
    @State private var ended: [DetoxLog.State]?
    @State private var step: Step
    @State private var lift: NoopChipLift?
    /// Opened on one counter: there is no list to go back to.
    private let direct: Bool

    init(step: Step = .list, plans: [String: SoberPlan], isTaken: @escaping (DetoxLog.State) -> Bool, bringBack: @escaping (DetoxLog.State) -> Void,
         slipped: @escaping (_ counter: DetoxLog.State, _ kept: Bool, _ at: Date, _ trigger: SoberUrge.Trigger?) -> Void,
         delete: @escaping (DetoxLog.State) -> Void) {
        self.plans = plans
        self.isTaken = isTaken
        self.bringBack = bringBack
        self.slipped = slipped
        self.delete = delete
        direct = step != .list
        _step = State(initialValue: step)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                switch step {
                case .list: list
                case .open(let id): found(id) { opened($0) }
                case .ask(let id): found(id) { ask($0) }
                case .slip(let id): found(id) { counter in
                    NoopSoberSlip(counter: counter, now: counter.last(now: .max), from: counter.row.end) { kept, at, trigger in slipped(counter, kept, at, trigger) }
                }
                }
            }
            .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.xl)
        }
        .scrollIndicators(.hidden)
        .noopAnimation(NoopMotion.swap, value: step)
        .noopPageSheetHeader("Ended counters")
        .noopSheet()
        .noopChipStage($lift)
        .task { ended = await repo.endedDetoxes() }
        .onReceive(NotificationCenter.default.publisher(for: .noopDetoxChanged)) { _ in Task { ended = await repo.endedDetoxes() } }
    }

    @ViewBuilder private func found<V: View>(_ id: String, @ViewBuilder _ view: (DetoxLog.State) -> V) -> some View {
        if let counter = ended?.first(where: { $0.id == id }) { view(counter) }
    }

    @ViewBuilder private var list: some View {
        if let ended {
            VStack(spacing: 0) {
                ForEach(ended) { counter in
                    Button {
                        NoopHaptics.play(.tick)
                        step = .open(counter.id)
                    } label: {
                        NoopDiscRow(symbol: counter.target.symbol, tint: counter.target.tint, title: counter.target.title, detail: span(counter)) {
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                        }
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    if counter.id != ended.last?.id { Divider().overlay(NoopHTMLColor.border) }
                }
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .modifier(NoopStackSurface())
        }
    }

    /// "23 days · ended 5 May 2026".
    private func span(_ counter: DetoxLog.State) -> String {
        let last = counter.last(now: .max)
        return NoopSoberText.free(seconds: counter.seconds(now: last)) + " · " + String(localized: "ended \(NoopSoberText.since(last))")
    }

    @ViewBuilder private func opened(_ counter: DetoxLog.State) -> some View {
        let last = counter.last(now: .max)
        NoopSoberKept(counter: counter, plan: plans[counter.id], now: last)
        note(String(localized: "From \(NoopSoberText.since(counter.started)) to \(NoopSoberText.since(last))"))
        if !counter.chips(now: last, given: NoopChipMarks().given(counter, now: last)).isEmpty {
            NoopChipCase(counter: counter, plan: plans[counter.id], now: last, latest: 3, ahead: false, out: lift) { lift = $0 }
        }
        if isTaken(counter) {
            note(String(localized: "This habit has a running count, so this one stays here."))
        } else if ended?.first(where: { $0.target == counter.target })?.id != counter.id {
            note(String(localized: "You counted this again later. The later counter is the one to bring back."))
        } else {
            NoopActionButton(title: "Bring it back") {
                NoopHaptics.play(.tick)
                step = .ask(counter.id)
            }
            .environment(\.noopAccent, NoopAccent(fill: counter.target.tint, ink: NoopHTMLColor.canvas))
        }
        if !direct {
            NoopActionButton(title: "All ended counters", variant: .plain) { step = .list }
                .environment(\.noopAccent, NoopAccent(fill: NoopHTMLColor.copy, ink: NoopHTMLColor.canvas))
        }
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Divider().overlay(NoopHTMLColor.border)
            note(String(localized: "Delete forever removes its days, chips, slips, urges and what you wrote. This cannot be undone."))
            NoopSoberHold(title: "Delete forever", hint: "Hold to delete it forever", question: "Delete this counter forever?", done: .remove) { delete(counter) }
        }
        .padding(.top, NoopSpace.l)
    }

    private func ask(_ counter: DetoxLog.State) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            NoopSoberKept(counter: counter, plan: nil, now: counter.last(now: .max))
            Text("Did you stay free in the meantime?")
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular)).foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            note(String(localized: "Yes counts every day since, as if it had never ended. No keeps the days and chips you had, and asks when."))
            NoopActionButton(title: "Yes", variant: .secondary) {
                NoopHaptics.play(.save)
                bringBack(counter)
            }
            NoopActionButton(title: "No", variant: .secondary) {
                NoopHaptics.play(.tick)
                step = .slip(counter.id)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The quiet rows at the foot of the page: the counters on a break, each with its way back, and the door to the ended ones.
struct NoopSoberQuietRows: View {
    let resting: [DetoxLog.State]
    let ended: Int
    let now: Int
    let bringBack: (DetoxLog.State) -> Void
    let openEnded: () -> Void

    var body: some View {
        if !resting.isEmpty || ended > 0 {
            VStack(spacing: 0) {
                ForEach(resting) { counter in
                    VStack(alignment: .leading, spacing: 0) {
                        NoopDiscRow(symbol: counter.target.symbol, tint: counter.target.tint, title: counter.target.title,
                                    detail: String(localized: "On a break") + " · " + NoopSoberText.free(seconds: counter.seconds(now: now))) { EmptyView() }
                        NoopActionButton(title: "Bring it back", variant: .secondary, size: .medium) {
                            NoopHaptics.play(.save)
                            bringBack(counter)
                        }
                        .environment(\.noopAccent, NoopAccent(fill: counter.target.tint, ink: NoopHTMLColor.canvas))
                        .padding(.bottom, NoopSpace.s)
                    }
                    if counter.id != resting.last?.id || ended > 0 { Divider().overlay(NoopHTMLColor.border) }
                }
                if ended > 0 {
                    Button(action: openEnded) {
                        NoopDiscRow(symbol: "archivebox.fill", tint: NoopHTMLColor.copy, title: "Ended counters", detail: "What you had is kept here.") {
                            Text(verbatim: String(ended)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                        }
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                }
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .modifier(NoopStackSurface())
        }
    }
}
#endif
