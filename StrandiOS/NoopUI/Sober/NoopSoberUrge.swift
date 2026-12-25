#if os(iOS)
import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: - The urge screen (22 Dec 2026)
//
// What does a person fighting an urge at 23:00 need? A button they can find, something that starts by itself, one thing
// to do, one person to reach. So the breath is already moving when the screen is up, its haptics lead without looking,
// and nothing here needs a network, asks for a rating, counts down, or names the habit. The urge is saved at the tap.
// It opens while Sober is locked too (`SoberLock`): then without the wearer's plan, reason or person, and with the words
// that fit any habit.

/// The urge on screen: its row, saved the moment it is asked for, and the counter it belongs to.
@MainActor
@Observable
final class NoopSoberUrge: Identifiable {
    enum Step { case breathe, act, reach, passed, slip }

    @ObservationIgnored let id = UUID()
    @ObservationIgnored let started: Date
    var step = Step.breathe
    private(set) var counter: DetoxLog.State
    private(set) var row: LogEntryRow
    /// The counters the screen can switch to, in the order they had at the tap.
    @ObservationIgnored let counters: [DetoxLog.State]
    @ObservationIgnored private let repo: Repository
    /// A picture's sample urge is never written, even when it closes after the sample is gone.
    @ObservationIgnored private let real = SoberStore.shared.sample == nil
    /// The last write: each waits for the one before it, so a quick answer is never overtaken by the tap's own row.
    @ObservationIgnored private var writing: Task<Void, Never>?

    init(counter: DetoxLog.State, of counters: [DetoxLog.State], repo: Repository) {
        self.repo = repo
        self.counters = counters
        let now = Date()
        started = now
        self.counter = counter
        row = SoberUrge.row(counter.target, at: now, day: NoopCycleDay.day(for: now))
        save()
        banner()
    }

    /// An urge with no answer yet, opened again from its banner.
    init(again row: LogEntryRow, counter: DetoxLog.State, of counters: [DetoxLog.State], repo: Repository) {
        self.repo = repo
        self.counters = counters
        self.counter = counter
        started = Date(timeIntervalSince1970: TimeInterval(row.start ?? row.createdAt))
        self.row = row
        self.row.end = nil
        save()
        banner()
    }

    /// On the Lock Screen while there is no answer (`SoberUrgeActivity`).
    private func banner() {
        guard real else { return }
        if row.answer == nil { SoberUrgeActivity.shared.start(row) } else { SoberUrgeActivity.shared.end() }
    }

    /// Every write so far is in the store.
    func settled() async { await writing?.value }

    /// The same urge, for another counter.
    func pick(_ next: DetoxLog.State) {
        counter = next
        row.note = next.target.key
        save()
        banner()
    }

    /// It passed (true), had some (false), or back to open (nil).
    func answer(_ answer: Bool?) {
        row.answer = answer
        row.end = answer == nil ? nil : Int(Date().timeIntervalSince1970)
        save()
        banner()
    }

    /// What set it off and what helped, both optional.
    func note(_ trigger: SoberUrge.Trigger?, helped: SoberUrge.Help?) {
        row.unit = SoberUrge.unit(trigger, helped)
        save()
    }

    /// On a cut-down goal: one more, added to the week. It is no slip.
    func hadOne(_ goal: SoberGoal.State) {
        answer(false)
        write { await $0.addSoberUse(goal, amount: goal.setup.unit.step) }
    }

    /// The screen was left. An urge with no answer keeps none.
    func leave() {
        guard row.end == nil else { return }
        row.end = Int(Date().timeIntervalSince1970)
        save()
    }

    /// The slip itself, with the urge it came from.
    func slip(kept: Bool, at: Date, trigger: SoberUrge.Trigger?) {
        let counter = counter
        // The urge as it was before "I had some": what an undo puts back.
        var before = row
        before.answer = nil
        let urge = before
        write { await $0.saveSoberSlip(counter, kept: kept, at: at, trigger: trigger, urge: urge) }
    }

