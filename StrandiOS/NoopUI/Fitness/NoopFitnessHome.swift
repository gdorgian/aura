#if os(iOS)
import SwiftUI
import StrandFitness
import StrandTraining
import WhoopStore

// MARK: - Fitness home

/// The Fitness tab: this week, today's activity, routines, training load, cardio and strength.
struct NoopFitnessHome: View {
    var navigation: NoopNavigation
    let fitness: NoopFitnessModel
    let layout: NoopFitnessSettings
    @Environment(Repository.self) private var repo
    @Environment(AppModel.self) private var model
    @Environment(ProfileStore.self) private var profile
    @Environment(NoopLiftFlowModel.self) private var importFlow
    @State private var selectedDay = Calendar.current.startOfDay(for: Date())
    @State private var choosingTally = false
    /// The day still open: after midnight and before the next sleep, still yesterday (`NoopCycleDay`).
    private var cycleToday: Date { NoopCycleDay.date(NoopCycleDay.today(repo)) ?? Calendar.current.startOfDay(for: Date()) }
    /// The page is arranged with the shared editor; cardio and strength stay live while editing so
    /// their cards can be hidden or shown in place.
    @State private var pageLayout = NoopPageLayout(page: "fitness", catalog: NoopFitnessHome.pageSections)
    static let pageSections: [NoopPageSection] = NoopFitnessSettings.Section.allCases.map {
        NoopPageSection(id: $0.rawValue, title: $0.title, detail: sectionDetail($0), topic: $0.topic,
                        onByDefault: $0.onByDefault, liveWhileEditing: !$0.cards.isEmpty)
    } + [NoopMuscleLoadCard.section]
    @State private var pageEditing = NoopPageEditing()
    /// Cards hidden when editing began, put back if the edit is cancelled.
    @State private var hiddenAtStart: Set<NoopFitnessSettings.Card> = []
    @State private var savesAtStart = 0
    private var editing: Bool { pageEditing.active }
    @State private var planning = false
    @State private var allRoutines = false
    @State private var importing = false
    @State private var editingRotation = false
    @State private var showingBalance = false
    @State private var routesAndApps = false
    @AppStorage(NoopFitnessRotationStore.key) private var rotationRaw = ""
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    @Environment(LiftSessionController.self) private var liftLive
    @State private var rotationRefusal: NoopRunningSession?
    /// Detected activities waiting for an answer, and the one being answered.
    @State private var reviewing: WorkoutRow?
    @State private var askingSoreness = false
    @State private var sorenessHidden = false
    /// How tall the day's cards stand before the fold on a split window, so the sections start under them.
    @State private var dayCardsHeight: CGFloat = 0
    @Environment(\.noopWindow) private var window

