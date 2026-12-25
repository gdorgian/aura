#if os(iOS)
import SwiftUI
import StrandAnalytics
import WhoopStore

// MARK: - Sober (22 Dec 2026): its own page
//
// The wearer's question: "How long have I been free, what now, and is it doing anything?" The dial answers the first over
// the sky; one card says what comes next; the reason, what changed since, and the chips follow. "I have an urge" is
// pinned under the thumb. With no counter the page is the start question itself. A cut-down goal is a page of the same
// swipe with its week in the dial (`NoopSoberGoalCards`); it has no chips.

struct NoopSoberPage: View {
    var navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    @Environment(\.noopVisits) private var visits
    @Environment(\.noopPageHidden) private var pageHidden
    @Environment(\.noopTabRootPage) private var tabRootPage
    @Environment(\.noopTabBarCover) private var tabBarCover
    @Environment(\.noopLiveBarInset) private var liveBarInset
    /// The counter or goal in front.
    @State private var front: String?
    @State private var light = NoopSoberSky.now
    @State private var comparison: DetoxLog.Comparison?
    @State private var sheet: Sheet?
    /// The chip in the hand, or the moment one is given.
    @State private var lift: NoopChipLift?
    @State private var dial = NoopChipSpot()
    /// Read once a look: the line for milestones passed before there were chips.
    @State private var alreadyYours = false
    /// A counter made by mistake a moment ago (`DetoxLog.isJustMade`): one plain question.
    @State private var removing: DetoxLog.State?
    /// What a sheet asked for that comes up over the page: only once the sheet is gone.
    @State private var after: After?
    @State private var deletingGoal: SoberGoal.State?
    /// The counter just started: its reason is followed by its hard hours.
    @State private var settingUp: String?
    /// The morning and evening questions, as the wearer set them; nil asks for a year and then goes quiet.
    @AppStorage("noop.sober.daily") private var daily: Bool?
    /// After a start the notices are shown once, when the two optional questions are through or swiped away.
    @State private var offers = false
    /// The next question is on its way: the sheet between the two is gone for a moment.
    @State private var goingOn = false
    @Environment(\.scenePhase) private var scenePhase
    private let store = SoberStore.shared
    private let notices = SoberNoticeState.shared
    private let lock = SoberLock.shared

    private enum Sheet: Identifiable {
        /// The start question, with a habit picked when a card asked for it.
        case start(SoberPack?)
        case details(DetoxLog.State), slip(DetoxLog.State), edit(DetoxLog.State), chips(DetoxLog.State)
        /// `--noop-auto-shots` only: every chip, large and small.
        case gallery(NoopChipGallery.Part)
        case plan(DetoxLog.State, NoopSoberPlanSheet.Part)
        case back(Front), pack(DetoxLog.State), goal(SoberGoal.State)
        /// Quitting fully from a goal, when an ended counter (its id) for the same habit can come back.
        case quit(SoberGoal.State, earlier: String)
        /// Ending a counter; `ending` opens on the second page. The ended ones, or one of them.
        case leave(DetoxLog.State, ending: Bool), ended(NoopSoberEndedSheet.Step)
        case notices(atStart: Bool), lock

        var id: String {
            switch self {
            case .start: "start"
            case .details(let c): "details-" + c.id
            case .slip(let c): "slip-" + c.id
            case .edit(let c): "edit-" + c.id
            case .chips(let c): "chips-" + c.id
            case .gallery(let part): "gallery-" + part.rawValue
            case .plan(let c, let part): part.rawValue + "-" + c.id
            case .back(let f): "back-" + f.id
            case .pack(let c): "pack-" + c.id
            case .goal(let g): "goal-" + g.id
            case .quit(let g, _): "quit-" + g.id
            case .leave(let c, _): "leave-" + c.id
            case .ended(let step): "ended-\(step)"
            case .notices: "notices"
            case .lock: "lock"
            }
        }
    }

    /// One page of the swipe.
    private enum Front: Identifiable {
        case counter(DetoxLog.State), goal(SoberGoal.State)

        var id: String { switch self { case .counter(let c): c.id; case .goal(let g): g.id } }
        var target: DetoxLog.Target { switch self { case .counter(let c): c.target; case .goal(let g): g.target } }
        var started: Int { switch self { case .counter(let c): c.started; case .goal(let g): g.started } }
        var running: DetoxLog.State? { if case .counter(let c) = self { c } else { nil } }
    }

    private enum After { case urge(String), remove(DetoxLog.State), deleteGoal(SoberGoal.State) }

    private func go(_ next: After) {
        guard sheet == nil else {
            after = next
            sheet = nil
            return
        }
        switch next {
        case .urge(let id): navigation.openSoberUrge(id, repo: repo)
        case .remove(let counter): removing = counter
        case .deleteGoal(let goal): deletingGoal = goal
        }
    }

    /// What the comparison is worked out from; it runs again when one of them changes.
    private struct Nights: Equatable {
        var counter: String?
        var started: Int?
        var days: Int
        var visits: Int
    }

    /// The page is in front and locked, with no urge over it: iOS asks who it is.
    private var asks: Bool { lock.hides && !pageHidden && scenePhase == .active && navigation.soberUrge == nil }

    /// What a chip's moment waits for: the page in front with nothing over it.
    private struct Look: Equatable {
        var hidden: Bool, covered: Bool
        var visits: Int
        var shown: SoberStore.Shown
    }

    private var look: Look {
        Look(hidden: pageHidden, covered: sheet != nil || lift != nil || removing != nil || deletingGoal != nil || navigation.celebrating
                || navigation.soberUrge != nil || navigation.addSheetPresented || lock.hides,
             visits: visits, shown: store.shown)
    }

