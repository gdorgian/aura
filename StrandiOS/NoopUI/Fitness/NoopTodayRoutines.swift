#if os(iOS)
import SwiftUI
import StrandTraining

/// Today's Routines card: which routine stands first and why, and the order of the rest.
struct NoopTodayRoutines: Equatable {
    enum Lead: Equatable {
        case planned(String), next(String), done(String)
        /// Nothing planned today while other days are: the next planned routine and its day.
        case rest(name: String, date: Date)
    }
    var lead: Lead?
    var others: [String]

    /// The day's plan wins over the rotation, as on Fitness; a day the calendar leaves free is a rest day.
    init(routines: [NoopFitnessSnapshot.Routine], plans: [RoutineScheduleEntry], order: [String], now: Date = Date()) {
        let cal = Calendar.current, ids = routines.map(\.id), existing = Set(ids)
        let lastDone = Dictionary(routines.compactMap { r in r.lastDone.map { (r.id, $0) } }, uniquingKeysWith: max)
        func today(_ id: String) -> Bool {
            lastDone[id].map { cal.isDate(Date(timeIntervalSince1970: Double($0)), inSameDayAs: now) } ?? false
        }
        let mine = plans.filter { existing.contains($0.routineID) }.sorted { $0.date < $1.date }
        let coming = mine.first { cal.startOfDay(for: $0.date) > cal.startOfDay(for: now) }
        if let plan = mine.first(where: { cal.isDate($0.date, inSameDayAs: now) && !today($0.routineID) }) {
            lead = .planned(plan.routineID)
        } else if let done = ids.filter(today).max(by: { (lastDone[$0] ?? 0) < (lastDone[$1] ?? 0) }) {
            lead = .done(done)
        } else if let coming, let routine = routines.first(where: { $0.id == coming.routineID }) {
            lead = .rest(name: routine.name, date: coming.date)
        } else if let next = RoutineRotation.next(order: order, existing: existing, lastDone: lastDone) {
            lead = .next(next)
        }
        // The rotation's order, then the last edited. The one shown large is left out; the one already done goes last.
        let turns = order.filter(existing.contains)
        others = turns + ids.filter { !turns.contains($0) }
        switch lead {
        case .planned(let id), .next(let id): others.removeAll { $0 == id }
        case .done(let id): others = others.filter { $0 != id } + [id]
        case .rest, nil: break
        }
    }
}