    /// Routes and apps, body measurements and the calendar: in the header row, or in the closed Duo's status column.
    /// Editing the page is "Edit page" at its foot (6 Nov 2026). Routes and apps joined the header: it was hidden at
    /// the foot of Settings › Fitness.
    @ViewBuilder private var headerActions: some View {
        NoopHeaderButton(label: "Routes and apps") { routesAndApps = true } glyph: {
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                .font(.system(size: NoopHeaderButton<Image>.icon, weight: .medium))
        }
        NoopHeaderButton(label: "Body measurements and photos") { navigation.push(.fitnessBody) } glyph: {
            Image(systemName: "ruler").font(.system(size: NoopHeaderButton<Image>.icon, weight: .medium))
        }
        NoopHeaderButton(label: "Calendar", action: openCalendar) {
            Image(systemName: "calendar").font(.system(size: NoopHeaderButton<Image>.icon, weight: .medium))
        }
    }

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        NoopScreen(topInset: 58, columns: true) {
            VStack(alignment: .leading, spacing: 0) {
                NoopScreenHeader("Fitness", eyebrow: Self.dayTitle(selectedDay), tabRoot: true,
                                 eyebrowAction: ("Opens the calendar", openCalendar)) {
                    // On the closed iPhone Duo they stand in the status column instead (`noopColumnActions`).
                    NoopHeaderActions(spacing: 8) { _ in headerActions }
                }
                if let s = fitness.snapshot {
                    if theme.recipe?.header == .sentence, weekOffset == 0 { NoopKitPageSay(say: say(week(s))) }
                    content(s)
                        .sheet(isPresented: $planning) { NoopFitnessPlanSheet(routines: s.routines).environment(layout).noopSheet() }
                } else {
                    skeleton
                }
            }
            .noopKitTop()
            .noopGlowPage(theme, .move)
        }
        .noopColumnActions { _ in headerActions }
        .noopEditBar($pageEditing, layout: pageLayout)
        .onAppear {
            // Open on the day still open, not the calendar's.
            if selectedDay == Calendar.current.startOfDay(for: Date()) { selectedDay = cycleToday }
            // Carry an order arranged with the old editor into the shared one, once.
            if UserDefaults.standard.string(forKey: "noop.layout.fitness") == nil,
               layout.sections != NoopFitnessSettings.Section.allCases {
                pageLayout.save(layout.sections.map(\.rawValue))
            }
        }
        .onChange(of: pageLayout.order) { _, order in
            // The order a theme starts the page in is not the wearer's; carried over, it would be saved as theirs.
            layout.sections = NoopPageLayout.savedOrder("fitness") == nil ? NoopFitnessSettings.Section.allCases
                : order.compactMap(NoopFitnessSettings.Section.init(rawValue:))
        }
        .onChange(of: pageEditing.active) { _, active in
            // Remembered however editing starts (now only "Edit page" at the foot), so Cancel puts the
            // hidden cards back as they were.
            if active {
                hiddenAtStart = layout.hidden
                savesAtStart = pageEditing.saves
            } else if pageEditing.saves == savesAtStart {
                layout.hidden = hiddenAtStart
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NoopFitnessModel.changed)) { _ in Task { await loadReview() } }
        .sheet(item: Binding(get: { reviewing.map(NoopReviewTarget.init) }, set: { reviewing = $0?.row })) { target in
            NoopActivityConfirmSheet(row: target.row, onDone: { Task { await loadReview() } })
                .environment(repo)
                .environment(model)
                .noopSheet()
        }
        .sheet(isPresented: $showingBalance) {
            if let s = fitness.snapshot {
                let (reading, lifetime) = balance(s)
                NoopStrengthBalanceSheet(reading: reading, lifetimeKg: lifetime).noopSheet([.large])
            }
        }
        .sheet(isPresented: $routesAndApps) {
            NoopRoutesAndAppsSheet { routesAndApps = false }
                .noopFloatingSheet(height: NoopRoutesAndAppsSheet.height)
        }
        // `--noop-auto-shots` only: the walk opens and closes the sheet by name.
        .onReceive(NoopAutoScroll.shotSheets) { routesAndApps = $0 == "routes-apps" }
        .sheet(isPresented: $editingRotation) {
            NoopFitnessRotationSheet(routines: fitness.snapshot?.routines ?? []).noopSheet([.large])
        }
        .sheet(isPresented: $importing) {
            NoopLiftImportSheet(navigation: navigation, flow: importFlow).environment(repo).noopSheet()
        }
        .sheet(isPresented: $allRoutines) {
            NoopFitnessRoutineGrid(navigation: navigation, routines: fitness.snapshot?.routines ?? []).noopSheet()
        }
        // A routine saved, built or deleted elsewhere says so in the app's toast.
        .onChange(of: layout.routineToast) { _, text in
            guard let text else { return }
            NoopToastCenter.shared.show(text.noopLocalized, symbol: "checkmark")
            layout.routineToast = nil
        }
    }

    private func loadReview() async {
        await fitness.refreshReview(repo: repo)
    }

    /// The page's shape while the first read runs: the day strip at its own height, the week's card, then the
    /// sections' headers with a pair of cards.
    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The strip's marker, then a real pill for its height, as the strip itself is sized.
            VStack(spacing: NoopSpace.xxs) {
                Image(systemName: "arrowtriangle.down.fill").font(.system(size: 7)).hidden()
                NoopFitnessDayPill(date: cycleToday, sessions: [], planned: false).hidden()
                    .overlay {
                        HStack(spacing: NoopSpace.xs) {
                            ForEach(0..<7, id: \.self) { _ in
                                GeometryReader { geo in NoopSkeletonBlock(height: geo.size.height, radius: NoopRadius.button) }
                            }
                        }
                    }
            }
            .padding(.bottom, 24)
            NoopSkeletonBlock(width: 110, height: 18).padding(.bottom, NoopSpace.s)
            NoopSkeletonBlock(height: 190, radius: NoopRadius.card).padding(.bottom, NoopSpace.sectionGap)
            ForEach(0..<2, id: \.self) { _ in
                NoopSkeletonBlock(width: 140, height: 18).padding(.bottom, NoopSpace.s)
                HStack(spacing: 10) {
                    NoopSkeletonBlock(height: Self.cardHeight, radius: NoopRadius.card)
                    NoopSkeletonBlock(height: Self.cardHeight, radius: NoopRadius.card)
                }
                .padding(.bottom, NoopSpace.sectionGap)
            }
        }
        .noopSkeleton()
    }

    @ViewBuilder
    private func content(_ s: NoopFitnessSnapshot) -> some View {
        // Split, the day and its cards stand at the top of the column before the fold, and the sections fill in
        // under them and down the column after it from its top, each to the shorter side, so neither side opens
        // on an empty stretch. Editing keeps one column.
        if !editing, window.panes(margin: NoopSpace.gutter) != nil {
            ZStack(alignment: .topLeading) {
                // Above the sections' layer, so its taps never meet the flow's.
                dayCards(s)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dayCardsHeight = $0 }
                    .zIndex(1)
                sections(s, firstTop: dayCardsHeight)
            }
        } else {
            dayCards(s)
            sections(s, firstTop: 0)
        }
        if editing {
            Button { navigation.push(.fitnessEdit) } label: {
                Text("Fitness settings").noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.inkSoft).frame(maxWidth: .infinity).frame(minHeight: 46)
            }
            .buttonStyle(NoopHTMLPressStyle())
        }
    }

    /// The day strip and the cards above the sections, held to the column before the fold on a split window.
    private func dayCards(_ s: NoopFitnessSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !fitness.review.isEmpty, !editing {
                NoopToReviewCard(rows: fitness.review, onOpen: { reviewing = $0 }, onChanged: { Task { await loadReview() } })
                    .noopFitnessCards(theme, .training)
                    .padding(.top, 14)
            }
            if !editing, !sorenessHidden, NoopSoreness.isDue(lastSession: s.history.sessions.first?.start) {
                NoopSorenessCard(onAnswer: { askingSoreness = true }, onLater: {
                    if let last = s.history.sessions.first?.start { NoopSoreness.later(for: last) }
                    noopWithAnimation(NoopMotion.reveal) { sorenessHidden = true }
                })
                .noopFitnessCards(theme, .weights)
                .padding(.bottom, 8)
                .sheet(isPresented: $askingSoreness) {
                    NoopSorenessSheet(readings: s.freshness) {
                        askingSoreness = false
                        noopWithAnimation(NoopMotion.reveal) { sorenessHidden = true }
                    }
                    .noopSheet()
                }
            }
            NoopFitnessDayStrip(sessions: s.history.sessions, plans: layout.plans, selected: Binding(
                get: { selectedDay },
                set: { day in
                    // Crossing into another week changes the cards on the page, so that move is animated.
                    if weekOffset(of: day) == weekOffset {
                        selectedDay = day
                    } else {
                        noopWithAnimation(NoopMotion.swap) { selectedDay = day }
                    }
                }), today: cycleToday)
                .padding(.horizontal, -NoopSpace.l)
                .padding(.bottom, weekOffset == 0 ? 14 : 10)
            if weekOffset == 0, !editing {
                let review = reviewReady(s)
                let weekly = review == nil ? weekReviewReady(s) : nil
                // Progress for everyone; the goals card under it only with Goals on.
                NoopProgressCard(navigation: navigation, inStack: false)
                    .noopFitnessCards(theme, .progress)
                    .padding(.bottom, 10)
                NoopFitnessGoalsCard(navigation: navigation)
                    .noopFitnessCards(theme, .goals)
                    .padding(.bottom, review == nil && weekly == nil ? 22 : 10)
                if let weekly {
                    weekReviewCard(weekly, s).noopFitnessCards(theme, .review)
                }
                if let last = review {
                    NoopOriginCard(navigation: navigation) { open in
                        Button {
                            navigation.fitnessReportStart = last
                            open(.fitnessReport)
                        } label: {
                            if theme == .neon {
                                NoopNeonRow(title: String(localized: "Your \(last.formatted(.dateTime.month(.wide))) review"), topic: NoopFitnessLook.review.neon,
                                            word: String(localized: "Workouts, records and where the sets went"), lines: 3)
                            } else {
                                HStack(spacing: 13) {
                                    Image(systemName: "sparkles").font(.system(size: 16, weight: .semibold)).foregroundStyle(NoopHTMLColor.voltInk)
                                        .frame(width: 40, height: 40).background(NoopHTMLColor.volt, in: Circle())
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Your \(last.formatted(.dateTime.month(.wide))) review")
                                            .noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                                        Text("Workouts, records and where the sets went")
                                            .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(NoopHTMLColor.chevronDim)
                                }
                                .padding(.horizontal, 14).padding(.vertical, 12)
                                .noopCardGround(NoopThemeFade([NoopHTMLColor.volt.opacity(0.12)], from: .leading, to: .trailing),
                                            in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous), inset: 14)
                                .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.volt.opacity(0.2), lineWidth: 0.6))
                            }
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                    }
                    .noopFitnessCards(theme, .review)
                    .padding(.bottom, NoopSpace.sectionGap)
                }
                NoopYearInSportCard(history: s.history)
            }
        }
        .noopFirstColumn()
    }

    /// The page's sections; `firstTop` is the room the day's cards take at the top of the column before the fold.
    private func sections(_ s: NoopFitnessSnapshot, firstTop: CGFloat) -> some View {
        NoopEditableSections(layout: pageLayout, editing: $pageEditing, spacing: 0, firstTop: firstTop) { id in
            if id == NoopMuscleLoadCard.section.id {
                NoopMuscleLoadReader(history: s.history) {
                    navigation.fitnessMusclesByLoad = true
                    navigation.push(.fitnessMuscles)
                }
                .noopFitnessCards(theme, .training).padding(.bottom, NoopSpace.sectionGap)
            } else if let section = NoopFitnessSettings.Section(rawValue: id) {
                if editing && !section.cards.isEmpty {
                    cardEditor(section, s).noopFitnessCards(theme, .of(section)).padding(.bottom, 14)
                } else {
                    // A section is several views; one block, so it moves and is removed as one.
                    VStack(alignment: .leading, spacing: 0) { self.section(section, s) }.noopFitnessCards(theme, .of(section))
                }
            }
        }
    }

    /// Monday to Wednesday, last week's review — when last week had any training.
    private func weekReviewReady(_ s: NoopFitnessSnapshot) -> Date? {
        var cal = Calendar.current
        cal.firstWeekday = 2
        let weekday = (cal.component(.weekday, from: s.history.now) + 5) % 7   // Monday 0
        guard weekday <= 2,
              let thisWeek = cal.dateInterval(of: .weekOfYear, for: s.history.now)?.start,
              let last = cal.date(byAdding: .weekOfYear, value: -1, to: thisWeek),
              s.history.sessions.contains(where: { $0.start >= last && $0.start < thisWeek }) else { return nil }
        return last
    }

    /// The week just gone in one line, the split shown as the two colours side by side.
    private func weekReviewCard(_ monday: Date, _ s: NoopFitnessSnapshot) -> some View {
        let end = Calendar.current.date(byAdding: .day, value: 7, to: monday) ?? monday
        let sessions = s.history.sessions.filter { $0.start >= monday && $0.start < end }
        let lift = sessions.filter { $0.kind == .strength }.reduce(0) { $0 + $1.durationS }
        let cardio = sessions.filter { $0.kind == .cardio }.reduce(0) { $0 + $1.durationS }
        let total = max(1, lift + cardio)
        return NoopOriginCard(navigation: navigation) { open in
            Button {
                navigation.fitnessReportStart = monday
                navigation.fitnessReportWeek = true
                open(.fitnessReport)
            } label: {
                if theme == .neon {
                    NoopNeonRow(title: String(localized: "Last week in review"), topic: NoopFitnessLook.review.neon,
                                word: String(localized: "\(sessions.count) workouts · \(NoopFitnessHome.duration(lift + cardio)) · records and where it went"), lines: 3)
                } else {
                    HStack(spacing: 13) {
                        ZStack {
                            Circle().trim(from: 0, to: lift / total)
                                .stroke(NoopHTMLColor.volt, style: StrokeStyle(lineWidth: 4, lineCap: .butt))
                            Circle().trim(from: lift / total, to: 1)
                                .stroke(NoopHTMLColor.blueLight, style: StrokeStyle(lineWidth: 4, lineCap: .butt))
                        }
                        .rotationEffect(.degrees(-90))
                        .frame(width: 34, height: 34)
                        .padding(3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Last week in review").noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            Text("\(sessions.count) workouts · \(NoopFitnessHome.duration(lift + cardio)) · records and where it went")
                                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(NoopHTMLColor.chevronDim)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .noopCardGround(LinearGradient(colors: [NoopHTMLColor.blueLight.opacity(0.10), NoopHTMLColor.card, NoopHTMLColor.volt.opacity(0.08)],
                                               startPoint: .leading, endPoint: .trailing),
                                in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous), inset: 14)
                    .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.6))
                }
            }
            .buttonStyle(NoopHTMLPressStyle())
        }
        .padding(.bottom, NoopSpace.sectionGap)
    }

    /// In the first week of a month, last month's review — when last month had any training to review.
    private func reviewReady(_ s: NoopFitnessSnapshot) -> Date? {
        let cal = Calendar.current
        guard cal.component(.day, from: s.history.now) <= 7,
              let thisMonth = cal.dateInterval(of: .month, for: s.history.now)?.start,
              let last = cal.date(byAdding: .month, value: -1, to: thisMonth),
              s.history.sessions.contains(where: { cal.isDate($0.start, equalTo: last, toGranularity: .month) })
        else { return nil }
        return last
    }

    static func sectionDetail(_ section: NoopFitnessSettings.Section) -> String {
        switch section {
        case .week: "Weights and cardio, day by day, against last week"
        case .activity: "The sessions and plans of the chosen day"
        case .routines: "Your routines, to start in one tap"
        case .sports: "Your sports, to start in one tap, and every other one"
        case .bests: "Your fastest 1 km, 5 km, 10 km and more, from every run and ride with a route"
        case .segments: "Stretches you run or ride again and again, timed every time you pass"
        case .heatmap: "Every route on one map, the streets you repeat glowing brightest"
        case .gear: "Your shoes and bikes, the distance each has carried, and when to replace them"
        case .load: "Cardio and muscular load against your normal"
        case .cardio: "Active time, energy, VO₂ max, recovery, focus and zones"
        case .strength: "Sets, volume and how fresh each muscle is"
        case .tests: "Grip, dead hang, chair stands and balance, against a published table where there is a good one"
        case .totals: "Sessions, time and distance over a period you choose, and where the time went"
        case .effortWeek: "Each day's Strain for the past week"
        case .tally: "Every push-up, pull-up and squat you log, adding up for life"
        }
    }

    /// A section's cards while the page is being arranged, each with a badge to hide or show it.
    @ViewBuilder
    private func cardEditor(_ section: NoopFitnessSettings.Section, _ s: NoopFitnessSnapshot) -> some View {
        let small = section.cards.filter { $0 != .freshness && $0 != .balance }
        VStack(alignment: .leading, spacing: 10) {
            Text(section.title.noopLocalized.noopCaps).noopCardFont(.sans(NoopType.caption, weight: .semibold)).noopCapsTracking(1.2)
                .foregroundStyle(NoopHTMLColor.inkSoft).padding(.leading, 26)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(small, id: \.self) { card in
                    editableCard(card) {
                        if section == .cardio { cardioCard(card, s).noopFitnessTopic(.of(card)) } else { strengthCard(card, s) }
                    }
                }
            }
            if section.cards.contains(.balance) {
                editableCard(.balance) { balanceCard(s) }
            }
            if section.cards.contains(.freshness) {
                editableCard(.freshness) { NoopFitnessFreshnessCard(readings: s.freshness) }
            }
        }
    }

    // MARK: Edit in place

    /// What a section without cards holds, in one line, so the arranged page stays short.
    /// A card in edit mode: dimmed when hidden, with a badge to hide or show it.
    private func editableCard<C: View>(_ card: NoopFitnessSettings.Card, @ViewBuilder _ content: () -> C) -> some View {
        let shown = layout.isShown(card)
        return content()
            .allowsHitTesting(false)
            .opacity(shown ? 1 : 0.32)
            .overlay(alignment: .topLeading) {
                Button {
                    noopWithAnimation(NoopMotion.swap) {
                        if shown { layout.hidden.insert(card) } else { layout.hidden.remove(card) }
                    }
                } label: {
                    Image(systemName: shown ? "minus.circle.fill" : "plus.circle.fill")
                        .font(.system(size: 22)).symbolRenderingMode(.palette)
                        .foregroundStyle(.white, shown ? NoopHTMLColor.red : NoopHTMLColor.green)
                        .background(Circle().fill(NoopHTMLColor.canvas).padding(2))
                }
                .offset(x: -7, y: -7)
                .accessibilityLabel(shown ? "Hide \(card.title)" : "Show \(card.title)")
            }
    }

    /// The rotation's next routine, above the routine cards, while two or more of its routines still exist.
    @ViewBuilder
    private func rotationCard(_ routines: [NoopFitnessSnapshot.Routine]) -> some View {
        let order = NoopFitnessRotationStore.decode(rotationRaw)
        let lastDone = Dictionary(routines.compactMap { r in r.lastDone.map { (r.id, $0) } }, uniquingKeysWith: max)
        // A routine planned for today on the calendar wins over the rotation's turn: the lifter picked it.
        let today = Calendar.current
        let planned = layout.plans.first { p in
            today.isDateInToday(p.date) && routines.contains { $0.id == p.routineID }
                && (lastDone[p.routineID].map { !today.isDateInToday(Date(timeIntervalSince1970: Double($0))) } ?? true)
        }?.routineID
        if let id = planned ?? RoutineRotation.next(order: order, existing: Set(routines.map(\.id)), lastDone: lastDone),
           order.count >= 2,
           let next = routines.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 8) {
                NoopFitnessRotationCard(routines: routines, order: order, next: next, planned: planned == next.id,
                                        open: { navigation.fitnessRoutineID = next.id; navigation.push(.fitnessRoutine) },
                                        start: { startRotation(next.id) },
                                        edit: { editingRotation = true })
                if let rotationRefusal {
                    Text("\(rotationRefusal.name) is still running. Finish it before starting another session.")
                        .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.warm)
                        .transition(.opacity)
                }
            }
            .padding(.bottom, 12)
        }
    }

    private func startRotation(_ id: String) {
        Task {
            if let blocked = await NoopFitnessRoutineStarter.start(routineID: id, repo: repo, live: liftLive, app: model,
                                                                   navigation: navigation) {
                noopWithAnimation(NoopMotion.swap) { rotationRefusal = blocked }
            } else { rotationRefusal = nil }
        }
    }

    private func newRoutine() {
        navigation.fitnessRoutineID = nil
        navigation.push(.fitnessRoutineEdit)
    }

    private func open(_ metric: NoopFitnessMetric) {
        // VO₂ max is a marker: its one sheet, measured and estimated side by side.
        if metric == .vo2 {
            navigation.metricSheet = NoopMetricSheetRequest(metricID: "apple-health:vo2max", group: "marker")
            return
        }
        navigation.fitnessMetric = metric
        navigation.fitnessExercise = metric == .volume ? fitness.snapshot?.topExercise?.name : nil
        navigation.push(.fitnessDetail)
    }

    @NoopSectionBuilder
    private func section(_ section: NoopFitnessSettings.Section, _ s: NoopFitnessSnapshot) -> AnyView {
        switch section {
        case .week:
            if weekOffset == 0 {
                sectionTitle("This week")
                NoopFitnessWeekMixCard(week: s.week, history: s.history.sessions, now: s.history.now)
            }
        case .activity:
            sectionTitle(selectedDay == cycleToday ? "Today" : Self.dayTitle(selectedDay)) {
                NoopFitnessIconButton(glyph: .plus, compact: true) { navigation.plus() }
                    .accessibilityLabel("Start or log")
            }
            if selectedDay == cycleToday { NoopActivityOffer().padding(.bottom, NoopSpace.cardGap) }
            activity(s)
                .padding(.bottom, NoopSpace.sectionGap)
        case .effortWeek:
            sectionTitle("Strain, last seven days")
            NoopFitnessEffortWeek().padding(.bottom, NoopSpace.sectionGap)
        case .tests:
            sectionTitle("Fitness tests")
            NoopFitnessTestsSection()
        case .totals:
            sectionTitle("Totals")
            NoopFitnessTotalsCard(sessions: s.history.sessions, workouts: s.history.workouts, now: s.history.now)
                .padding(.bottom, NoopSpace.sectionGap)
        case .sports:
            sectionTitle("Cardio and sports")
            NoopFitnessSportsSection(navigation: navigation, workouts: s.history.workouts)
        case .bests:
            sectionTitle("Best efforts")
            NoopFitnessBestEffortsSection(navigation: navigation)
        case .segments:
            sectionTitle("Segments")
            NoopFitnessSegmentsSection(navigation: navigation)
        case .heatmap:
            sectionTitle("Your map")
            NoopFitnessHeatmapCard(navigation: navigation)
        case .gear:
            sectionTitle("Gear")
            NoopFitnessGearSection()
        case .tally:
            sectionTitle("Tally") {
                NoopActionButton(title: "Choose", variant: .plain, size: .small, fullWidth: false) { choosingTally = true }
            }
            NoopTallySection(navigation: navigation, choosing: $choosingTally, balance: s.history.pushPull)
        case .routines:
            sectionTitle("Routines") {
                if !s.routines.isEmpty {
                    NoopActionButton(title: "See all", variant: .plain, size: .small, fullWidth: false) { allRoutines = true }
                }
                Menu {
                    Button { newRoutine() } label: { Label("New routine", systemImage: "plus") }
                    Button { navigation.push(.fitnessProgram) } label: { Label("Build a program for me", systemImage: "sparkles") }
                    Button { planning = true } label: { Label("Plan a routine", systemImage: "calendar.badge.plus") }
                    Button { allRoutines = true } label: { Label("All routines", systemImage: "list.bullet") }
                    Button { editingRotation = true } label: { Label("Rotate routines", systemImage: "arrow.triangle.2.circlepath") }
                    Button { importing = true } label: { Label("Import from another app", systemImage: "square.and.arrow.down") }
                } label: {
                    NoopFitnessIconGlyph(glyph: .plus, compact: true)
                }
                .accessibilityLabel("Routines")
            }
            if s.routines.isEmpty {
                Button { newRoutine() } label: {
                    Text("Build a routine to start it in one tap and plan it on the calendar.")
                        .noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .modifier(NoopFitnessDashed())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .padding(.bottom, 10)
                Button { navigation.push(.fitnessProgram) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles").font(.system(size: 13, weight: .semibold)).foregroundStyle(.noopAct(NoopHTMLColor.volt))
                        Text("Or let Aura build a program for you").noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(NoopHTMLColor.chevronDim)
                    }
                    .padding(.horizontal, NoopSpace.cardPadding).frame(minHeight: 48)
                    .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                }
                .buttonStyle(NoopHTMLPressStyle())
                .padding(.bottom, NoopSpace.sectionGap)
            } else {
                rotationCard(s.routines)
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(s.routines) { r in
                            NoopOriginCard(navigation: navigation) { open in
                                NoopFitnessRoutineCard(routine: r) {
                                    navigation.fitnessRoutineID = r.id
                                    open(.fitnessRoutine)
                                }
                                .contextMenu {
                                    Button { navigation.fitnessRoutineID = r.id; open(.fitnessRoutine) } label: {
                                        Label("Open", systemImage: "list.bullet.rectangle")
                                    }
                                    Button { navigation.fitnessRoutineID = r.id; navigation.push(.fitnessRoutineEdit) } label: {
                                        Label("Edit", systemImage: "pencil")
                                    }
                                    Button { planning = true } label: { Label("Plan on the calendar", systemImage: "calendar") }
                                }
                            }
                        }
                        Button { allRoutines = true } label: {
                            VStack(spacing: 8) {
                                NoopFixedChevron(direction: .right, color: NoopHTMLColor.inkSoft)
                                    .frame(width: 38, height: 38).background(Color.white.opacity(0.06), in: Circle())
                                Text("All routines").noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                            }
                            .frame(width: 112).frame(maxHeight: .infinity)
                            .fitnessCard()
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                    }
                    .scrollTargetLayout()
                }
                // A released swipe stops with a card's edge on the page margin, not part-way through a card.
                .contentMargins(.horizontal, NoopSpace.gutter, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
                .padding(.horizontal, -NoopSpace.gutter)
                .padding(.bottom, 26)
            }
        case .load:
            sectionTitle("Training load")
            HStack(spacing: 10) {
                let day = min(selectedDay, Date())
                tap(.cardioLoad) { NoopFitnessLoadCard(title: "Cardio", reading: s.history.load(.cardio, asOf: day), decimals: 1) }
                tap(.muscularLoad) { NoopFitnessLoadCard(title: "Muscular", reading: s.history.load(.muscular, asOf: day), decimals: 0) }
                    .noopFitnessTopic(.weights)
            }
            .padding(.bottom, 26)
        case .cardio:
            let cards = section.cards.filter(layout.isShown)
            if !cards.isEmpty {
                sectionTitle("Cardio")
                if cards.allSatisfy({ !hasCardioData($0, s) }) {
                    emptySectionLine(String(localized: "Your cardio shows here after your first session."))
                        .padding(.bottom, 26)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(cards, id: \.self) { card in cardioCard(card, s).noopFitnessTopic(.of(card)) }
                    }
                    .padding(.bottom, 26)
                }
            }
        case .strength:
            let cards = section.cards.filter(layout.isShown)
            if !cards.isEmpty {
                sectionTitle("Strength")
                let small = cards.filter { $0 != .freshness && $0 != .balance }
                if !small.isEmpty, small.allSatisfy({ !hasStrengthData($0, s) }) {
                    emptySectionLine(String(localized: "Your sets and volume show here after your first lift."))
                        .padding(.bottom, 10)
                } else if !small.isEmpty {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(small, id: \.self) { card in strengthCard(card, s) }
                    }
                    .padding(.bottom, 10)
                }
                if cards.contains(.balance) {
                    Button { showingBalance = true } label: { balanceCard(s) }
                        .buttonStyle(NoopHTMLPressStyle())
                        .padding(.bottom, 10)
                }
                if cards.contains(.freshness) {
                    NoopOriginCard(navigation: navigation) { open in
                        Button { open(.fitnessMuscles) } label: { NoopFitnessFreshnessCard(readings: s.freshness) }
                            .buttonStyle(NoopHTMLPressStyle())
                    }
                }
                Spacer().frame(height: 26)
            }
        }
    }

    /// Whether a cardio card has anything to show; a section where none has shows one line instead of a grid of
    /// empty cards.
    private func hasCardioData(_ card: NoopFitnessSettings.Card, _ s: NoopFitnessSnapshot) -> Bool {
        switch card {
        case .activeTime: s.activeSeconds.total > 0 || s.activeSeconds.previousTotal > 0
        case .activeEnergy: s.activeKcal.total > 0 || s.activeKcal.previousTotal > 0
        case .vo2: !s.vo2Max.isEmpty
        case .recovery: s.heartRateRecovery != nil
        case .focus: s.cardioFocus.dominant != nil
        case .zones: s.zoneMinutes.contains { $0 > 0 }
        default: true
        }
    }

    private func hasStrengthData(_ card: NoopFitnessSettings.Card, _ s: NoopFitnessSnapshot) -> Bool {
        switch card {
        case .sets: s.totalSets.total > 0
        case .volume: s.topExercise != nil
        default: true
        }
    }

    /// An empty section: one line and the way to fill it.
    private func emptySectionLine(_ line: String) -> some View {
        HStack(spacing: NoopSpace.s) {
            Text(line).noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            NoopActionButton(title: "Log a session", variant: .plain, size: .small, fullWidth: false) {
                navigation.plus()
            }
        }
    }

    @ViewBuilder
    private func tap<C: View>(_ metric: NoopFitnessMetric, voice: (() -> NoopChartVoice)? = nil, @ViewBuilder _ card: () -> C) -> some View {
        let button = Button { open(metric) } label: { card() }
            .buttonStyle(NoopHTMLPressStyle())
        // The small line is part of the button to VoiceOver, so its audio graph sits on the button.
        if let voice { button.noopAudioGraph(voice) } else { button }
    }

    /// A running total day by day, for the audio graph of the card that draws it.
    private func total(_ title: String, _ series: PeriodTotals.Series, _ s: NoopFitnessSnapshot,
                       _ value: @escaping (Double) -> String) -> (() -> NoopChartVoice)? {
        guard series.total > 0 else { return nil }
        return {
            let cal = Calendar.current, today = cal.startOfDay(for: s.history.now), last = series.current.count - 1
            var voice = NoopChartVoice(title: title, dated: series.current.enumerated().compactMap { i, v in
                cal.date(byAdding: .day, value: i - last, to: today).map { ($0, v) }
            }, value: value)
            voice.saysTrend = false
            voice.notes = [String(localized: "The period before ended at \(value(series.previousTotal))")]
            return voice
        }
    }

    @NoopSectionBuilder
    private func cardioCard(_ card: NoopFitnessSettings.Card, _ s: NoopFitnessSnapshot) -> AnyView {
        switch card {
        case .activeTime:
            tap(.activeTime, voice: total(String(localized: "Active time"), s.activeSeconds, s, Self.duration)) {
                if s.activeSeconds.total > 0 || s.activeSeconds.previousTotal > 0 {
                    NoopFitnessTotalCard(title: "Active time", value: Self.duration(s.activeSeconds.total),
                                         caption: String(localized: "last \(s.periodDays) days"), series: s.activeSeconds, tint: NoopHTMLColor.blue)
                } else {
                    NoopFitnessEmptyCard(title: "Active time", line: String(localized: "No workouts in the last \(s.periodDays) days"))
                }
            }
        case .activeEnergy:
            tap(.activeEnergy, voice: total(String(localized: "Active energy"), s.activeKcal, s, NoopFitnessFormat.kcal)) {
                if s.activeKcal.total > 0 || s.activeKcal.previousTotal > 0 {
                    NoopFitnessTotalCard(title: "Active energy", value: String(localized: "\(Int(s.activeKcal.total.rounded()).formatted()) kcal"),
                                         caption: String(localized: "last \(s.periodDays) days"), series: s.activeKcal, tint: NoopHTMLColor.blue)
                } else {
                    NoopFitnessEmptyCard(title: "Active energy", line: "Comes from your workouts' energy")
                }
            }
        case .vo2: tap(.vo2, voice: s.vo2Max.isEmpty ? nil : { NoopFitnessVO2Card.voice(s.vo2Max) }) { NoopFitnessVO2Card(readings: s.vo2Max) }
        case .recovery: tap(.recovery) { NoopFitnessRecoveryCard(reading: s.heartRateRecovery) }
        case .focus: tap(.focus) { NoopFitnessFocusCard(breakdown: s.cardioFocus) }
        case .zones: tap(.zones) { NoopFitnessZonesCard(minutes: s.zoneMinutes, names: s.zoneNames) }
        default: EmptyView()
        }
    }

    /// The last 90 days' big lifts against each other, and every kilogram ever logged.
    private func balance(_ s: NoopFitnessSnapshot) -> (StrengthBalance.Reading, Double) {
        let all = s.history.scoredSets.map(\.set)
        let recent = all.filter { s.history.inPeriod($0.date, days: 90) }
        let lifetime = all.reduce(0) { $0 + StrengthTotals.volumeKg($1, bodyMassKg: s.history.bodyMassKg) }
        return (StrengthBalance.reading(recent, bodyMassKg: s.history.bodyMassKg), lifetime)
    }

    private func balanceCard(_ s: NoopFitnessSnapshot) -> some View {
        let (reading, lifetime) = balance(s)
        return NoopStrengthBalanceCard(reading: reading, lifetimeKg: lifetime)
    }

    @NoopSectionBuilder
    private func strengthCard(_ card: NoopFitnessSettings.Card, _ s: NoopFitnessSnapshot) -> AnyView {
        switch card {
        case .sets:
            tap(.sets, voice: total(String(localized: "Working sets"), s.totalSets, s, NoopFitnessFormat.count)) {
                if s.totalSets.total > 0 {
                    NoopFitnessTotalCard(title: "All muscles", value: "\(Int(s.totalSets.total))",
                                         caption: Int(s.totalSets.total) == 1 ? "working set" : "working sets", series: s.totalSets, tint: NoopHTMLColor.blush)
                } else {
                    NoopFitnessEmptyCard(title: "All muscles", line: "Log a lift to see your sets")
                }
            }
        case .volume:
            tap(.volume, voice: s.topExercise.flatMap { total($0.name.noopLocalized, $0.volume, s, NoopFitnessFormat.kg) }) {
                if let top = s.topExercise {
                    NoopFitnessTotalCard(title: top.name, value: NoopFitnessFormat.kg(top.volume.total),
                                         caption: "total volume", series: top.volume, tint: NoopHTMLColor.blush)
                } else {
                    NoopFitnessEmptyCard(title: "Volume", line: "Log a lift to see it here")
                }
            }
        default: EmptyView()
        }
    }

    @ViewBuilder
    private func activity(_ s: NoopFitnessSnapshot) -> some View {
        let day = week(s).first { Calendar.current.isDate($0.date, inSameDayAs: selectedDay) }
        let sessions = day?.sessions ?? []
        let planned = layout.plans.filter { p in
            Calendar.current.isDate(p.date, inSameDayAs: selectedDay) && !sessions.contains { $0.routineID == p.routineID }
        }
        if sessions.isEmpty, !planned.isEmpty {
            VStack(spacing: 8) {
                ForEach(planned) { plan in
                    NoopOriginCard(navigation: navigation) { open in
                        Button {
                            navigation.fitnessRoutineID = plan.routineID
                            open(.fitnessRoutine)
                        } label: {
                            HStack(spacing: 13) {
                                NoopSportIcon(sport: NoopSportIcon.strength, size: 17, color: NoopHTMLColor.volt)
                                    .frame(width: 42, height: 42)
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(NoopHTMLColor.volt.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("PLANNED").noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.1).foregroundStyle(NoopHTMLColor.volt)
                                    Text(plan.routineName.noopLocalized).noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                                }
                                Spacer()
                                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                            }
                            .fitnessCard()
                            .noopFitnessTopic(.weights)
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                    }
                }
            }
        } else if sessions.isEmpty {
            HStack(spacing: 13) {
                NoopCanonicalGlyph(name: .moon, size: 18, color: NoopHTMLColor.copy)
                    .frame(width: 38, height: 38)
                    .background(Color.white.opacity(0.05), in: Circle())
                Text(selectedDay == cycleToday ? "Rest day so far" : "Rest day")
                    .noopCardFont(.sans(NoopType.subhead, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                Spacer()
            }
            .padding(16)
            .modifier(NoopFitnessDashed())
            .noopFitnessTopic(.rest)
        } else {
            VStack(spacing: 8) {
                ForEach(sessions) { session in
                    NoopFitnessSessionButton(session: session, navigation: navigation, returnRoute: .fitness)
                }
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        NoopSectionHeader(text).padding(.bottom, NoopSpace.xxs)
    }

    /// The app's section header (NoopSystem): label, then trailing controls at the small control size.
    private func sectionTitle<T: View>(_ text: String, @ViewBuilder trailing: () -> T) -> some View {
        NoopSectionHeader(title: text, trailing: trailing).padding(.bottom, NoopSpace.xxs)
    }

    /// This week's training and today's, for a recipe whose header is a sentence.
    private func say(_ days: [NoopFitnessSnapshot.WeekDay]) -> NoopSay {
        func minutes(_ days: [NoopFitnessSnapshot.WeekDay]) -> Double { days.flatMap(\.sessions).reduce(0) { $0 + $1.durationS } / 60 }
        return NoopPageSentence.fitness(week: minutes(days), sessions: days.flatMap(\.sessions).count,
                                        today: minutes(days.filter { Calendar.current.isDate($0.date, inSameDayAs: cycleToday) }))
    }

    /// The seven days of the week `weekOffset` weeks from this one, Monday first, from the full history.
    private func week(_ s: NoopFitnessSnapshot) -> [NoopFitnessSnapshot.WeekDay] { week(s, offset: weekOffset) }

    private func week(_ s: NoopFitnessSnapshot, offset weekOffset: Int) -> [NoopFitnessSnapshot.WeekDay] {
        guard weekOffset != 0 else { return s.week }
        var cal = Calendar.current
        cal.firstWeekday = 2
        let base = cal.dateInterval(of: .weekOfYear, for: cycleToday)?.start ?? Date()
        let monday = cal.date(byAdding: .weekOfYear, value: weekOffset, to: base) ?? base
        return (0..<7).compactMap { i in
            guard let d = cal.date(byAdding: .day, value: i, to: monday) else { return nil }
            return .init(date: d, sessions: s.history.sessions.filter { $0.day == d }.sorted { $0.start < $1.start })
        }
    }

    private func openCalendar() {
        navigation.fitnessCalendarDay = selectedDay
        navigation.push(.fitnessCalendar)
    }

    /// How many weeks from this one the selected day's week lies.
    private var weekOffset: Int { weekOffset(of: selectedDay) }

    /// Weeks from the one holding the day still open (`NoopCycleDay`), so a Sunday that runs past midnight
    /// stays this week.
    private func weekOffset(of day: Date) -> Int {
        var cal = Calendar.current
        cal.firstWeekday = 2
        guard let this = cal.dateInterval(of: .weekOfYear, for: cycleToday)?.start,
              let that = cal.dateInterval(of: .weekOfYear, for: day)?.start else { return 0 }
        return Int((Double(cal.dateComponents([.day], from: this, to: that).day ?? 0) / 7).rounded())
    }

    static func dayTitle(_ d: Date) -> String {
        NoopDateFormatters.template("EEEEdMMMM").string(from: d)
    }

    /// Every small card shares one height so a two-column row never looks ragged.
    static let cardHeight: CGFloat = 132

    static func duration(_ seconds: Double) -> String {
        // Under a minute reads in seconds: "0m" said a session that happened took no time at all.
        if seconds < 60 { return seconds >= 1 ? "\(Int(seconds))s" : "0m" }
        let m = Int(seconds / 60)
        return NoopDurationText.short(minutes: m)
    }
}

// MARK: - Cards

struct NoopFitnessCardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous), inset: 15)
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                .strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }
}