    private var counters: [DetoxLog.State] { store.shown.counters }
    private var fronts: [Front] { counters.map { .counter($0) } + store.shown.goals.map { .goal($0) } }
    private var shownFront: Front? { fronts.first { $0.id == front } ?? fronts.first }
    private var shown: DetoxLog.State? { shownFront?.running }
    private var taken: [(target: DetoxLog.Target, pack: SoberPack)] {
        let resting: [Front] = store.shown.resting.map { .counter($0) }
        return (fronts + resting).map { ($0.target, pack($0)) }
    }
    /// Counted before or on a break: the start question offers these back.
    private var before: [(target: DetoxLog.Target, pack: SoberPack)] {
        var out: [(target: DetoxLog.Target, pack: SoberPack)] = store.shown.resting.map { ($0.target, pack(.counter($0))) }
        for row in store.shown.ended {
            guard let target = DetoxLog.Target(key: row.note ?? "") else { continue }
            let pack = SoberPack.of(target, plan: store.shown.plans[row.id])
            if !SoberPack.isTaken(target, pack: pack, by: taken) { out.append((target, pack)) }
        }
        return out
    }

    private func plan(_ front: Front) -> SoberPlan { store.shown.plans[front.id] ?? SoberPlan() }
    private func pack(_ front: Front) -> SoberPack { SoberPack.of(front.target, plan: plan(front)) }

    var body: some View {
        let front = shownFront, counter = front?.running, hides = lock.hides
        VStack(spacing: 0) {
            NoopScreen(bottomInset: front == nil ? 116 : NoopSpace.l, topInset: 56) {
                VStack(spacing: 0) {
                    header(hides ? nil : front)
                    if store.loaded {
                        Group {
                            if let front { home(front) } else {
                                NoopSoberStart(taken: taken, picked: NoopSoberDemo.picked, cuts: NoopSoberDemo.cuts, before: before,
                                               bringBack: { bringBack($0) }, show: {
                                    NotificationCenter.default.post(name: NoopPageLayout.showSection, object: NoopSoberStart.below)
                                }) { start($0) }
                                    .padding(.top, NoopSpace.s)
                                quietFoot(now: Int(Date().timeIntervalSince1970)).padding(.top, NoopSpace.sectionGap)
                            }
                        }
                        .modifier(NoopSoberCover(says: false))
                    }
                }
            }
            // With a counter the urge button stands between the page and the tab bar: the page ends at the button.
            .environment(\.noopTabBarCover, front == nil ? tabBarCover : 0)
            .environment(\.noopLiveBarInset, front == nil ? liveBarInset : 0)
            .noopScrollFade(bottom: front == nil ? 0 : NoopSpace.l)
            .overlay { if hides { NoopSoberLocked() } }
            if front != nil { urgeButton }
        }
        .modifier(NoopSoberGround(light: light, tint: hides ? NoopIntakeTone.detox : front?.target.tint ?? NoopIntakeTone.detox))
        .modifier(NoopSoberReads())
        .noopFrontTask(id: Nights(counter: counter?.id, started: counter?.started, days: repo.days.count, visits: visits)) {
            comparison = counter.map { NoopSoberDemo.comparison($0) ?? DetoxLog.compare(days: repo.days, start: Date(timeIntervalSince1970: TimeInterval($0.started))) }
        }
        .onChange(of: fronts.map(\.id), initial: true) { bringForward() }
        .onChange(of: navigation.soberCounter) { bringForward() }
        .onChange(of: store.loaded) { bringForward() }
        .onChange(of: notices.tapped) { bringForward() }
        .onChange(of: daily) { Task { await SoberReminders.plan(repo: repo) } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { forgetNotice() }
            SoberLock.closeQuestions(phase) { removing = nil; deletingGoal = nil }
        }
        .onChange(of: pageHidden, initial: true) { was, hidden in
            if hidden, !was { forgetNotice(); lock.leavePage() }
            guard !hidden else {
                if alreadyYours { NoopChipMarks().saidAlreadyYours(); alreadyYours = false }
                return
            }
            light = NoopSoberSky.now
        }
        .modifier(NoopSoberAsking(asks: asks, hides: hides) {
            bringForward()
            offerNotices()
        })
        .task(id: look) {
            guard !look.hidden, !look.covered else { return }
            // A beat after arriving, so the dial stands before it comes forward.
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            giveChip()
        }
        .sheet(item: $sheet, onDismiss: {
            guard let next = after else { offerNotices(); return }
            after = nil
            go(next)
        }, content: { sheetPage($0).modifier(NoopSoberCover()) })
        .noopChipStage($lift, navigation: navigation)
        .confirmationDialog("Remove this counter?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { counter in
            Button("Remove counter", role: .destructive) { Task { await repo.deleteDetox(counter.row) } }
        } message: { _ in
            Text("You made it less than a day ago and nothing is in it yet.")
        }
        // `--noop-auto-shots` only: the walk opens the sheets and the stage by name.
        .onReceive(NoopAutoScroll.shotSheets) { name in
            lift = name.flatMap { NoopSoberDemo.lift($0) }
            sheet = switch name {
            case "sober-slip": shown.map { Sheet.slip($0) }
            case "sober-details": shown.map { Sheet.details($0) }
            case "sober-case": shown.map { Sheet.chips($0) }
            case "sober-looking-back": shownFront.map { Sheet.back($0) }
            case "sober-hours": shown.map { Sheet.plan($0, .hours) }
            case "sober-treat": shown.map { Sheet.plan($0, .treat) }
            case "sober-edit": shown.map { Sheet.edit($0) }
            case "sober-pack": shown.map { Sheet.pack($0) }
            case "sober-goal-edit": store.shown.goals.first.map { Sheet.goal($0) }
            case "sober-goal-quit": store.shown.goals.first.flatMap { goal in earlier(goal).map { Sheet.quit(goal, earlier: $0) } }
            case "sober-add": Sheet.start(nil)
            case "sober-add-vaping": Sheet.start(.vaping)
            case "sober-leave": shown.map { Sheet.leave($0, ending: false) }
            case "sober-leave-end": shown.map { Sheet.leave($0, ending: true) }
            case "sober-ended": Sheet.ended(.list)
            case "sober-ended-one": store.shown.ended.first.map { Sheet.ended(.open($0.id)) }
            case "sober-ended-older": store.shown.ended.last.map { Sheet.ended(.open($0.id)) }
            case "sober-bring-back": store.shown.ended.first.map { Sheet.ended(.ask($0.id)) }
            case "sober-lock": Sheet.lock
            case "sober-notices": Sheet.notices(atStart: false)
            case "sober-notices-start": Sheet.notices(atStart: true)
            case "sober-chips-days": Sheet.gallery(.days)
            case "sober-chips-years": Sheet.gallery(.years)
            case "sober-chips-small": Sheet.gallery(.small)
            default: nil
            }
        }
        .task {
            guard NoopSoberDemo.state != nil else { return }
            await NoopSoberDemo.openUrge(navigation: navigation, repo: repo)
            guard NoopSoberDemo.state == "slip" else { return }
            await store.reload(repo)
            if let counter = shown { sheet = .slip(counter) }
        }
    }