    private func save() {
        let row = row
        write { await $0.saveSoberUrge(row) }
    }

    private func write(_ work: @escaping @MainActor (Repository) async -> Void) {
        guard real else { return }
        let before = writing, repo = repo
        writing = Task {
            await before?.value
            await work(repo)
        }
    }
}

struct NoopSoberUrgeScreen: View {
    let urge: NoopSoberUrge
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var trigger: SoberUrge.Trigger?
    @State private var helped: SoberUrge.Help?
    /// iOS does not let Aura send notifications, so it cannot check on the wearer.
    @State private var blocked = NoopSoberDemo.state == "check-blocked"
    private let store = SoberStore.shared
    private let notices = SoberNoticeState.shared

    private let lock = SoberLock.shared

    private var plan: SoberPlan { lock.hides ? SoberPlan() : store.shown.plans[urge.counter.id] ?? SoberPlan() }
    private var pack: SoberPack { lock.hides ? .general : SoberPack.of(urge.counter.target, plan: plan) }
    /// The cut-down goal this urge belongs to, if it is one.
    private var goal: SoberGoal.State? { store.shown.goals.first { $0.id == urge.counter.id } }
    /// "I had some" fits what is taken. For the rest it is a slip, or on a goal what the tap adds to the week.
    private var gaveIn: String {
        if lock.hides { return goal == nil ? "I slipped" : "I had some" }
        if pack.isTakenIn { return "I had some" }
        return goal.map { NoopSoberGoalText.add($0.setup) } ?? "I slipped"
    }
    /// The sentence under the breath. A habit held in the hand is put away first; the breath can be felt, not only seen.
    private var opening: String {
        guard pack.leadsByTouch else { return String(localized: "You don't have to decide anything yet.") }
        return pack == .vaping ? String(localized: "Put it out of reach. You can follow the breath by touch.")
            : String(localized: "Put the phone face down. You can follow the breath by touch.")
    }