extension View {
    func fitnessCard() -> some View { modifier(NoopFitnessCardBackground()) }
}

struct NoopFitnessIconGlyph: View {
    let glyph: NoopCanonicalGlyphName
    var compact = false

    var body: some View {
        // Header and section-header icon buttons are one size everywhere (NoopControlSize.small).
        let size: NoopControlSize = .small
        NoopIconDiscShape(size: size) {
            NoopCanonicalGlyph(name: glyph, size: size.icon, color: NoopHTMLColor.inkSoft)
        }
    }
}

struct NoopFitnessIconButton: View {
    let glyph: NoopCanonicalGlyphName
    /// Beside a section label: a 30 pt circle sized to the label beside it, with the full 44 pt hit area.
    /// The 40 pt default belongs to the page header, beside the screen title.
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            NoopFitnessIconGlyph(glyph: glyph, compact: compact)
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

/// A session in a list: a lift opens its record; a manual or detected session opens the editor, and a
/// long press offers to delete it. Imported history is read-only.

struct NoopFitnessSessionButton: View {
    let session: NoopFitnessSession
    var navigation: NoopNavigation
    let returnRoute: NoopRoute
    var showsDate = false
    @Environment(Repository.self) private var repo
    @Environment(AppModel.self) private var model
    @State private var editing: WorkoutRow?
    @State private var confirming: WorkoutRow?
    @State private var showingLift = false
    @Environment(NoopLiftFlowModel.self) private var liftFlow
    @State private var confirmDelete = false
    /// Set when Delete is confirmed: the row leaves the list at once, ahead of the reload, and comes back if
    /// the delete fails. This view is the row in every session list, so they all follow.
    @State private var deleted = false
    /// The row grows into its sheet, and the sheet shrinks back into the row.
    @Namespace private var zoom