struct NoopTodayRoutinesCard: View {
    let navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    @Environment(AppModel.self) private var app
    @Environment(LiftSessionController.self) private var live
    @Environment(NoopFitnessSettings.self) private var fitness
    /// A routine made or done on another page is here on the way back.
    @Environment(\.noopVisits) private var visits
    @AppStorage(NoopFitnessRotationStore.key) private var rotation = ""
    @State private var routines: [NoopFitnessSnapshot.Routine]?
    @State private var refusal: NoopRunningSession?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NoopBorrowedTitle(title: "Routines") { navigation.push(.fitness) }
            if let routines {
                if routines.isEmpty { empty } else { VStack(spacing: NoopSpace.cardGap) { filled(routines) } }
            } else {
                Color.clear.frame(height: 150)
            }
            if let refusal {
                Text("\(refusal.name) is still running. Finish it before starting another session.")
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.warm)
                    .padding(.top, NoopSpace.s)
                    .transition(.opacity)
            }
        }
        .noopFrontTask(id: "\(repo.refreshSeq)|\(navigation.workoutRevision)|\(visits)|\(Repository.localDayKey(Date()))") {
            var read = await NoopLogActivity.routines(repo: repo)
            let last = await NoopLogActivity.lastRuns(repo: repo)
            for i in read.indices { read[i].lastDone = last[read[i].id] }
            if routines == nil { routines = read } else { noopWithAnimation(NoopMotion.swap) { routines = read } }
            refusal = nil
        }
    }

    private var empty: some View {
        Button {
            navigation.fitnessRoutineID = nil
            navigation.push(.fitnessRoutineEdit)
        } label: {
            HStack(spacing: NoopSpace.s) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Make your first routine").noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("Build a routine to start it in one tap and plan it on the calendar.")
                        .noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "plus.circle.fill").font(.system(size: 22)).foregroundStyle(.noopAct(NoopHTMLColor.volt))
            }
            .padding(NoopSpace.cardPadding)
            .modifier(NoopFitnessDashed())
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    @ViewBuilder private func filled(_ routines: [NoopFitnessSnapshot.Routine]) -> some View {
        let today = NoopTodayRoutines(routines: routines, plans: fitness.plans, order: NoopFitnessRotationStore.decode(rotation))
        let byID = Dictionary(routines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        switch today.lead {
        case .planned(let id): if let r = byID[id] { lead(r, word: String(localized: "Planned for today"), starts: true) }
        case .next(let id): if let r = byID[id] { lead(r, word: String(localized: "Next in your rotation"), starts: true) }
        case .done(let id): if let r = byID[id] { lead(r, word: String(localized: "Done today"), starts: false) }
        case let .rest(name, date): rest(name, date)
        case nil: EmptyView()
        }
        if !today.others.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: NoopSpace.cardGap) {
                    ForEach(today.others.compactMap { byID[$0] }) { r in
                        NoopFitnessRoutineCard(routine: r, action: { open(r) }, start: { start(r) })
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .scrollClipDisabled()
            .noopRowFade(bleed: NoopSpace.gutter)
        }
    }

    private func lead(_ r: NoopFitnessSnapshot.Routine, word: String, starts: Bool) -> some View {
        Button { open(r) } label: {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                Label { Text(verbatim: word.noopCaps) } icon: {
                    Image(systemName: starts ? "calendar" : "checkmark.circle.fill")
                }
                .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1)
                .foregroundStyle(NoopHTMLColor.volt)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: r.name.noopLocalized).noopCardFont(.title(NoopType.title2, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink).lineLimit(2).multilineTextAlignment(.leading)
                    Text("\(String(localized: "\(r.exercises) exercises")) · \(String(localized: "\(r.sets) sets"))")
                        .noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                }
                if starts { NoopRoutineStart(name: r.name, wide: true) { start(r) } }
            }
            .fitnessCard()
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private func rest(_ name: String, _ date: Date) -> some View {
        HStack(spacing: NoopSpace.s) {
            NoopCanonicalGlyph(name: .moon, size: 18, color: NoopHTMLColor.copy)
                .frame(width: 38, height: 38)
                .background(Color.white.opacity(0.05), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text("Rest day").noopCardFont(.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                Text("Next: \(name.noopLocalized), \(NoopDateFormatters.template("EEEEdMMM").string(from: date))")
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            Spacer(minLength: 0)
        }
        .padding(NoopSpace.cardPadding)
        .modifier(NoopFitnessDashed())
        .noopFitnessTopic(.rest)
        .accessibilityElement(children: .combine)
    }

    private func open(_ r: NoopFitnessSnapshot.Routine) {
        navigation.fitnessRoutineID = r.id
        navigation.push(.fitnessRoutine)
    }

    private func start(_ r: NoopFitnessSnapshot.Routine) {
        Task {
            let blocked = await NoopFitnessRoutineStarter.start(routineID: r.id, repo: repo, live: live, app: app, navigation: navigation)
            noopWithAnimation(NoopMotion.swap) { refusal = blocked }
        }
    }
}

/// Start on a routine: across the large card, or at the foot of a tile.
struct NoopRoutineStart: View {
    let name: String
    var wide = false
    let action: () -> Void
    @Environment(\.noopTheme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                Text("Start").noopCardFont(.sans(NoopType.subhead, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(theme.main?.ink ?? NoopHTMLColor.canvas)
            .padding(.horizontal, NoopSpace.m)
            .frame(maxWidth: wide ? .infinity : nil).frame(height: wide ? 44 : 34)
            .background(theme.main?.fill ?? NoopHTMLColor.volt, in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel("Start \(name)")
    }
}
#endif