    var body: some View {
        GeometryReader { room in
            ScrollView {
                VStack(spacing: NoopSpace.l) {
                    top
                    switch urge.step {
                    case .breathe, .act, .reach: help
                    case .passed: passed
                    case .slip: slip
                    }
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, NoopSpace.gutter)
                .padding(.vertical, NoopSpace.s)
                .frame(maxWidth: .infinity, minHeight: room.size.height, alignment: .top)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .modifier(NoopSoberGround(light: .night, tint: NoopHTMLColor.blue, glow: 300, screen: true))
        .noopPageAccent(.blue)
        .noopAnimation(NoopMotion.swap, value: urge.step)
        .onDisappear { urge.leave() }
        // Off to iOS Settings: on the way back it can be asked for again.
        .onChange(of: scenePhase) { _, phase in if phase == .background { blocked = false } }
    }

    // MARK: Top

    /// Close, and with several counters the other ones, one tap each. Their symbols alone: no habit is named here.
    private var top: some View {
        HStack(spacing: NoopSpace.s) {
            NoopCloseButton { dismiss() }
            Spacer(minLength: 0)
            if urge.counters.count > 1, urge.step != .passed, !lock.hides {
                ForEach(urge.counters.prefix(4)) { counter in
                    let on = counter.id == urge.counter.id
                    Button { urge.pick(counter) } label: {
                        Image(systemName: counter.target.symbol)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(on ? NoopHTMLColor.canvas : NoopHTMLColor.inkSoft)
                            .frame(width: 44, height: 44)
                            .background(on ? NoopHTMLColor.ink : Color.white.opacity(0.1), in: Circle())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityLabel(Text(verbatim: counter.target.title.noopLocalized))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .sensoryFeedback(.selection, trigger: urge.counter.id)
    }

    // MARK: The urge, open

    @ViewBuilder private var help: some View {
        let small = urge.step != .breathe
        Spacer(minLength: 0)
        // Round the breath, a ring to spin: hands that want something have it without a tap. It names no habit and no days.
        NoopSoberBreath(started: urge.started, side: small ? 138 : 248)
            .overlay { NoopSoberUrgeRing(size: small ? 150 : 270) }
            .frame(width: small ? 150 : 270, height: small ? 150 : 270)
        if !small {
            Text(verbatim: opening)
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).foregroundStyle(NoopHTMLColor.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
        VStack(spacing: NoopSpace.s) {
            switch urge.step {
            case .act: act
            case .reach: reach
            default:
                big("Do something", symbol: "figure.walk") { urge.step = .act }
                big("Reach someone", symbol: "person.fill") { urge.step = .reach }
                check
            }
            NoopActionButton(title: "It passed", variant: .secondary) {
                NoopHaptics.play(.save)
                urge.answer(true)
                urge.step = .passed
            }
            NoopActionButton(title: gaveIn, variant: .plain) {
                NoopHaptics.play(.tick)
                // Some is part of cutting down: it goes to the week, and there is no slip to ask about.
                if let goal {
                    urge.hadOne(goal)
                    dismiss()
                } else {
                    urge.answer(false)
                    urge.step = .slip
                    // The next step holds the chips. Refused, it asks its questions without them, and the dose warning names no habit.
                    lock.unlock()
                }
            }
            .environment(\.noopAccent, NoopAccent(fill: NoopHTMLColor.copy))
        }
    }

    /// When the "Check on me" asked for comes; a picture has its own.
    private var checkAt: Date? { NoopSoberDemo.state == "check-on-me" ? Date().addingTimeInterval(1_200) : notices.checkAt.flatMap { $0 > Date() ? $0 : nil } }

    /// One notice in twenty minutes, asked for each time. It names nothing, and a counter on a break gets none.
    @ViewBuilder private var check: some View {
        if blocked {
            HStack(spacing: NoopSpace.s) {
                checkLine(String(localized: "Notifications for Aura are off."))
                checkButton("Open iOS Settings") { NoopSoberNoticesSheet.openSettings(openURL) }
            }
        } else if let checkAt {
            HStack(spacing: NoopSpace.s) {
                checkLine(String(localized: "Aura checks on you at \(checkAt.formatted(date: .omitted, time: .shortened))."))
                checkButton("Cancel") {
                    NoopHaptics.play(.cancel)
                    SoberReminders.cancelCheck()
                }
            }
        } else if !store.shown.resting.contains(where: { $0.id == urge.counter.id }) {
            NoopActionButton(title: "Check on me in 20 minutes", systemImage: "bell.fill", variant: .plain) {
                NoopHaptics.play(.tick)
                guard store.sample == nil else { return }
                let counter = urge.counter.id
                Task { blocked = await !SoberReminders.checkOnMe(counter) }
            }
        }
    }

    private func checkLine(_ text: String) -> some View {
        Text(verbatim: text).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func checkButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.blueLight)
                .multilineTextAlignment(.trailing)
                .frame(minWidth: 64, minHeight: 52, alignment: .trailing)
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private func big(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            NoopHaptics.play(.tick)
            action()
        } label: {
            HStack(spacing: NoopSpace.s) {
                Image(systemName: symbol).font(.system(size: 19, weight: .semibold)).foregroundStyle(NoopHTMLColor.blueLight)
                    .frame(width: 28)
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, NoopSpace.l)
            .frame(maxWidth: .infinity, minHeight: 64)
            .modifier(NoopStackSurface(radius: NoopRadius.panel))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private func back(_ title: String) -> some View {
        HStack(spacing: NoopSpace.xs) {
            Text(title.noopLocalized).font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).foregroundStyle(NoopHTMLColor.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button {
                NoopHaptics.play(.tick)
                urge.step = .breathe
            } label: {
                Text("Back").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.blueLight)
                    .frame(minWidth: 64, minHeight: 52, alignment: .trailing)
            }
            .buttonStyle(NoopHTMLPressStyle())
        }
    }

    /// The wearer's own plan first, then four things from the pack, then the reason, for who wants it.
    @ViewBuilder private var act: some View {
        back("Do something")
        unlock
        if let own = plan.plan {
            line(own, symbol: "star.fill", strong: true)
        }
        ForEach(pack.urgeHelp(on: Int(urge.started.timeIntervalSince1970) / SoberMath.day)) { line($0.text, symbol: $0.symbol) }
        if let reason = plan.reason {
            Text(verbatim: reason)
                .font(NoopHTMLFont.outfit(NoopType.body, weight: .light)).foregroundStyle(NoopHTMLColor.inkSoft)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, NoopSpace.xs)
                .accessibilityLabel(Text(verbatim: String(localized: "Your reason") + ". " + reason))
        }
    }

    /// What the wearer wrote is one look away.
    @ViewBuilder private var unlock: some View {
        if lock.hides {
            NoopActionButton(title: "Unlock to see what you wrote", systemImage: "lock.open.fill", variant: .plain) {
                NoopHaptics.play(.tick)
                lock.unlock()
            }
        }
    }

    private func line(_ text: String, symbol: String, strong: Bool = false) -> some View {
        HStack(spacing: NoopSpace.s) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(NoopHTMLColor.blueLight)
                .frame(width: 28).accessibilityHidden(true)
            Text(verbatim: text)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: strong ? .semibold : .medium)).foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, NoopSpace.m).padding(.vertical, NoopSpace.s)
        .frame(minHeight: 52)
        .modifier(NoopStackSurface(radius: NoopRadius.card))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var reach: some View {
        back("Reach someone")
        unlock
        if let person = plan.person {
            let number = person.phone.filter { $0.isNumber || $0 == "+" }
            Text(verbatim: person.name)
                .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            big("Call", symbol: "phone.fill") { if let url = URL(string: "tel:" + number) { openURL(url) } }
            big("Message", symbol: "message.fill") { if let url = URL(string: "sms:" + number) { openURL(url) } }
        }
        big("Find help near you", symbol: "hand.raised.fill") { openURL(NoopSoberSupportLink.url(pack)) }
            .accessibilityHint("Opens a list of free, confidential helplines")
        // Locked, it stands here for every habit: a line that saves a life is not taken away, and names nothing this way.
        if lock.hides || pack.helpTopics.contains(NoopSoberSupportLink.crisisTopic) {
            big("Thoughts of ending your life? Talk to someone now", symbol: "heart.fill") {
                openURL(NoopSoberSupportLink.url(topic: NoopSoberSupportLink.crisisTopic))
            }
            .accessibilityHint("Opens a list of free, confidential helplines")
        }
    }

    // MARK: After

    private var passed: some View {
        VStack(spacing: NoopSpace.xl) {
            Spacer(minLength: 0)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 56, weight: .light)).foregroundStyle(NoopHTMLColor.blueLight)
                .accessibilityHidden(true)
            Text("It passed. Thank you for staying with it.")
                .font(NoopHTMLFont.outfit(NoopType.title2, weight: .light)).foregroundStyle(NoopHTMLColor.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            NoopSoberTriggers(picked: Binding(get: { trigger }, set: { trigger = $0; urge.note($0, helped: helped) }), tint: NoopHTMLColor.blueLight)
            NoopSoberHelped(picked: Binding(get: { helped }, set: { helped = $0; urge.note(trigger, helped: $0) }), tint: NoopHTMLColor.blueLight)
            Spacer(minLength: 0)
            NoopActionButton(title: "Done") { dismiss() }
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private var slip: some View {
        NoopSoberSlip(counter: urge.counter, now: Int(urge.started.timeIntervalSince1970)) { kept, at, trigger in
            urge.slip(kept: kept, at: at, trigger: trigger)
            dismiss()
        }
        NoopActionButton(title: "Undo", variant: .plain) {
            NoopHaptics.play(.cancel)
            urge.answer(nil)
            urge.step = .breathe
        }
    }
}

/// Sixty lines round the breath, one of them bright, so the eye sees it turn.
private struct NoopSoberUrgeRing: View {
    let size: CGFloat
    private static let band = 0.86...0.99

    var body: some View {
        NoopSoberSpinner(tint: NoopHTMLColor.blue, size: size, notches: 60, band: Self.band) {
            Canvas { ctx, canvas in
                let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2), r = canvas.width / 2
                func line(_ i: Int, from: CGFloat) -> Path {
                    let a = Double(i) / 60 * 2 * .pi - .pi / 2
                    return Path {
                        $0.move(to: CGPoint(x: c.x + r * from * cos(a), y: c.y + r * from * sin(a)))
                        $0.addLine(to: CGPoint(x: c.x + r * Self.band.upperBound * cos(a), y: c.y + r * Self.band.upperBound * sin(a)))
                    }
                }
                let style = StrokeStyle(lineWidth: size > 200 ? 2 : 1.2, lineCap: .round)
                for i in 1..<60 {
                    let tall = i % 5 == 0
                    ctx.stroke(line(i, from: tall ? Self.band.lowerBound : 0.91), with: .color(NoopHTMLColor.blueLight.opacity(tall ? 0.5 : 0.26)), style: style)
                }
                ctx.stroke(line(0, from: Self.band.lowerBound), with: .color(.white.opacity(0.9)), style: style)
            }
            .accessibilityHidden(true)
        }
    }
}

/// The breath: four seconds in, six out, moving from the first frame. The circle is the one loop, at 30 frames a second;
/// the words and the haptics change with each breath. Reduce Motion: the circle stays, its light and the words lead.
private struct NoopSoberBreath: View {
    let started: Date
    let side: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var inhaling = true

    private static let inhale = 4.0, exhale = 6.0

    var body: some View {
        ZStack {
            NoopAnimatedTimeline(minimumInterval: 1.0 / 30.0, hero: true) { context in
                orb(level: reduceMotion ? 1 : Self.level(at: context.date.timeIntervalSince(started)))
            }
            .opacity(reduceMotion && !inhaling ? 0.5 : 1)
            // Reduce Motion keeps this one: it is light, not movement.
            .animation(reduceMotion ? .easeInOut(duration: inhaling ? Self.inhale : Self.exhale) : nil, value: inhaling)
            // The sphere's middle, dimmed under the words: they are white and the sphere is light.
            Circle().fill(RadialGradient(colors: [NoopHTMLColor.canvas.opacity(0.62), NoopHTMLColor.canvas.opacity(0.5), .clear],
                                         center: .center, startRadius: 0, endRadius: side * 0.29))
                .frame(width: side * 0.58, height: side * 0.58)
            Text(inhaling ? "Breathe in" : "Breathe out")
                .font(NoopHTMLFont.outfit(side > 200 ? NoopType.title3 : NoopType.subhead, weight: .medium))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.45), radius: 8, y: 2)
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(width: side * 0.4)
                .contentTransition(.opacity)
                .noopAnimation(NoopMotion.fade, value: inhaling)
        }
        .frame(width: side, height: side)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Breathe in for four seconds, out for six")
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            await lead()
        }
        .onDisappear { NoopHaptics.stopBreath() }
    }

    private func orb(level: Double) -> some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [NoopHTMLColor.blue.opacity(0.16 + 0.2 * level), .clear],
                                         center: .center, startRadius: 0, endRadius: side / 2))
            Circle().stroke(NoopHTMLColor.blueLight.opacity(0.18 + 0.32 * level), lineWidth: 1.5)
                .frame(width: side * 0.82, height: side * 0.82).scaleEffect(0.7 + 0.3 * level)
            NoopBreatheSphereArtwork(treatment: .screen, diameter: side * 0.58)
                .scaleEffect(0.62 + 0.38 * level)
        }
        .frame(width: side, height: side)
    }

    /// How full the breath is, 0…1, `t` seconds in.
    private static func level(at t: Double) -> Double {
        let u = max(0, t).truncatingRemainder(dividingBy: inhale + exhale)
        let part = u < inhale ? u / inhale : 1 - (u - inhale) / exhale
        return 0.5 - 0.5 * cos(.pi * part)
    }

    /// The word and the haptic of each half breath, on the circle's own clock.
    private func lead() async {
        while !Task.isCancelled {
            let u = max(0, Date().timeIntervalSince(started)).truncatingRemainder(dividingBy: Self.inhale + Self.exhale)
            let into = u < Self.inhale
            let left = into ? Self.inhale - u : Self.inhale + Self.exhale - u
            if inhaling != into { inhaling = into }
            NoopHaptics.breath(inhale: into, seconds: left)
            try? await Task.sleep(for: .seconds(left + 0.02))
        }
        NoopHaptics.stopBreath()
    }
}