    var body: some View {
        if !deleted { content }
    }

    private var content: some View {
        Button {
            if let lift = session.liftSessionID {
                navigation.selectedLiftSessionID = lift
                navigation.liftDetailReturnRoute = returnRoute
                showingLift = true
            } else if session.row != nil {
                // Imported sessions open too, read-only: their heart rate and zones are worth seeing even
                // when the session belongs to Strava or Apple Health (tester, 27 Oct 2026).
                confirming = session.row
            }
        } label: {
            NoopFitnessSessionRow(session: session, showsDate: showsDate)
                .noopFitnessTopic(session.kind == .strength ? .weights : .cardio)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .zoomSource(id: "session", namespace: zoom)
        .disabled(session.liftSessionID == nil && session.row == nil)
        .contextMenu {
            if session.editable {
                Button("Edit details") { confirming = session.row }
                Button("Delete", role: .destructive) { confirmDelete = true }
            } else if let row = session.row {
                // Imported: it stays where it came from, and leaves Aura for good.
                Button("Remove from Aura", role: .destructive) {
                    repo.removeImported(row)
                    Task {
                        NoopFitnessModel.markChanged()
                        await repo.refresh(changedSince: Date(timeIntervalSince1970: TimeInterval(row.startTs)))
                    }
                }
            }
        }
        .confirmationDialog(session.detected ? "Delete this detected activity?" : "Delete this session?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard let row = session.row else { return }
                noopWithAnimation(NoopMotion.reveal) { deleted = true }
                Task {
                    if !(await repo.deleteWorkout(row)) { noopWithAnimation(NoopMotion.reveal) { deleted = false } }
                    NoopFitnessModel.markChanged()
                    await repo.refresh(changedSince: Date(timeIntervalSince1970: TimeInterval(row.startTs)))
                    // The day's Effort and calories drop the session, as after an edit.
                    await model.intelligence.analyzeRecent()
                    NoopFitnessModel.markChanged()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(session.detected ? "It will not be detected again." : "This removes it from your record.")
        }
        .sheet(item: Binding(get: { editing.map(NoopEditTarget.init) }, set: { editing = $0?.row })) { target in
            NoopManualWorkoutSheet(editing: target.row.merged == nil ? target.row : target.row.stored, reviewingSuggestion: session.detected) { row, replacing in
                Task {
                    await repo.saveManualWorkout(row, replacing: replacing)
                    NoopFitnessModel.markChanged()
                    await repo.refresh(changedSince: Date(timeIntervalSince1970: TimeInterval(min(row.startTs, replacing?.startTs ?? row.startTs))))
                    // The rescore after the list shows the change: it can take many seconds.
                    await model.intelligence.analyzeRecent()
                    NoopFitnessModel.markChanged()
                }
            }
            .environment(repo)
            .noopSheet()
        }
        .sheet(isPresented: $showingLift) {
            NoopLiftDetailScreen(navigation: navigation, flow: liftFlow, asSheet: true)
                .environment(repo)
                .environment(model)
                .noopSheet()
                .zoomDestination(id: "session", namespace: zoom)
        }
        .sheet(item: Binding(get: { confirming.map(NoopEditTarget.init) }, set: { confirming = $0?.row })) { target in
            NoopActivityConfirmSheet(row: target.row)
                .environment(repo)
                .environment(model)
                .noopSheet()
                .zoomDestination(id: "session", namespace: zoom)
        }
    }
}

private struct NoopReviewTarget: Identifiable {
    let row: WorkoutRow
    var id: Int { row.startTs }
}

private struct NoopEditTarget: Identifiable {
    let row: WorkoutRow
    var id: String { "\(row.source):\(row.startTs):\(row.sport)" }
}

struct NoopFitnessSessionRow: View {
    let session: NoopFitnessSession
    var showsDate = false

    @Environment(\.noopNeon) private var neon

    var body: some View {
        // A dated list can run to a year of sessions: its rows keep their layout, on the calm fill.
        if let neon, !showsDate { drawn(neon) } else { row }
    }

    private func drawn(_ topic: NeonTopic) -> some View {
        var chips = [("clock", NoopFitnessHome.duration(session.durationS))]
        if let k = session.kcal, k > 0 { chips.append(("flame.fill", "\(Int(k.rounded()))")) }
        if let hr = session.row?.avgHr, hr > 0 { chips.append(("heart.fill", "\(hr)")) }
        return NoopFitnessNeonSession(icon: Self.sport(session), when: when.noopLocalized, title: session.title.noopLocalized,
                                      detected: session.detected, strain: strainText, chips: chips,
                                      opens: session.liftSessionID != nil || session.row != nil, topic: topic)
    }

    private var row: some View {
        let tint = Self.tint(session)
        return HStack(spacing: 13) {
            NoopSportIcon(sport: Self.sport(session), size: 18, color: tint)
                .frame(width: 44, height: 44)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .bottom) { strainBadge }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(when.noopLocalized).noopCardFont(.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                    if session.detected {
                        Text("detected").lineLimit(1).minimumScaleFactor(0.8)
                            .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).foregroundStyle(NoopHTMLColor.volt)
                            .padding(.horizontal, 6).frame(minHeight: 17)
                            .background(NoopHTMLColor.volt.opacity(0.12), in: Capsule())
                    }
                }
                Text(session.title.noopLocalized)
                    .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.85)
                HStack(spacing: 10) {
                    chip("clock", NoopFitnessHome.duration(session.durationS))
                    if let k = session.kcal, k > 0 { chip("flame.fill", "\(Int(k.rounded()))", tint: NoopHTMLColor.amber) }
                    if let hr = session.row?.avgHr, hr > 0 { chip("heart.fill", "\(hr)", tint: NoopHTMLColor.red) }
                }
            }
            Spacer(minLength: 4)
            if session.liftSessionID != nil || session.row != nil {
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            }
        }
        .fitnessCard()
        .accessibilityElement(children: .combine)
    }

    private var strainText: String? {
        guard let strain = session.row?.strain, strain > 0 else { return nil }
        return String(format: "%.1f", locale: AppLanguage.activeLocale, strain)
    }

    /// The session's strain, on the foot of its icon. One line at every text size: "100.0" stays just wider than the
    /// icon at the largest size it grows to, inside the gap before the words.
    @ViewBuilder
    private var strainBadge: some View {
        if let figure = strainText {
            Text(verbatim: figure)
                .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(NoopThemeFill(), in: Capsule())
                .overlay(Capsule().strokeBorder(NoopHTMLColor.volt.opacity(0.5), lineWidth: 0.6))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .offset(y: 7)
                .accessibilityLabel(Text("Strain \(figure)"))
        }
    }

    private func chip(_ symbol: String, _ text: String, tint: Color = NoopHTMLColor.copy) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(tint)
            Text(text.noopLocalized).noopCardFont(.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft).monospacedDigit()
        }
    }

    private var when: String {
        showsDate
            ? session.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
            : session.start.formatted(date: .omitted, time: .shortened)
    }

    /// The sport whose icon a session shows. A lift's title is its routine ("Push day"), so lifts use the
    /// strength figure; every other session names its sport.
    static func sport(_ session: NoopFitnessSession) -> String {
        session.kind == .strength ? NoopSportIcon.strength : session.title
    }

    /// Two colours across Fitness, the same on the strip, the rows and the calendar: weights are green
    /// (volt), cardio and every other sport Aura blue. The icon tells the sports apart.
    static func tint(_ session: NoopFitnessSession) -> Color {
        session.kind == .strength ? NoopHTMLColor.volt : NoopHTMLColor.blueLight
    }
}