    // MARK: Header

    @ViewBuilder private func header(_ front: Front?) -> some View {
        Group {
            if tabRootPage || navigation.isTabRoot {
                HStack { NoopBackTitle("Sober", named: true); Spacer() }
                    .padding(.top, 2).padding(.bottom, NoopSpace.s)
            } else {
                NoopBackHeader(label: "Today", title: "Sober") { navigation.back(or: .today) }
            }
        }
        .frame(minHeight: NoopCloseButton.side + 16, alignment: .top)
        // With no counter there is nothing to change but the lock, once it is on.
        .overlay(alignment: .topTrailing) { if front != nil || (lock.shownOn && !lock.hides) { more(front) } }
    }

    private func more(_ front: Front?) -> some View {
        Menu {
            switch front {
            case .counter(let counter)?: items(counter)
            case .goal(let goal)?: items(goal)
            case nil: lockItem
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                .frame(width: NoopCloseButton.side, height: NoopCloseButton.side)
                .modifier(NoopHeaderGlass(shape: Circle()))
                .noopHitTarget()
        }
        .accessibilityLabel("More")
    }

    private var lockItem: some View { Button("Lock", systemImage: "lock") { sheet = .lock } }

    @ViewBuilder private func items(_ counter: DetoxLog.State) -> some View {
        ForEach(NoopSoberPlanSheet.Part.allCases) { part in
            Button(part.title.noopLocalized, systemImage: part.symbol) { sheet = .plan(counter, part) }
        }
        Button("Change quit date or cost", systemImage: "calendar") { sheet = .edit(counter) }
        // A habit Aura has a pack for by its key needs no choosing.
        if SoberPack.of(counter.target) == .general {
            Button("Which habit is it?", systemImage: "square.grid.2x2.fill") { sheet = .pack(counter) }
        }
        Toggle("Morning and evening questions", isOn: Binding(get: { asks(young: young(counter, now: Int(Date().timeIntervalSince1970))) }, set: { daily = $0 }))
        Button("Notifications", systemImage: "bell") { sheet = .notices(atStart: false) }
        lockItem
        Divider()
        Button("Add a counter", systemImage: "plus") { sheet = .start(nil) }
    }

    @ViewBuilder private func items(_ goal: SoberGoal.State) -> some View {
        Button("Change the goal", systemImage: "slider.horizontal.3") { sheet = .goal(goal) }
        Button("Quit fully instead", systemImage: "leaf") { quit(goal) }
        Button("Notifications", systemImage: "bell") { sheet = .notices(atStart: false) }
        lockItem
        Divider()
        Button("Add a counter", systemImage: "plus") { sheet = .start(nil) }
    }

    // MARK: Home

    /// From a year on the page is quiet: nothing left to set up is asked for, and no daily questions.
    private func young(_ counter: DetoxLog.State, now: Int) -> Bool { SoberMath.years(since: counter.since, now: now) == 0 }
    private func asks(young: Bool) -> Bool { daily ?? young }

    private func home(_ front: Front) -> some View {
        NoopSectionClock(.periodic(from: .now, by: 60)) { context in
            let now = Int(context.date.timeIntervalSince1970)
            VStack(spacing: NoopSpace.cardGap) {
                dials(front, now: now)
                    .padding(.bottom, NoopSpace.xs)
                if NoopSoberDemo.state.map({ $0 == "returned" }) ?? notices.returned {
                    NoopSoberLineCard(label: "Today", text: String(localized: "Good to see you."))
                }
                switch front {
                case .counter(let counter): cards(counter, at: context.date)
                case .goal(let goal):
                    NoopSoberGoalCards(goal: goal, today: NoopCycleDay.day(for: context.date), tint: goal.target.tint)
                    lookBack(front)
                }
                quietFoot(now: now).padding(.top, NoopSpace.sectionGap - NoopSpace.cardGap)
                NoopSoberPrivacyFoot(pack: pack(front))
                    .padding(.top, NoopSpace.sectionGap - NoopSpace.cardGap)
            }
        }
    }

    @ViewBuilder private func cards(_ counter: DetoxLog.State, at date: Date) -> some View {
        let now = Int(date.timeIntervalSince1970), plan = self.plan(.counter(counter)), pack = self.pack(.counter(counter))
        let young = self.young(counter, now: now), minute = self.minute(counter, plan, pack, young: young, at: date)
        if counter.waits(now: now) == nil, minute.card != .next {
            NoopSoberNowCard(moment: minute, pack: pack, plan: plan, tint: counter.target.tint,
                             setHours: { sheet = .plan(counter, .hours) },
                             promise: { answer in Task { await repo.saveSoberDay(NoopCycleDay.day(), promise: answer) } },
                             evening: { felt, line in Task { await repo.saveSoberDay(NoopCycleDay.day(), felt: felt, line: line) } })
        } else {
            next(counter, now: now)
        }
        // The notice of the day after a slip opened the page: its words, unless the morning's card says them.
        if notices.tapped == .after, minute.slippedYesterday, minute.card != .morning {
            NoopSoberLineCard(label: "Today", text: pack.dayAfter)
        }
        if NoopSoberDemo.state.map({ $0 == "paused" }) ?? notices.paused, hard(counter, guesses: false, at: date) != nil {
            NoopSoberPausedCard(tint: counter.target.tint) { Task { await SoberReminders.turn(.hard, true, repo: repo) } }
        }
        // The evening's answer gets one line back, for the rest of the evening.
        if minute.card == .next, minute.today?.felt != nil, clock(date) >= 20 * 60 {
            NoopSoberLineCard(label: plan.plan == nil ? "This evening" : "For tomorrow", text: plan.plan ?? String(localized: "Thank you. Sleep well."))
        }
        let day = counter.days(now: now)
        if counter.waits(now: now) == nil, asks(young: young), day < pack.firstDays.count {
            NoopSoberLineCard(label: String(localized: "Day \(day + 1)"), text: pack.firstDays[day])
        }
        ask(counter, plan)
        if let reason = plan.reason { reasonCard(reason, counter) }
        since(counter, now: now)
        if counter.waits(now: now) == nil {
            chips(counter, now: now).padding(.top, NoopSpace.sectionGap - NoopSpace.cardGap)
        }
        lookBack(.counter(counter))
        if young { quietRows(counter).padding(.top, NoopSpace.sectionGap - NoopSpace.cardGap) }
    }

    /// The minute of the day; a picture has its own.
    private func clock(_ date: Date) -> Int {
        if let held = NoopSoberDemo.minute { return held }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    private func hard(_ counter: DetoxLog.State, guesses: Bool, at date: Date) -> SoberHard? {
        SoberHard.of(learned: store.shown.hours[counter.id]?.window(weekend: Calendar.current.isDateInWeekend(date)), plan: store.shown.plans[counter.id],
                     pack: pack(.counter(counter)), guesses: guesses)
    }

    /// What the clock card needs: which card it is, today's answers, the hard hours, last night, and whether there was a slip.
    private func minute(_ counter: DetoxLog.State, _ plan: SoberPlan, _ pack: SoberPack, young: Bool, at date: Date) -> NoopSoberMinute {
        let today = NoopCycleDay.day(for: date), yesterday = NoopCycleDay.day(for: date.addingTimeInterval(-86_400))
        let hard = self.hard(counter, guesses: young, at: date), answers = store.shown.days[today]
        let slips = (store.shown.moments[counter.id] ?? []).suffix(20).filter(\.isSlip).map { NoopCycleDay.day(for: Date(timeIntervalSince1970: TimeInterval($0.at))) }
        // A notice opens its own card, whatever the clock says by now.
        let card: SoberNow = switch notices.tapped {
        case .morning? where answers?.promise == nil: .morning
        case .hard? where hard != nil: .hard
        case .evening? where answers?.felt == nil: .evening
        default: SoberNow.card(minute: clock(date), today: answers, hard: hard, asks: asks(young: young))
        }
        return NoopSoberMinute(card: card, hard: hard, today: answers,
                               slippedToday: slips.contains(today), slippedYesterday: slips.contains(yesterday),
                               asleep: NoopSoberDemo.state != nil ? 434 : repo.days.last { $0.day == today }?.totalSleepMin.flatMap { $0 > 0 ? Int($0.rounded()) : nil })
    }

    /// Asked once of a counter from before the packs: which drug it is about, or whether vaping gets its own count.
    @ViewBuilder private func ask(_ counter: DetoxLog.State, _ plan: SoberPlan) -> some View {
        if counter.target == .kind(.drugs), plan.drug == nil {
            NoopSoberAskCard(text: "Which kind is it? It decides what Aura tells you to look out for.") {
                NoopSoberDrugs(picked: Binding(get: { nil }, set: { kind in
                    NoopHaptics.play(.save)
                    var next = plan
                    next.drug = kind?.rawValue
                    Task { await repo.saveSoberPlan(next, counter: counter.row) }
                }))
            }
        } else if counter.target.optionalItem == "vape", counter.setup.only == nil, plan.vapeAsked != true,
                  !SoberPack.isTaken(.own("Vaping"), by: taken) {
            NoopSoberAskCard(text: "A vape in your log resets this count too. Should vaping have its own?") {
                NoopActionButton(title: "Give vaping its own", variant: .secondary) { sheet = .start(.vaping) }
                NoopActionButton(title: "Keep them together", variant: .plain) {
                    NoopHaptics.play(.save)
                    var next = plan
                    next.vapeAsked = true
                    Task { await repo.saveSoberPlan(next, counter: counter.row) }
                }
            }
        }
    }

    /// The most useful thing the last weeks say; a tap opens the rest.
    @ViewBuilder private func lookBack(_ front: Front) -> some View {
        let moments = store.shown.moments[front.id] ?? []
        if SoberLookBack.isOffered(moments) {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                HStack {
                    NoopSectionLabel("Looking back", color: NoopHTMLColor.copy)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                fact(NoopSoberLookBackText.headline(moments, store.shown.hours[front.id]), symbol: "clock.fill", tint: front.target.tint)
            }
            .noopSoberCard()
            .noopPressableCard { sheet = .back(front) }
            .accessibilityHint("Opens your urges by day and hour")
        }
    }

    /// The dial with nothing around it, one a page, the name and the day it began under it.
    private func dials(_ front: Front, now: Int) -> some View {
        VStack(spacing: NoopSpace.s) {
            if fronts.count == 1 {
                face(front, now: now)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { dial.frame = $0 }
                    .frame(maxWidth: .infinity)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(fronts) { f in
                            face(f, now: now).containerRelativeFrame(.horizontal)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                // A spinning dial glows past its row.
                .scrollClipDisabled()
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $front)
                .frame(height: NoopSoberDial.size)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { dial.frame = $0 }
                .sensoryFeedback(.selection, trigger: self.front) { old, new in old != nil && new != nil }
                HStack(spacing: NoopSpace.xs) {
                    ForEach(fronts) { f in
                        Circle().fill(f.id == front.id ? f.target.tint : Color.white.opacity(0.28)).frame(width: 7, height: 7)
                    }
                }
                .accessibilityHidden(true)
            }
            switch front {
            case .counter(let counter): under(counter, now: now)
            case .goal(let goal): under(goal)
            }
        }
    }

    @ViewBuilder private func face(_ front: Front, now: Int) -> some View {
        switch front {
        case .counter(let c): NoopSoberDial(counter: c, now: now)
        case .goal(let g): NoopSoberWeekDial(goal: g, today: NoopCycleDay.day(for: Date(timeIntervalSince1970: TimeInterval(now))), tint: g.target.tint)
        }
    }

    private func under(_ goal: SoberGoal.State) -> some View {
        VStack(spacing: 2) {
            Label(goal.target.title.noopLocalized, systemImage: goal.target.symbol)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                .multilineTextAlignment(.center)
            Text(String(localized: "Cutting down since \(NoopSoberText.since(goal.started))"))
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                .multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func under(_ counter: DetoxLog.State, now: Int) -> some View {
        VStack(spacing: 2) {
            Label(counter.target.title.noopLocalized, systemImage: counter.target.symbol)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                .multilineTextAlignment(.center)
            Text(counter.waits(now: now) == nil ? String(localized: "Since \(NoopSoberText.since(counter.since))")
                 : String(localized: "Starts \(NoopSoberText.since(counter.started))"))
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
        }
        .accessibilityElement(children: .combine)
        if counter.waits(now: now) == nil {
            Button { sheet = .slip(counter) } label: {
                Text("I slipped")
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                    .noopHitTarget()
            }
            .buttonStyle(NoopHTMLPressStyle())
        }
    }

    /// What now: the chip on the day it is reached, else the well the next one goes in.
    @ViewBuilder private func next(_ counter: DetoxLog.State, now: Int) -> some View {
        let last = counter.slippedToday(now: now) ? nil : SoberMath.reached(since: counter.since, now: now).last
        let reached = last.flatMap { now - SoberMath.date(of: $0, since: counter.since) < SoberMath.day ? $0 : nil }
        let ahead = SoberMath.next(since: counter.since, now: now)
        HStack(spacing: NoopSpace.m) {
            ZStack {
                NoopChipWell(size: 60)
                if let reached {
                    NoopChipStill(chip: SoberChip(days: reached), size: 56)
                } else {
                    Text(verbatim: NoopChipText.figure(SoberChip(days: ahead)))
                        .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopQuietInk())
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                NoopSectionLabel(reached == nil ? "Next chip" : "New chip", color: NoopHTMLColor.copy)
                Text(verbatim: reached.map { String(localized: "\(NoopSoberText.milestone($0)) free") } ?? NoopSoberText.milestone(ahead))
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(2).minimumScaleFactor(0.8)
                Text(verbatim: reached == nil ? due(ahead, counter, now: now) : String(localized: "Every one of these days counts."))
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .noopSoberCard()
        .accessibilityElement(children: .combine)
    }

    /// The newest two chips and the empty well of the next; the label opens the whole case.
    private func chips(_ counter: DetoxLog.State, now: Int) -> some View {
        let plan = store.shown.plans[counter.id]
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            Button { sheet = .chips(counter) } label: {
                HStack {
                    NoopSectionLabel("Your chips", color: NoopHTMLColor.copy)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                .noopHitTarget()
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityHint("Opens the case")
            .padding(.horizontal, NoopSpace.xxs)
            NoopChipCase(counter: counter, plan: plan, now: now, latest: 2, out: lift) { lift = $0 }
            if alreadyYours {
                Text("These were yours already: Aura counted the days before it had chips.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, NoopSpace.xxs)
            }
        }
    }

    /// "In 7 days · 29 Dec 2026": whole days, rounded up, so the day it names is the day it says.
    private func due(_ milestone: Int, _ counter: DetoxLog.State, now: Int) -> String {
        let at = SoberMath.date(of: milestone, since: counter.since)
        let left = max(60, at - now)
        let wait = left < SoberMath.day ? left : (left + SoberMath.day - 1) / SoberMath.day * SoberMath.day
        return String(localized: "In \(NoopSoberText.free(seconds: wait))") + " · " + NoopSoberText.since(at)
    }

    private func reasonCard(_ reason: String, _ counter: DetoxLog.State) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel("Your reason", color: NoopHTMLColor.copy)
            Text(verbatim: reason)
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).tracking(-0.3)
                .foregroundStyle(NoopHTMLColor.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .noopSoberCard()
        .noopPressableCard { sheet = .plan(counter, .reason) }
        .accessibilityHint("Changes your reason")
    }

    /// One line for the body, one for the money; a tap opens everything since the quit.
    @ViewBuilder private func since(_ counter: DetoxLog.State, now: Int) -> some View {
        if counter.waits(now: now) == nil {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                HStack {
                    NoopSectionLabel("Since you quit", color: NoopHTMLColor.copy)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                if let comparison {
                    fact(comparison.ready ? NoopSoberBodyCard.headline(counter, comparison) : waiting(comparison), symbol: "heart.fill", tint: counter.target.tint)
                }
                if let saved = NoopSoberText.saved(counter, now: now) {
                    fact(saved, symbol: "banknote.fill", tint: counter.target.tint)
                }
                if let treat = NoopSoberText.treat(counter, store.shown.plans[counter.id], now: now) {
                    fact(treat, symbol: "gift.fill", tint: counter.target.tint)
                }
            }
            .noopSoberCard()
            .noopPressableCard { sheet = .details(counter) }
            .accessibilityHint("Opens everything since you quit")
        }
    }

    private func fact(_ text: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint).frame(width: 22)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                .monospacedDigit().multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func waiting(_ c: DetoxLog.Comparison) -> String {
        c.beforeNights < DetoxLog.minNights
            ? String(localized: "Aura has too few nights from before you quit to compare with.")
            : String(localized: "\(max(1, DetoxLog.minNights - c.duringNights)) more nights and Aura can compare them with the month before you quit.")
    }

    /// What is still to write down or set, one row each. A row goes once it is filled; the menu keeps them all.
    @ViewBuilder private func quietRows(_ counter: DetoxLog.State) -> some View {
        let plan = store.shown.plans[counter.id] ?? SoberPlan()
        // A treat is paid from the money kept, so it waits for the cost. Learned hours need no setting.
        let parts = NoopSoberPlanSheet.Part.allCases.filter {
            !$0.filled(plan) && ($0 != .treat || counter.setup.moneyPerDay != nil) && ($0 != .hours || store.shown.hours[counter.id]?.all == nil)
        }
        let priced = counter.setup.moneyPerDay != nil || counter.setup.minutesPerDay != nil
        if !parts.isEmpty || !priced {
            VStack(spacing: 0) {
                ForEach(parts) { part in
                    quietRow(part.title, detail: part.detail, symbol: part.symbol, counter) { sheet = .plan(counter, part) }
                    if part != parts.last || !priced { Divider().overlay(NoopHTMLColor.border) }
                }
                if !priced {
                    quietRow("What it cost you a day", detail: "Aura counts what you save.", symbol: "banknote.fill", counter) { sheet = .edit(counter) }
                }
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .modifier(NoopStackSurface())
        }
    }

    private func quietRow(_ title: String, detail: String, symbol: String, _ counter: DetoxLog.State, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            NoopDiscRow(symbol: symbol, tint: counter.target.tint, title: title, detail: detail) {
                Image(systemName: "plus").font(.system(size: 15, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    // MARK: The urge button

    private var urgeButton: some View {
        NoopActionButton(title: "I have an urge", systemImage: "wind") {
            NoopHaptics.play(.tick)
            navigation.openSoberUrge(shownFront?.id, repo: repo)
        }
        .noopPageAccent(NoopAccent(fill: NoopHTMLColor.ink, ink: NoopHTMLColor.canvas))
        .frame(maxWidth: 480)
        .padding(.horizontal, NoopSpace.gutter)
        .padding(.top, NoopSpace.xs)
        // Clear of the floating tab bar (its cover, less the 24 pt run-in over it), or of the home indicator.
        .padding(.bottom, tabBarCover > 0 ? tabBarCover - 24 + NoopSpace.xs : NoopSpace.xxl)
        .confirmationDialog("Delete this goal?", isPresented: Binding(get: { deletingGoal != nil }, set: { if !$0 { deletingGoal = nil } }),
                            titleVisibility: .visible, presenting: deletingGoal) { goal in
            Button("Delete goal", role: .destructive) { Task { await repo.deleteSoberGoal(goal) } }
        } message: { _ in
            Text("Its plans, urges and what you wrote go with it. What you logged stays on your Timeline. This cannot be undone.")
        }
    }

    // MARK: Sheets

    @ViewBuilder private func sheetPage(_ sheet: Sheet) -> some View {
        switch sheet {
        case .start(let picked):
            ScrollViewReader { proxy in
                let show = { noopWithAnimation(NoopMotion.glide) { proxy.scrollTo(NoopPageLayout.anchor(NoopSoberStart.below), anchor: .center) } }
                ScrollView {
                    NoopSoberStart(taken: taken, picked: picked, before: before, bringBack: { bringBack($0) }, show: show) { chosen in
                        self.sheet = nil
                        start(chosen)
                    }
                    .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.xl)
                }
                // Opened with a habit already picked, it opens on what that one asks.
                .onAppear { if picked != nil { DispatchQueue.main.async { show() } } }
            }
            .noopPageSheetHeader("Add a counter")
            .noopSheet()
        case .details(let counter):
            NoopSoberDetailsSheet(counter: counter, comparison: comparison, plan: store.shown.plans[counter.id], now: Int(Date().timeIntervalSince1970)).noopSheet()
        case .slip(let counter):
            ScrollView {
                NoopSoberSlip(counter: counter, now: Int(Date().timeIntervalSince1970)) { kept, at, trigger in
                    self.sheet = nil
                    Task { await repo.saveSoberSlip(counter, kept: kept, at: at, trigger: trigger) }
                }
                .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.l)
            }
            .scrollBounceBehavior(.basedOnSize)
            .noopPageSheetHeader("I slipped")
            .noopSheet()
        case .edit(let counter):
            NoopSoberEditSheet(counter: counter) { setup, quit in
                self.sheet = nil
                NoopHaptics.play(.save)
                Task { await repo.updateDetox(counter.row, setup: setup, day: NoopCycleDay.day(for: quit), start: quit) }
            } end: {
                leave(counter)
            }
            .noopFloatingSheet(height: counter.target.alsoCounts == nil ? 530 : 590)
        case .plan(let counter, .hours):
            let now = Date()
            NoopSoberHoursSheet(hard: hard(counter, guesses: young(counter, now: Int(now.timeIntervalSince1970)), at: now),
                                urges: store.shown.moments[counter.id]?.count ?? 0, plan: plan(.counter(counter)), tint: counter.target.tint) { save($0, counter) }
                .noopFloatingSheet(height: 470)
        case .plan(let counter, .treat):
            NoopSoberTreatSheet(plan: plan(.counter(counter)), tint: counter.target.tint) { save($0, counter) }
                .noopFloatingSheet(height: 360)
        case .plan(let counter, let part):
            NoopSoberPlanSheet(part: part, plan: store.shown.plans[counter.id] ?? SoberPlan(), tint: counter.target.tint) { save($0, counter) }
            .noopFloatingSheet(height: part == .person ? 420 : part == .reason ? 410 : 340)
        case .chips(let counter):
            NoopChipCaseSheet(counter: counter, plan: store.shown.plans[counter.id], now: Int(Date().timeIntervalSince1970)).noopSheet()
        case .back(let front):
            NoopSoberLookBackSheet(title: front.target.title.noopLocalized, tint: front.target.tint, started: front.started,
                                   moments: store.shown.moments[front.id] ?? [], learned: store.shown.hours[front.id],
                                   counter: front.running, comparison: front.running == nil ? nil : comparison).noopSheet()
        case .pack(let counter):
            NoopSoberPackSheet(picked: pack(.counter(counter)), tint: counter.target.tint) { picked in
                var next = plan(.counter(counter))
                next.pack = picked == .general ? nil : picked.rawValue
                save(next, counter)
            }
        case .goal(let goal):
            NoopSoberGoalSheet(goal: goal, pack: pack(.goal(goal)), end: { go(.deleteGoal(goal)) }) { setup in
                self.sheet = nil
                var row = goal.row
                let stored = setup.stored
                (row.amount, row.unit) = (stored.amount, stored.unit)
                row.editedAt = Int(Date().timeIntervalSince1970)
                let changed = row
                Task { await repo.saveSoberRow(changed) }
            }
        case .quit(let goal, let earlier):
            NoopSoberQuitSheet(tint: goal.target.tint) {
                // The goal ends once the counter is back, not before: this can still be closed.
                self.sheet = .ended(.ask(earlier))
            } fresh: {
                self.sheet = nil
                quitNow(goal)
            }
            .noopFloatingSheet(height: 250)
        case .leave(let counter, let ending):
            NoopSoberLeaveSheet(counter: counter, plan: store.shown.plans[counter.id], now: Int(Date().timeIntervalSince1970), ending: ending) { choice in
                switch choice {
                case .urge: go(.urge(counter.id))
                case .slip: self.sheet = .slip(counter)
                case .rest:
                    self.sheet = nil
                    Task { await repo.restDetox(counter.id, true) }
                    NoopToastCenter.shared.show(String(localized: "On a break. Its days keep counting."), symbol: "moon.zzz.fill", tint: counter.target.tint)
                case .end:
                    self.sheet = nil
                    Task { await repo.stopDetox(counter.row) }
                }
            } keep: {
                self.sheet = nil
            }
        case .ended(let step):
            NoopSoberEndedSheet(step: step, plans: store.shown.plans, isTaken: { SoberPack.isTaken($0.target, pack: pack(.counter($0)), by: taken) }, bringBack: { counter in
                self.sheet = nil
                Task {
                    if await repo.bringBackDetox(counter.id) { await endGoals(for: counter) }
                    await store.reload(repo)
                    front = counter.id
                }
            }, slipped: { counter, kept, at, trigger in
                self.sheet = nil
                Task {
                    guard await repo.bringBackDetox(counter.id) else { return }
                    await endGoals(for: counter)
                    await repo.saveSoberSlip(counter, kept: kept, at: at, trigger: trigger, ended: counter.row)
                    await store.reload(repo)
                    front = counter.id
                }
            }, delete: { counter in
                self.sheet = nil
                Task { await repo.deleteDetox(counter.row) }
            })
        case .notices(let atStart):
            NoopSoberNoticesSheet(atStart: atStart) { self.sheet = nil }
        case .lock:
            NoopSoberLockSheet()
        case .gallery(let part):
            NoopChipGallery(part: part).noopSheet()
        }
    }

    // MARK: Changes

    /// The rows at the foot of the page, with a counter running or none.
    private func quietFoot(now: Int) -> some View {
        NoopSoberQuietRows(resting: store.shown.resting, ended: store.shown.ended.count, now: now) { counter in
            Task {
                await repo.restDetox(counter.id, false)
                await store.reload(repo)
                front = counter.id
            }
        } openEnded: {
            sheet = .ended(.list)
        }
    }

    /// Ending a counter: one plain question for one made by mistake just now, else the page that asks what is going on.
    private func leave(_ counter: DetoxLog.State) {
        if DetoxLog.isJustMade(counter, plan: store.shown.plans[counter.id], moments: store.shown.moments[counter.id] ?? [], now: Int(Date().timeIntervalSince1970)) {
            go(.remove(counter))
        } else {
            sheet = .leave(counter, ending: false)
        }
    }

    /// From the start question: a counter on a break goes on at once, an ended one is asked about first.
    private func bringBack(_ target: DetoxLog.Target) {
        if let counter = store.shown.resting.first(where: { $0.target == target }) {
            sheet = nil
            Task {
                await repo.restDetox(counter.id, false)
                await store.reload(repo)
                front = counter.id
            }
        } else if let row = store.shown.ended.first(where: { $0.note == target.key }) {
            sheet = .ended(.ask(row.id))
        }
    }

    /// Saves what a plan sheet changed. Right after a start the reason is followed by the hard hours, the second and last
    /// optional thing.
    private func save(_ plan: SoberPlan, _ counter: DetoxLog.State) {
        let goesOn = settingUp == counter.id && plan.hour == nil
        settingUp = nil
        goingOn = goesOn
        sheet = nil
        Task {
            await repo.saveSoberPlan(plan, counter: counter.row)
            guard goesOn else { return }
            // The next sheet starts from what this one saved.
            await store.reload(repo)
            goingOn = false
            if sheet == nil { sheet = .plan(counter, .hours) }
        }
    }

    /// What Aura may tell the wearer, once, at the end of the first start.
    private func offerNotices() {
        guard offers, !goingOn, sheet == nil, lift == nil, !lock.hides else { return }
        offers = false
        SoberReminders.isOffered = true
        sheet = .notices(atStart: true)
    }

    /// The page was left: what a notice opened, and the greeting, are over.
    private func forgetNotice() {
        if notices.tapped != nil { notices.tapped = nil }
        if notices.returned { notices.returned = false }
    }

    /// Starts the counter or goal, brings it in front, puts Sober on Today, and asks a counter for a reason.
    private func start(_ chosen: NoopSoberStarting) {
        Task {
            let day = NoopCycleDay.day(for: chosen.quit)
            if let setup = chosen.goal {
                let row = SoberGoal.goalRow(chosen.target, setup: setup, start: chosen.quit, day: day)
                await repo.saveSoberRow(row)
                NoopSoberTodayCard.placeOnce()
                await store.reload(repo)
                front = row.id
                offers = !SoberReminders.isOffered
                offerNotices()
                return
            }
            // Once a habit has a counter of its own, a broader one stops counting it from here.
            for wide in counters where wide.setup.only == nil && wide.target.optionalItem.map({ chosen.target.items.contains($0) }) == true {
                var setup = wide.setup
                setup.only = Int(Date().timeIntervalSince1970)
                let since = Date(timeIntervalSince1970: TimeInterval(wide.started))
                await repo.updateDetox(wide.row, setup: setup, day: wide.row.day, start: since)
            }
            guard let row = await repo.startDetox(chosen.target, setup: chosen.setup, day: day, start: chosen.quit) else { return }
            if !chosen.plan.isEmpty { await repo.saveSoberPlan(chosen.plan, counter: row) }
            NoopSoberTodayCard.placeOnce()
            await store.reload(repo)
            front = row.id
            settingUp = row.id
            offers = !SoberReminders.isOffered
            if let counter = counters.first(where: { $0.id == row.id }) { sheet = .plan(counter, .reason) }
        }
    }

    /// From cutting down to none. A counter ended before for the same habit is offered back first.
    private func quit(_ goal: SoberGoal.State) {
        if let id = earlier(goal) { sheet = .quit(goal, earlier: id) } else { quitNow(goal) }
    }

    /// The last ended counter for the goal's habit.
    private func earlier(_ goal: SoberGoal.State) -> String? {
        store.shown.ended.first { row in DetoxLog.Target(key: row.note ?? "").map { isSame(goal, $0, id: row.id) } ?? false }?.id
    }

    private func isSame(_ goal: SoberGoal.State, _ target: DetoxLog.Target, id: String) -> Bool {
        SoberPack.isTaken(goal.target, pack: pack(.goal(goal)), by: [(target, SoberPack.of(target, plan: store.shown.plans[id]))])
    }

    /// A counter brought back takes the place of the goal for its habit.
    private func endGoals(for counter: DetoxLog.State) async {
        for goal in store.shown.goals where isSame(goal, counter.target, id: counter.id) { await repo.stopSoberGoal(goal) }
    }

    /// A counter from now, and the goal ends.
    private func quitNow(_ goal: SoberGoal.State) {
        NoopHaptics.play(.save)
        Task {
            await repo.stopSoberGoal(goal)
            start(.init(target: goal.target, quit: Date(), setup: .init(only: goal.target.optionalItem == nil ? nil : 0), plan: plan(.goal(goal))))
        }
    }

    /// The counter a door asked for, else the one already in front, else the first.
    private func bringForward() {
        // A door that names a counter waits until Sober is open.
        guard !lock.hides else { return }
        let leaving = navigation.soberLeaving
        if let asked = navigation.soberCounter, let ended = store.shown.ended.first(where: { $0.id == asked }) {
            sheet = .ended(.open(ended.id))
        } else if let asked = navigation.soberCounter, let counter = store.shown.resting.first(where: { $0.id == asked }) {
            if leaving { leave(counter) }
        } else if let asked = navigation.soberCounter, let found = fronts.first(where: { $0.id == asked || $0.target.key == asked }) {
            front = found.id
            if leaving, let counter = found.running { leave(counter) }
        } else if !fronts.contains(where: { $0.id == front }) {
            front = fronts.first?.id
        }
        // The week's notice opens what looks back on it.
        if store.loaded, notices.tapped == .weekly {
            notices.tapped = nil
            if let week = fronts.first(where: { SoberLookBack.isOffered(store.shown.moments[$0.id] ?? []) }) {
                front = week.id
                sheet = .back(week)
            } else if let goal = store.shown.goals.first {
                front = goal.id
            }
        }
        // Asked for once: a stopped counter has no page, so the ask does not wait for it.
        if store.loaded, navigation.soberCounter != nil {
            navigation.soberCounter = nil
            navigation.soberLeaving = false
        }
    }

    /// Gives the chip that is due, if the wearer sees it now (`SoberChips.due` holds the rules). Marked as it plays.
    private func giveChip() {
        guard store.loaded, store.sample == nil, lift == nil, !lock.hides, UIApplication.shared.applicationState == .active else { return }
        let marks = NoopChipMarks(), now = Int(Date().timeIntervalSince1970)
        let due = marks.due(store.shown, now: now)
        alreadyYours = marks.alreadyYours
        let chips = due.compactMap { d -> NoopChipShown? in
            guard let c = counters.first(where: { $0.id == d.id }), let earned = c.chips(now: now, given: marks.given(c, now: now)).first(where: { $0.chip == d.chip }) else { return nil }
            return NoopChipShown(earned, counter: c, plan: store.shown.plans[c.id])
        }
        guard let first = chips.first else { return }
        marks.give(due, now: now)
        // Its notice is not needed any more.
        Task { await SoberReminders.plan(repo: repo) }
        front = due[0].id
        lift = NoopChipLift(chip: first, second: chips.count > 1 ? chips[1] : nil, way: .given, from: dial.frame)
    }
}

/// Asks for Face ID once the page is in front and locked, and says when it opened.
private struct NoopSoberAsking: ViewModifier {
    let asks: Bool
    let hides: Bool
    let opened: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: asks, initial: true) { _, asks in if asks { SoberLock.shared.arrive() } }
            .onChange(of: hides) { _, hides in if !hides { opened() } }
    }
}

/// Reads the counters for a page or card in front, and again when a counter, a slip or a food changes.
struct NoopSoberReads: ViewModifier {
    @Environment(Repository.self) private var repo
    @Environment(\.noopVisits) private var visits
    @State private var changes = 0

    func body(content: Content) -> some View {
        content
            .noopFrontTask(id: [visits, changes]) { await SoberStore.shared.reload(repo) }
            .onReceive(NotificationCenter.default.publisher(for: FoodLog.didChange)) { _ in changes += 1 }
            .onReceive(NotificationCenter.default.publisher(for: .noopDetoxChanged)) { _ in changes += 1 }
    }
}
#endif