// MARK: - Presenting it

/// The urge screen over whatever is open, for the page, Today's card and the deep link.
struct NoopSoberUrgePresenter: ViewModifier {
    @Bindable var navigation: NoopNavigation

    func body(content: Content) -> some View {
        content.fullScreenCover(item: $navigation.soberUrge) { urge in
            NoopSoberUrgeScreen(urge: urge)
                // The screen's own drawing runs; the pages under it rest.
                .environment(\.noopPageHidden, false)
                .environment(\.noopOnSheet, true)
                .environment(\.noopTabBarCover, 0)
                .onAppear { NoopSheetCover.shared.opened() }
                .onDisappear { NoopSheetCover.shared.closed() }
        }
    }
}

extension NoopNavigation {
    /// "I have an urge": saved now, for the counter named or the one in front. With no counter there is nothing to save it
    /// to, so the page opens on its question.
    @MainActor
    func openSoberUrge(_ counter: String? = nil, repo: Repository) {
        guard soberUrge == nil else { return }
        let store = SoberStore.shared
        func show() -> Bool {
            let counters = store.shown.counters + store.shown.goals.map(\.asCounter) + store.shown.resting
            guard let picked = counters.first(where: { $0.id == counter }) ?? counters.first else { return false }
            // Saved here, before anything is drawn.
            present(NoopSoberUrge(counter: picked, of: counters, repo: repo))
            return true
        }
        if store.loaded, show() { return }
        // Launched by a link: the counters are not read yet.
        Task {
            await store.reload(repo)
            if soberUrge == nil, !show() { reset(to: .sober) }
        }
    }