struct NoopFitnessRoutineCard: View {
    let routine: NoopFitnessSnapshot.Routine
    let action: () -> Void
    /// Today's tiles start the routine from here; Fitness opens it first.
    var start: (() -> Void)? = nil
    @Environment(\.noopNeon) private var neon

    var body: some View {
        Button(action: action) {
            if neon != nil { NoopFitnessNeonRoutine(name: routine.name.noopLocalized, detail: detail, start: start) } else { card }
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private var detail: String {
        "\(String(localized: "\(routine.exercises) exercises")) · \(String(localized: "\(routine.sets) sets"))"
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 4) {
            NoopSportIcon(sport: NoopSportIcon.strength, size: 18, color: NoopHTMLColor.volt)
                .padding(.bottom, 22)
            Text("Strength")
                .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.volt)
            Text(routine.name.noopLocalized)
                .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .lineLimit(1).minimumScaleFactor(0.85)
            Text(detail)
                .noopCardFont(.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
            if let start { NoopRoutineStart(name: routine.name, action: start) }
        }
        .frame(width: 168, alignment: .leading)
        .fitnessCard()
    }
}

struct NoopFitnessEmptyCard: View {
    let title: String
    let line: String

    @Environment(\.noopNeon) private var neon

    var body: some View {
        if let neon {
            NoopNeonTile(title: title.noopLocalized, figure: "—", topic: neon, word: line.noopLocalized)
        } else {
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
            Text("No readings yet").noopCardFont(.title(NoopType.title3)).foregroundStyle(.noopCardFaint)
            Text(line.noopLocalized).noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
            Spacer(minLength: 0)
        }
        .modifier(NoopFitnessCardHeight())
        .fitnessCard()
    }
}

// MARK: Training load

extension AcuteChronicLoad.Status {
    var title: String {
        switch self {
        case .calibrating: "Calibrating"
        case .detraining: "Detraining"
        case .maintaining: "Maintaining"
        case .productive: "Productive"
        case .fatigued: "Fatigued"
        }
    }

    var color: Color {
        switch self {
        case .calibrating: NoopHTMLColor.copy
        case .detraining: NoopHTMLColor.night
        case .maintaining: NoopHTMLColor.blueLight
        case .productive: NoopHTMLColor.green
        case .fatigued: NoopHTMLColor.warm
        }
    }
}

struct NoopFitnessLoadCard: View {
    let title: String
    let reading: AcuteChronicLoad.Reading
    let decimals: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
            Text(reading.status.title.noopLocalized)
                .noopCardFont(.title(NoopType.title3))
                .foregroundStyle(reading.status.color)
            NoopFitnessGauge(reading: reading, decimals: decimals)
                .noopInGlow { glowRing }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(reading.acute > 0 ? Text("This week's load \(fmt(reading.acute))") : Text("No load this week"))
                .frame(height: 118)
                .padding(.top, 8)
            // Calibrating has no baseline yet, so its optimal band is 0–0: say what it is waiting for instead.
            Text(reading.status == .calibrating ? "Needs a few weeks of sessions"
                 : String(localized: "Optimal \(fmt(reading.optimal.lowerBound))–\(fmt(reading.optimal.upperBound))"))
                .noopCardFont(.sans(NoopType.caption))
                .multilineTextAlignment(.center)
                .foregroundStyle(NoopHTMLColor.copy)
                .frame(maxWidth: .infinity)
        }
        .fitnessCard()
    }

    private var glowRing: some View {
        let top = max(reading.gaugeMax, 0.0001), low = min(1, max(0, reading.optimal.lowerBound / top))
        return NoopGlowLoadRing(figure: reading.acute > 0 ? fmt(reading.acute) : "—", fill: min(1, max(0, reading.acute / top)),
                                band: reading.status == .calibrating ? nil : low...max(low, min(1, reading.optimal.upperBound / top)),
                                color: reading.status.color)
    }

    private func fmt(_ v: Double) -> String { String(format: "%.\(decimals)f", locale: AppLanguage.activeLocale, v) }
}

/// A 270° gauge: the track, the optimal band in green, and the current acute load as a dot.
struct NoopFitnessGauge: View {
    let reading: AcuteChronicLoad.Reading
    let decimals: Int

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height * 1.15)
            let r = size / 2 - 8
            let c = CGPoint(x: geo.size.width / 2, y: r + 8)
            let top = max(reading.gaugeMax, 0.0001)
            let f = { (v: Double) in min(1, max(0, v / top)) }
            ZStack {
                arc(c, r, 0, 1).stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                if reading.status != .calibrating {
                    arc(c, r, f(reading.optimal.lowerBound), f(reading.optimal.upperBound))
                        .stroke(NoopHTMLColor.green.opacity(0.55), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                }
                arc(c, r, 0, f(reading.acute))
                    .stroke(reading.status.color.opacity(0.9), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                if reading.acute > 0 {
                    let a = angle(f(reading.acute))
                    Circle()
                        .fill(NoopHTMLColor.ink)
                        .frame(width: 11, height: 11)
                        .position(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                }
                Text(reading.acute > 0 ? String(format: "%.\(decimals)f", locale: AppLanguage.activeLocale, reading.acute) : "—")
                    .noopCardFont(.outfit(NoopType.title2))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .position(c)
            }
        }
    }

    private func angle(_ f: Double) -> Double { (135 + 270 * f) * .pi / 180 }

    private func arc(_ c: CGPoint, _ r: CGFloat, _ a: Double, _ b: Double) -> Path {
        var p = Path()
        p.addArc(center: c, radius: r, startAngle: .radians(angle(a)), endAngle: .radians(angle(b)), clockwise: false)
        return p
    }
}