    /// The urge its banner stands for, by its number. One answered since, or too old to still be on, opens the page.
    @MainActor
    func resumeSoberUrge(_ number: String?, repo: Repository) {
        guard soberUrge == nil else { return }
        let store = SoberStore.shared
        Task {
            await store.reload(repo)
            let counters = store.shown.counters + store.shown.goals.map(\.asCounter) + store.shown.resting
            var row: LogEntryRow?
            if let number { row = await repo.soberUrge(number) }
            guard soberUrge == nil else { return }
            guard let row, row.answer == nil, Int(Date().timeIntervalSince1970) - (row.start ?? 0) <= SoberUrge.openFor,
                  let counter = counters.first(where: { $0.target.key == row.note }) else {
                SoberUrgeActivity.shared.end()
                reset(to: .sober)
                return
            }
            present(NoopSoberUrge(again: row, counter: counter, of: counters, repo: repo))
        }
    }

    /// A link can arrive over an open sheet, and a cover does not come up over one: that sheet goes first.
    @MainActor
    private func present(_ urge: NoopSoberUrge) {
        let root = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?
            .windows.first(where: \.isKeyWindow)?.rootViewController
        if let root, root.presentedViewController != nil {
            root.dismiss(animated: false) { self.soberUrge = urge }
        } else {
            soberUrge = urge
        }
    }

    /// The Sober page with one counter in front, or an ended one open. `leaving` opens the way to end or delete it.
    func openSober(_ counter: String? = nil, leaving: Bool = false) {
        soberLeaving = leaving
        soberCounter = counter
        if route != .sober { push(.sober) }
    }
}
#endif