// MARK: Running totals

struct NoopFitnessTotalCard: View {
    let title: String
    let value: String
    let caption: String
    let series: PeriodTotals.Series
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.copy).lineLimit(1).minimumScaleFactor(0.85)
            Text(value.noopLocalized).noopCardFont(.outfit(NoopType.title3)).foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                .lineLimit(1).minimumScaleFactor(0.7)
                .noopGlowFigure(value.noopLocalized)
            Text(caption.noopLocalized).noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
            NoopFitnessCumulativeChart(series: series, tint: tint)
                .noopInGlow { NoopGlowLine(values: series.current, before: series.previous, floor: 0) }
                .frame(height: 46)
                .padding(.top, 12)
        }
        .modifier(NoopFitnessCardHeight())
        .fitnessCard()
    }
}

/// This period against the one before it, both as running totals: the previous period in grey.
struct NoopFitnessCumulativeChart: View {
    let series: PeriodTotals.Series
    let tint: Color

    var body: some View { chartBody.noopChartZoom() }

    @ViewBuilder private var chartBody: some View {
        GeometryReader { geo in
            let top = max(series.total, series.previousTotal, 0.0001)
            ZStack {
                line(series.previous, top: top, in: geo.size)
                    .stroke(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                line(series.current, top: top, in: geo.size)
                    .stroke(NoopOutlineInk(tint), style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
                if let last = series.current.last {
                    Circle().fill(NoopOutlineInk(tint)).frame(width: 7, height: 7)
                        .position(x: geo.size.width, y: geo.size.height * (1 - last / top))
                }
            }
        }
    }

    private func line(_ values: [Double], top: Double, in size: CGSize) -> Path {
        var p = Path()
        guard values.count > 1 else { return p }
        for (i, v) in values.enumerated() {
            let pt = CGPoint(x: size.width * Double(i) / Double(values.count - 1), y: size.height * (1 - v / top))
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        return p
    }
}

/// A plain line from the lowest reading to the highest, for values that are levels rather than totals.
struct NoopFitnessLineChart: View {
    let values: [Double]
    let tint: Color

    var body: some View { chartBody.noopChartZoom() }

    @ViewBuilder private var chartBody: some View {
        GeometryReader { geo in
            let lo = values.min() ?? 0, hi = values.max() ?? 1
            let span = max(hi - lo, 0.0001)
            let y = { (v: Double) in geo.size.height * (1 - (v - lo) / span) }
            ZStack {
                Path { p in
                    for (i, v) in values.enumerated() {
                        let pt = CGPoint(x: geo.size.width * Double(i) / Double(max(1, values.count - 1)), y: y(v))
                        i == 0 ? p.move(to: pt) : p.addLine(to: pt)
                    }
                }
                .stroke(NoopOutlineInk(tint), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                if let last = values.last {
                    Circle().fill(NoopOutlineInk(tint)).frame(width: 7, height: 7).position(x: geo.size.width, y: y(last))
                }
            }
        }
        .clipped()
    }
}

// MARK: VO₂ max, recovery, focus, zones

struct NoopFitnessVO2Card: View {
    let readings: [(date: Date, value: Double)]

    var body: some View {
        if let last = readings.last {
            VStack(alignment: .leading, spacing: 2) {
                Text("VO₂ max").noopCardFont(.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                Text(String(format: "%.1f", locale: AppLanguage.activeLocale, last.value)).noopCardFont(.outfit(NoopType.title3)).foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                    .noopGlowFigure(String(format: "%.1f", locale: AppLanguage.activeLocale, last.value))
                Text("ml/kg/min · from Health").noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                NoopFitnessLineChart(values: Self.weekly(readings).map(\.value), tint: NoopHTMLColor.green)
                    .noopInGlow { NoopGlowLine(values: Self.weekly(readings).map(\.value)) }
                    .frame(height: 46)
                    .padding(.top, 12)
            }
            .modifier(NoopFitnessCardHeight())
            .fitnessCard()
        } else {
            NoopFitnessEmptyCard(title: "VO₂ max", line: "Comes from Apple Health")
        }
    }

    /// One mean per week over the last half year: daily estimates jump by a point or more from walk
    /// to walk, which drew as noise rather than a trend.
    static func weekly(_ readings: [(date: Date, value: Double)]) -> [(date: Date, value: Double)] {
        let cal = Calendar.current
        let from = cal.date(byAdding: .weekOfYear, value: -26, to: Date()) ?? .distantPast
        var weeks: [(Date, [Double])] = []
        for r in readings where r.date >= from {
            let w = cal.dateInterval(of: .weekOfYear, for: r.date)?.start ?? r.date
            if weeks.last?.0 == w { weeks[weeks.count - 1].1.append(r.value) } else { weeks.append((w, [r.value])) }
        }
        return weeks.map { ($0.0, $0.1.reduce(0, +) / Double($0.1.count)) }
    }

    static func voice(_ readings: [(date: Date, value: Double)]) -> NoopChartVoice {
        NoopChartVoice(title: String(localized: "VO₂ max"), dated: weekly(readings), value: NoopFitnessFormat.one)
    }
}

struct NoopFitnessRecoveryCard: View {
    let reading: (date: Date, drop: Double)?

    @Environment(\.noopNeon) private var neon

    var body: some View {
        if let reading, let neon {
            NoopNeonTile(title: String(localized: "Heart rate recovery"), figure: String(localized: "\(Int(reading.drop.rounded())) bpm"), topic: neon,
                         word: "\(band(reading.drop).noopLocalized) · \(String(localized: "in the first minute"))",
                         detail: reading.date.formatted(date: .abbreviated, time: .omitted))
        } else if let reading {
            VStack(alignment: .leading, spacing: 2) {
                Text("Heart rate recovery").noopCardFont(.sans(NoopType.footnote, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.copy).lineLimit(1).minimumScaleFactor(0.85)
                Text("\(Int(reading.drop.rounded())) bpm").noopCardFont(.outfit(NoopType.title3)).foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                    .noopGlowFigure(String(localized: "\(Int(reading.drop.rounded())) bpm"))
                Text("in the first minute").noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                Text(band(reading.drop))
                    .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(reading.drop >= 20 ? NoopHTMLColor.green : NoopHTMLColor.warm)
                    .padding(.top, 14)
                Text(reading.date.formatted(date: .abbreviated, time: .omitted))
                    .noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
            }
            .modifier(NoopFitnessCardHeight())
            .fitnessCard()
        } else {
            NoopFitnessEmptyCard(title: "Heart rate recovery", line: "Needs heart rate after a session")
        }
    }

    /// Under 12 bpm is the clinical flag (Cole et al. 1999); the rest are the usual training bands.
    private func band(_ drop: Double) -> String {
        drop < 12 ? "Low" : drop < 20 ? "Fair" : drop < 30 ? "Good" : "Excellent"
    }
}

struct NoopFitnessFocusCard: View {
    let breakdown: CardioFocus.Breakdown

    var body: some View {
        if let dominant = breakdown.dominant {
            VStack(alignment: .leading, spacing: 2) {
                Text("Cardio focus").noopCardFont(.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                Text("\(Int(((breakdown.shares[dominant] ?? 0) * 100).rounded()))%")
                    .noopCardFont(.outfit(NoopType.title3)).foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                    .noopGlowFigure("\(Int(((breakdown.shares[dominant] ?? 0) * 100).rounded()))%")
                Text(dominant.title.noopLocalized).noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(color(dominant))
                VStack(spacing: 6) {
                    ForEach(CardioFocus.Band.allCases, id: \.self) { b in
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                NoopBarFill(Color.white.opacity(0.06))
                                NoopBarFill(color(b))
                                    .frame(width: max(0, g.size.width * (breakdown.shares[b] ?? 0)))
                            }
                        }
                        .frame(height: 7)
                        .noopInGlow { NoopGlowDotLine(fill: breakdown.shares[b] ?? 0, color: color(b)) }
                    }
                }
                .padding(.top, 12)
            }
            .modifier(NoopFitnessCardHeight())
            .fitnessCard()
        } else {
            NoopFitnessEmptyCard(title: "Cardio focus", line: "Needs heart rate in a session")
        }
    }

    private func color(_ b: CardioFocus.Band) -> Color {
        switch b {
        case .lowAerobic: NoopHTMLColor.blueLight
        case .highAerobic: NoopHTMLColor.warm
        case .anaerobic: NoopHTMLColor.red
        }
    }
}

struct NoopFitnessZonesCard: View {
    let minutes: [Double]
    let names: [String]

    @Environment(\.noopNeon) private var neon

    var body: some View {
        let colors = Self.colors(neon)
        if let topIndex = minutes.indices.max(by: { minutes[$0] < minutes[$1] }), minutes[topIndex] > 0 {
            VStack(alignment: .leading, spacing: 2) {
                Text("Heart rate zones").noopCardFont(.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                Text(names[safe: topIndex]).noopCardFont(.title(NoopType.title3)).foregroundStyle(NoopHTMLColor.ink)
                Text(NoopFitnessHome.duration(minutes[topIndex] * 60))
                    .noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(colors[topIndex])
                HStack(alignment: .bottom, spacing: 5) {
                    let top = minutes.max() ?? 1
                    ForEach(minutes.indices, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(colors[i])
                            .frame(height: max(3, 46 * minutes[i] / top))
                    }
                }
                .frame(height: 46, alignment: .bottom)
                .padding(.top, 12)
            }
            .modifier(NoopFitnessCardHeight())
            .fitnessCard()
        } else {
            NoopFitnessEmptyCard(title: "Heart rate zones", line: "Needs heart rate in a session")
        }
    }

    static let colors: [Color] = [Color(hex: 0x4A6B7C), NoopHTMLColor.blueLight, NoopHTMLColor.blue,
                                  NoopHTMLColor.warm, NoopHTMLColor.amber]
}

private extension Array where Element == String {
    subscript(safe i: Int) -> String { indices.contains(i) ? self[i] : "" }
}

// MARK: Muscle freshness

struct NoopFitnessFreshnessCard: View {
    let readings: [MuscleFreshness.Reading]

    var body: some View {
        let sorted = readings.sorted { $0.percent < $1.percent }
        let shown = Array(sorted.prefix(6))
        let tracked = readings.filter { !$0.untracked }
        // Only muscles with three training days have a reading worth calling ready or tired; the rest are
        // still a guess from a set or two, so they are counted as learning and drawn grey.
        let calibrated = tracked.filter { $0.status != .calibrating }
        let learning = tracked.count - calibrated.count
        let tired = calibrated.filter { $0.status == .fatigued || $0.status == .depleted }.count
        let ready = MuscleFreshness.readyWhileOthersRecover(readings)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Muscle freshness").noopCardFont(.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                    Text(tracked.isEmpty ? "Log a lift to see it"
                         : calibrated.isEmpty ? "Still calibrating your muscles"
                         : tired == 0 ? String(localized: "Everything is ready") : String(localized: "\(tired) still recovering"))
                        .noopCardFont(.title(NoopType.title3)).foregroundStyle(NoopHTMLColor.ink)
                    // What can be trained today while the rest recovers: named when there are few, counted otherwise.
                    if !ready.isEmpty {
                        Text(ready.count <= 3
                             ? String(localized: "Ready to train: \(ready.map { $0.title.noopLocalized }.formatted(.list(type: .and).locale(AppLanguage.activeLocale)))")
                             : String(localized: "\(ready.count) other muscle groups are ready to train"))
                            .noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.green)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if learning > 0 {
                        Text("\(learning) muscles still calibrating. Estimated from the sets and cardio you log, it settles after three training days.")
                            .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 14) {
                ForEach(shown, id: \.group) { r in
                    let tint = Self.color(r.status)
                    HStack(spacing: 10) {
                        NoopFitnessMuscleThumb(group: r.group, tint: tint)
                            .frame(width: 30, height: 46)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(r.group.title.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                                .lineLimit(1).minimumScaleFactor(0.85)
                            Text(r.untracked ? String(localized: "No readings yet") : "\(Int(r.percent.rounded()))%").noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(tint)
                            NoopFitnessDotMeter(percent: r.untracked ? 0 : r.percent, color: tint)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .fitnessCard()
    }

    static func color(_ s: MuscleFreshness.Status) -> Color {
        switch s {
        case .recovered: NoopHTMLColor.green
        case .fatigued: NoopHTMLColor.warm
        case .depleted: NoopHTMLColor.red
        case .calibrating: NoopHTMLColor.copy
        }
    }
}

/// Ten dots, filled up to the reading, the last filled one solid.
struct NoopFitnessDotMeter: View {
    let percent: Double
    let color: Color

    var body: some View {
        let filled = percent <= 0 ? 0 : max(1, Int((percent / 10).rounded()))
        HStack(spacing: 4) {
            ForEach(0..<10, id: \.self) { i in
                Capsule()
                    .fill(i < filled ? color.opacity(i == filled - 1 ? 1 : 0.35) : Color.white.opacity(0.06))
                    .frame(width: 8, height: 11)
            }
        }
    }
}
// MARK: - Totals

/// Every session over a period the wearer picks, added up: how many, how long, how far, how many days
/// went untrained, and which activities the time went to. Taken from the old Effort "Every session"
/// page; the per-session list is the calendar's job, so it is not repeated here.
struct NoopFitnessTotalsCard: View {
    let sessions: [NoopFitnessSession]
    let workouts: [NoopFitnessHistory.Workout]
    let now: Date

    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    @State private var days = 30

    private var units: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceSystemRaw)
    }

    var body: some View {
        let cal = Calendar.current
        let from = cal.date(byAdding: .day, value: -(days - 1), to: cal.startOfDay(for: now)) ?? now
        let shown = sessions.filter { $0.start >= from && $0.start <= now }
        let seconds = shown.reduce(0) { $0 + $1.durationS }
        let meters = workouts.filter { $0.start >= from && $0.start <= now }.compactMap(\.distanceM).reduce(0, +)
        let trained = Set(shown.map { cal.startOfDay(for: $0.start) }).count
        let byTitle = Dictionary(grouping: shown, by: \.title)
            .map { (title: $0.key, count: $0.value.count, seconds: $0.value.reduce(0) { $0 + $1.durationS }) }
            .sorted { $0.seconds > $1.seconds }
        let top = max(1, byTitle.first?.seconds ?? 1)
        return VStack(alignment: .leading, spacing: 14) {
            NoopTabs(options: [("7 days", 7), ("30 days", 30), ("90 days", 90), ("Year", 365)], selection: $days)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                tile("\(shown.count)", shown.count == 1 ? "session" : "sessions").noopFitnessTopic(.training)
                tile(NoopFitnessHome.duration(seconds), "active").noopFitnessTopic(.cardio)
                tile(meters > 0 ? UnitFormatter.distanceFromMeters(meters, system: units) : "—", "covered").noopFitnessTopic(.gear)
                tile("\(max(0, days - trained))", String(localized: "of \(days) days without training")).noopFitnessTopic(.rest)
            }
            if !byTitle.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Where the time went").noopCardFont(.sans(NoopType.footnote, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.copy)
                    ForEach(byTitle.prefix(6), id: \.title) { row in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(row.title.noopLocalized).noopCardFont(.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                                Spacer()
                                Text(NoopFitnessHome.duration(row.seconds)).noopCardFont(.sans(NoopType.subhead))
                                    .foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
                            }
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    NoopBarFill(Color.white.opacity(0.06))
                                    NoopBarFill(NoopOutlineInk(NoopHTMLColor.blueLight)).frame(width: max(8, g.size.width * row.seconds / top))
                                }
                            }
                            .frame(height: 6)
                            .noopInGlow { NoopGlowDotLine(fill: row.seconds / top, color: NoopGlowTopic.move.bright) }
                            Text("\(row.count) sessions · \(NoopFitnessHome.duration(row.seconds / Double(row.count))) each")
                                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        }
                    }
                }
                .fitnessCard()
            }
        }
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value.noopLocalized).noopCardFont(.outfit(NoopType.title2, weight: .medium)).foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                .noopGlowFigure(value.noopLocalized, pitch: 4)
            Text(label.noopLocalized).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
        }
        .fitnessCard()
    }
}

// MARK: - Suggested session

// MARK: - Effort, last seven days

/// Each of the past seven days' Effort as a bar, today last. Taken from the old Effort "Today's
/// session" page.
struct NoopFitnessEffortWeek: View {
    @Environment(Repository.self) private var repo

    var body: some View {
        let cal = Calendar.current
        let today = NoopCycleDay.date(NoopCycleDay.today(repo)) ?? cal.startOfDay(for: Date())
        let byDay = Dictionary(repo.days.map { ($0.day, $0.strain) }, uniquingKeysWith: { a, _ in a })
        let weekday = Date.FormatStyle().weekday(.abbreviated)
        let days: [(label: String, value: Double)] = (0..<7).reversed().compactMap { back in
            cal.date(byAdding: .day, value: -back, to: today).map {
                ($0.formatted(weekday), (byDay[Repository.localDayKey($0)] ?? nil) ?? 0)
            }
        }
        let total = days.map(\.value).reduce(0, +)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(noopStrainText(total)) in total").noopCardFont(.sans(NoopType.footnote, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                Spacer()
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(days.indices, id: \.self) { i in
                    let v = days[i].value
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(NoopOutlineInk(v > 78 ? NoopHTMLColor.warm : v <= 0 ? Color.white.opacity(0.07) : NoopHTMLColor.blueLight.opacity(0.6),
                                             v > 78 ? NoopHTMLColor.warm : v <= 0 ? Color.white.opacity(0.07) : nil))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(3, CGFloat(min(100, v)) / 100 * 62))
                }
            }
            .frame(height: 62, alignment: .bottom)
            .noopInGlow { glowBars(byDay, count: days.count, today: today) }
            .noopChartVoice(String(localized: "Strain, last seven days")) {
                NoopChartVoice(title: String(localized: "Strain, last seven days"),
                               points: days.enumerated().map { (x: Double($0.offset), y: $0.element.value) },
                               value: { noopStrainText($0) }) { days[min(max(0, Int($0.rounded())), days.count - 1)].label }
            }
            HStack(spacing: 6) {
                ForEach(days.indices, id: \.self) { i in
                    Text(days[i].label)
                        .noopCardFont(.sans(NoopType.eyebrow, weight: i == days.count - 1 ? .semibold : .regular))
                        .foregroundStyle(NoopOutlineInk(i == days.count - 1 ? NoopHTMLColor.blueLight : NoopHTMLColor.faint, i == days.count - 1 ? nil : NoopHTMLColor.faint))
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        }
        .fitnessCard()
    }

    /// The same week in Glow: a day without a Strain is a grey dot, today is lime.
    private func glowBars(_ byDay: [String: Double?], count: Int, today: Date) -> some View {
        NoopGlowBars(bars: (0..<count).map { i in
            let date = Calendar.current.date(byAdding: .day, value: i - count + 1, to: today)
            return NoopGlowBar(id: i, value: date.flatMap { byDay[Repository.localDayKey($0)] ?? nil }, isNow: i == count - 1,
                               dots: Color(hex: NoopThemeRecipe.glance.scores.strain))
        }, height: 62)
    }
}

#endif
