#if os(iOS)
import SwiftUI
import StrandFitness
import StrandAnalytics
import UniformTypeIdentifiers
import Security
import WhoopStore
import StrandImport
import StrandTraining

// MARK: - lift-program

// MARK: - lift-detail

struct NoopLiftDetailScreen: View {
    var navigation: NoopNavigation
    let flow: NoopLiftFlowModel
    /// Opened over Fitness as a sheet (23 Oct 2026), like every other session, instead of as a page.
    var asSheet = false
    @Environment(\.dismiss) private var dismiss
    @Environment(Repository.self) private var repo
    @Environment(AppModel.self) private var model
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue

    private var units: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }
    private var record: LiftSessionRow? {
        flow.selectedSession ?? (nil)
    }
    private var sets: [LiftSetRow] {
        flow.sessionSets
    }
    private var working: [LiftSetRow] { sets.filter { !$0.isWarmup } }
    private var volume: Double { working.compactMap(\.volumeKg).reduce(0, +) }
    private var heaviest: LiftSetRow? { working.filter { $0.weightKg != nil }.max { ($0.weightKg ?? 0) < ($1.weightKg ?? 0) } }

    @State private var records: [NoopLiftRecord] = []
    /// This session against the last one of the same exercises, or nil when nothing is notable.
    @State private var perspective: NoopSessionPerspective?
    /// What to lift next time, one line per exercise; only for the newest session (`loadNextTime`).
    @State private var nextTime: [NoopLiftNextLine] = []
    /// Opened straight after saving: the hero's ring closes once.
    @State private var celebrating = false
    @State private var rating = false
    @State private var newRpe = 6.0
    @State private var insightsFor: NoopFitnessExerciseChoice?

    @State private var matched: WorkoutRow?
    @State private var confirmDelete = false

    var body: some View {
        Group {
            if asSheet {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        content
                    }
                    .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 28)
                }
                .noopSheetHeader {
                    NoopSheetHeader(title: "Workout") { dismiss() }
                }
                .background { NoopActivityBackdrop(tint: NoopHTMLColor.volt) }
            } else {
                // A split window (the iPhone Duo open): the session and its details before the fold, kept in view, the
                // exercises and the rest after it.
                NoopScreen(topInset: 56, columns: true) {
                    NoopSpreadStack(spacing: 14) {
                        NoopLiftBackHeader(label: navigation.liftDetailReturnRoute == .history ? "Everything you logged" : navigation.liftDetailReturnRoute.screenTitle) {
                            navigation.back(or: navigation.liftDetailReturnRoute)
                        }
                        leadRows
                    } content: {
                        restRows
                    }
                }
            }
        }
        .task { await load(); await loadNextTime(); await loadMatched() }
        .sheet(item: $insightsFor) { choice in
            NoopFitnessExerciseDetail(choice: choice, initialTab: .records).noopSheet()
        }
        .sheet(isPresented: $rating) {
            NoopLiftEffortSheet(rating: $newRpe) {
                rating = false
                Task { await saveRpe() }
            }
            .noopSheet()
        }
        .confirmationDialog("Delete this session?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await deleteSession() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This removes it and every set in it from your record.") }
    }

    /// The lift, its sets and the workout row it saved, so Fitness and Effort stop counting it.
    private func deleteSession() async {
        guard let record, true, let store = await repo.storeHandle() else { return }
        // The workout row goes first: if the lift's delete then fails, the lift is still here to delete
        // again. The other order could strand an imported workout row that only this screen removes.
        do {
            if let matched {
                if WorkoutSource.classify(matched.source) == .lifting {
                    // An imported lift's summary row lives in the import namespace, which deleteWorkout leaves alone.
                    _ = try await store.deleteWorkouts(deviceId: LiftingImporter.sourceId, sport: matched.sport,
                                                       from: matched.startTs, to: matched.startTs)
                    repo.hideCopies(Array(matched.merged?.members.dropFirst() ?? []))
                } else {
                    await repo.deleteWorkout(matched)
                }
            }
            _ = try await store.deleteLiftSession(id: record.id)
        } catch {
            NoopToastCenter.shared.show(String(localized: "The session could not be deleted. Try again."),
                                        symbol: "exclamationmark.triangle")
            return
        }
        flow.selectedSession = nil
        NoopFitnessModel.markChanged()
        await repo.refresh()
        if asSheet { dismiss() } else { navigation.back(or: navigation.liftDetailReturnRoute) }
    }

    /// A copy left this session or joined it again: its figures are read afresh and the day is scored again.
    private func sourcesChanged() async {
        NoopFitnessModel.markChanged()
        await loadMatched()
        await repo.refresh()
        await model.intelligence.analyzeRecent()
        NoopFitnessModel.markChanged()
    }

    /// Leaves the sheet first when there is one, so the next screen opens on the page underneath.
    private func open(_ route: NoopRoute) {
        guard asSheet else { navigation.push(route); return }
        dismiss()
        NoopSheetExit.then { navigation.push(route) }
    }

    /// The card "Share" sends: the lift's time, sets, volume and records.
    private func shareContent(_ record: LiftSessionRow) -> NoopShareContent {
        let minutes = max(1, ((record.endTs ?? record.startTs) - record.startTs) / 60)
        var figures: [(value: String, label: String)] = [
            (minutes >= 60 ? NoopDurationText.short(minutes: minutes) : String(localized: "\(minutes) min"), "time"),
            ("\(working.count)", working.count == 1 ? String(localized: "set") : String(localized: "sets")),
        ]
        if volume > 0 {
            figures.append((LiftFormat.shown((LiftFormat.display(fromKilograms: volume, system: units)).rounded()),
                            String(localized: "\(LiftFormat.weightUnit(units)) lifted")))
        }
        if !records.isEmpty { figures.append(("\(records.count)", records.count == 1 ? String(localized: "record") : String(localized: "records"))) }
        return NoopShareContent(symbol: "figure.strengthtraining.traditional", tint: NoopHTMLColor.volt,
                                ink: NoopHTMLColor.voltInk, kind: "Strength training",
                                title: record.programName ?? "A lift", when: detailSubtitle(record), figures: figures,
                                record: records.first.map { AuraShareRecord(what: $0.exercise, kind: $0.title, value: $0.detail) })
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            leadRows
            restRows
        }
    }

    /// The session, its details and its effort.
    @ViewBuilder private var leadRows: some View {
        if let record {
            NoopSessionHero(symbol: "figure.strengthtraining.traditional", kind: "Strength training",
                            title: record.programName ?? "A lift", when: detailSubtitle(record),
                            source: "Aura · recorded live",
                            celebrate: celebrating, share: shareContent(record))
                .onAppear {
                    if navigation.justFinishedLiftID == record.id {
                        celebrating = true
                        navigation.justFinishedLiftID = nil
                    }
                }
            if let perspective { NoopSessionPerspectiveRow(line: perspective, tint: NoopHTMLColor.volt) }
            if !records.isEmpty { recordsStrip }
            NoopSessionHeading(title: "Workout details")
            if let strain = matched?.strain, strain > 0 {
                let e = NoopSessionEffort.describe(strain)
                NoopSessionRingRow(value: e.value, fraction: e.fraction, title: "Strain", line: e.line)
            }
            statsGrid(record)
            NoopSessionHeading(title: "Perceived effort")
            effortCard(record)
        }
    }

    /// Next time, the reflection, the muscles, the exercises and the heart over the session; or, with none, the
    /// way to one, after the fold on a split window so that side is not left empty (Duo review, 17 Dec 2026).
    @ViewBuilder private var restRows: some View {
        if let record {
            if !nextTime.isEmpty {
                NoopSessionHeading(title: "Next time")
                nextTimeCard
            }
            if let words = NoopLiftReflection.text(record.note), words != record.programName {
                NoopSessionHeading(title: "Reflection")
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "text.bubble").font(.system(size: 12, weight: .semibold)).foregroundStyle(NoopHTMLColor.warm)
                    Text(words).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .fitnessCard()
            }
            if !muscleShares.isEmpty {
                NoopSessionHeading(title: "Muscles")
                musclesCard
            }
            NoopSessionHeading(title: "Exercises", subtitle: exercisesLine)
            exerciseTables
            if let end = record.endTs {
                NoopSessionHeart(start: record.startTs, end: end, source: matched?.source ?? "")
            }
            if let matched {
                NoopSessionSources(row: matched, tint: NoopHTMLColor.volt) { Task { await sourcesChanged() } }
            }
        } else {
            NoopLiftTitle(title: "No session selected",
                          subtitle: "Open a lifting session from your history to see what was recorded.")
            NoopLiftActionButton(title: "Open programs") { navigation.replace(with: .liftLibrary) }
        }
    }

    private var exercisesLine: String {
        let n = Set(working.map(\.exercise)).count
        return "\(String(localized: "\(n) exercises")), \(String(localized: "\(working.count) sets"))"
    }

    /// The workout row this lift saved, for the strap's effort, heart rate and energy over the session.
    private func loadMatched() async {
        guard let record else { matched = nil; return }
        let gap = { (r: WorkoutRow) in r.memberStarts.map { abs($0 - record.startTs) }.min() ?? .max }
        let near = { (r: WorkoutRow) in gap(r) <= 180 }
        matched = (await repo.workoutRows(days: 400, reconcileOnly: near)).filter(near).min { gap($0) < gap($1) }
    }

    // MARK: Records

    private var recordsStrip: some View {
        VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
            NoopSectionLabel(records.count == 1 ? String(localized: "A personal record") : String(localized: "\(records.count) personal records"))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(records) { r in
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: r.symbol).font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(r.tint)
                                .frame(width: 30, height: 30).background(r.tint.opacity(0.15), in: Circle())
                            Text(r.exercise.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineLimit(1).minimumScaleFactor(0.85)
                            Text(r.title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                                .lineLimit(1).minimumScaleFactor(0.85)
                            Text(r.detail.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(r.tint).lineLimit(1).minimumScaleFactor(0.85)
                        }
                        .padding(14).frame(width: 168, alignment: .leading)
                        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(r.tint.opacity(0.25), lineWidth: 0.6))
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -20)
        }
    }

    // MARK: Stats

    private func statsGrid(_ record: LiftSessionRow) -> some View {
        let total = record.endTs.map { $0 - record.startTs }
        let active = working.compactMap { s in s.startTs.flatMap { a in s.endTs.map { $0 - a } } }.filter { $0 > 0 }.reduce(0, +)
        let reps = working.compactMap(\.reps).reduce(0, +)
        var items: [NoopSessionFigures.Item] = []
        if active > 0 { items.append(.init(label: "Active duration", value: liftClock(active))) }
        items.append(.init(label: "Total duration", value: total.map { liftClock($0) } ?? "—"))
        items.append(.init(label: "Total reps", value: reps > 0 ? "\(reps)" : "—"))
        items.append(.init(label: "Total weight", value: volume > 0 ? groupedWeight(volume) : "—",
                           unit: volume > 0 ? LiftFormat.weightUnit(units) : nil))
        if let hr = matched?.avgHr { items.append(.init(label: "Avg HR", value: "\(hr)", unit: "bpm")) }
        if let kcal = matched?.energyKcal, kcal > 0 { items.append(.init(label: "Energy", value: Int(kcal.rounded()).formatted(), unit: "kcal")) }
        if let h = heaviest, let w = liftWeight(h.weightKg, system: units) {
            items.append(.init(label: "Heaviest set", value: h.reps.map { "\(w) × \($0)" } ?? w))
        }
        return NoopSessionFigures(items: items)
    }

    // MARK: Effort

    private func effortCard(_ record: LiftSessionRow) -> some View {
        Button {
            newRpe = record.sessionRpe ?? 6
            rating = true
        } label: {
            let rpe = record.sessionRpe
            NoopSessionRingRow(value: rpe.map { "\(Int($0.rounded()))" } ?? "—", fraction: (rpe ?? 0) / 10,
                               title: rpe.map { NoopLiftEffortSheet.word(Int($0.rounded())) } ?? "How hard was it?",
                               line: rpe == nil ? "Not rated yet. Tap to rate it from 1 to 10." : "Your rating, out of 10. Tap to change it.",
                               colors: [NoopHTMLColor.blueLight, Color(hex: 0xF2B45C), effortColor(rpe ?? 0)],
                               chevron: true)
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private func effortColor(_ v: Double) -> Color {
        v < 4 ? NoopHTMLColor.blueLight : v < 7 ? NoopHTMLColor.warm : v < 9 ? NoopHTMLColor.amber : NoopHTMLColor.red
    }

    private func saveRpe() async {
        guard var row = flow.selectedSession, let store = await repo.storeHandle() else { return }
        row.sessionRpe = newRpe.rounded()
        if (try? await store.upsertLiftSessions([row])) != nil {
            flow.selectedSession = row
            NoopFitnessModel.markChanged()
            // The rating is the effort the next-time lines read.
            await loadNextTime()
        } else { NoopToastCenter.shared.show(String(localized: "The rating could not be saved. Try again."), symbol: "exclamationmark.triangle") }
    }

    // MARK: Muscles

    /// Each working set counts in full for its main muscle and half for each helper.
    private var muscleShares: [(muscle: LiftMuscle, share: Double)] {
        var credit: [LiftMuscle: Double] = [:]
        for s in working {
            if let p = s.primaryMuscle { credit[p, default: 0] += 1 }
            for m in s.secondaryMuscles where m != s.primaryMuscle { credit[m, default: 0] += 0.5 }
        }
        let total = credit.values.reduce(0, +)
        guard total > 0 else { return [] }
        // Ties keep one fixed order, so equal muscles never swap places between redraws.
        return credit.map { ($0.key, $0.value / total) }.sorted {
            $0.share != $1.share ? $0.share > $1.share
                : (LiftMuscle.allCases.firstIndex(of: $0.muscle) ?? 0) < (LiftMuscle.allCases.firstIndex(of: $1.muscle) ?? 0)
        }
    }

    private var musclesCard: some View {
        NoopSessionMuscles(shares: Array(muscleShares.prefix(6))) {
            Button { open(.liftMuscles) } label: {
                HStack(spacing: 6) {
                    Text("How sets are credited").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(NoopHTMLColor.copy).frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(NoopPlainHitStyle())
        }
    }

    // MARK: Exercises

    /// A set's count, or its hold time for a timed exercise when the set kept its start and end.
    private static func amount(_ row: LiftSetRow, timed: Bool) -> String {
        if timed, let start = row.startTs, let end = row.endTs, end > start { return liftClock(end - start) }
        guard let reps = row.reps else { return "—" }
        return String(localized: "\(reps) reps")
    }

    private var exerciseTables: some View {
        let order = NSOrderedSet(array: sets.map(\.exercise)).array.compactMap { $0 as? String }
        // Medals off: the record sets lose their trophy, the sets stay.
        let prSets = ProgressMedals.shown() ? Set(records.compactMap(\.setID)) : []
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(order, id: \.self) { exercise in
                let rows = sets.filter { $0.exercise == exercise }
                let choice = NoopFitnessExerciseChoice.lookup(exercise)
                // A plank or a hang is measured by its hold: the set's own time, not a count.
                let timed = choice?.definition.map { [.duration, .distanceDuration].contains($0.mode) } ?? false
                NoopSessionCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Button {
                            insightsFor = .named(exercise, primary: rows.first?.primaryMuscle, secondaries: rows.first?.secondaryMuscles ?? [])
                        } label: {
                        HStack(spacing: 13) {
                            if let choice {
                                NoopExerciseMedia(choice: choice, thumbnail: true, tile: 60)
                            } else {
                                NoopSportIcon(sport: NoopSportIcon.strength, size: 20, color: NoopHTMLColor.volt)
                                    .frame(width: 60, height: 60)
                                    .background(NoopHTMLColor.volt.opacity(0.12), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(exercise.noopLocalized).font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                                let n = rows.filter { !$0.isWarmup }.count
                                Text([choice?.equipment?.split(separator: ",").first.map { String($0).capitalized },
                                      String(localized: "\(n) sets")].compactMap { $0 }.joined(separator: " · "))
                                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.chevronDim)
                        }
                        .contentShape(Rectangle())
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                        .accessibilityHint("Opens this exercise's records and history")
                        HStack(spacing: 8) {
                            Text("SET").lineLimit(1).minimumScaleFactor(0.6).frame(width: 36)
                            Text(LiftFormat.weightUnit(units).uppercased()).frame(maxWidth: .infinity)
                            Text(timed ? "TIME" : "REPS").frame(maxWidth: .infinity)
                            Text("REST").frame(maxWidth: .infinity)
                        }
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(0.8).foregroundStyle(NoopQuietInk())
                        .padding(.top, 4)
                        ForEach(rows, id: \.id) { row in
                            HStack(spacing: 8) {
                                let type = NoopLiftSetType(warmup: row.isWarmup, kind: row.setKind)
                                Text(type.letter ?? "\(rows.prefix { $0.id != row.id }.filter { !$0.isWarmup }.count + 1)")
                                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                                    .foregroundStyle(type.tint ?? NoopHTMLColor.ink)
                                    .frame(width: 36, height: 36).background((type.tint ?? .white).opacity(type.tint == nil ? 0.06 : 0.14), in: Circle())
                                    .accessibilityLabel("\(type.title) set")
                                pill(row.weightKg.map { LiftFormat.shown(LiftFormat.display(fromKilograms: $0, system: units)) } ?? "—")
                                pill(Self.amount(row, timed: timed), trophy: prSets.contains(row.id))
                                pill(row.restSec.map { liftClock($0) } ?? "—", dim: true)
                            }
                            .opacity(row.isWarmup ? 0.75 : 1)
                        }
                    }
                }
            }
            Button { open(.liftEdit) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "pencil").font(.system(size: 13, weight: .semibold))
                    Text("Correct something in this session").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .foregroundStyle(NoopHTMLColor.ink)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Color.white.opacity(0.07), in: Capsule())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .padding(.top, 4)
            Button(role: .destructive) { confirmDelete = true } label: {
                Text("Delete session").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .foregroundStyle(NoopPageInk(NoopHTMLColor.red))
            .buttonStyle(NoopPlainHitStyle())
        }
    }

    private func pill(_ text: String, trophy: Bool = false, dim: Bool = false) -> some View {
        HStack(spacing: 5) {
            Text(text.noopLocalized)
            if trophy { Image(systemName: "trophy.fill").font(.system(size: 10)).foregroundStyle(NoopHTMLColor.volt) }
        }
        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).monospacedDigit()
        .foregroundStyle(dim ? NoopHTMLColor.inkSoft : NoopHTMLColor.ink)
        .frame(maxWidth: .infinity, minHeight: 40)
        .background(trophy ? NoopHTMLColor.volt.opacity(0.10) : Color.white.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
    }

    /// Bests from every earlier session of each exercise in this one, so a record says what it beat, and the
    /// one line against the last session of the same exercises (`WorkoutPerspective`), from the same read.
    private func loadRecords() async {
        guard let record, !working.isEmpty, let store = await repo.storeHandle() else { records = []; perspective = nil; return }
        let earlier = ((try? await store.liftSessions(deviceId: repo.deviceId, fromTs: 0, toTs: record.startTs - 1)) ?? [])
            .filter { $0.id != record.id }
        let setsBySession = ((try? await store.liftSets(sessionIds: earlier.map(\.id))) ?? [:])
            .mapValues { $0.filter { !$0.isWarmup } }
        records = NoopLiftRecord.find(now: working, past: setsBySession.values.flatMap { $0 }, units: units)
        func session(_ startTs: Int, _ sets: [LiftSetRow]) -> WorkoutPerspective.LiftSession {
            WorkoutPerspective.LiftSession(startTs: startTs, sets: sets.map {
                WorkoutPerspective.LiftSet(exercise: $0.exercise, weightKg: $0.weightKg, reps: $0.reps, restSec: $0.restSec)
            })
        }
        let fact = WorkoutPerspective.lift(session(record.startTs, working),
                                           earlier: earlier.map { session($0.startTs, setsBySession[$0.id] ?? []) })
        perspective = fact.map { NoopSessionPerspective($0, sessionStart: record.startTs) }
    }

    // MARK: Next time

    /// One line per exercise of the newest session: what to lift next time, from this session's sets and how
    /// hard it felt, by the rule the live sheet's note uses (`LiftCoachNote`). An older session shows none:
    /// the sessions since have overtaken its advice.
    private func loadNextTime() async {
        guard let record, flow.sessions.first?.id == record.id, !working.isEmpty else { nextTime = []; return }
        var lines: [String: LiftProgramItemRow] = [:]
        if let programId = record.programId, let store = await repo.storeHandle() {
            let rows = (try? await store.liftProgramItems(programId: programId)) ?? []
            lines = Dictionary(rows.map { ($0.exercise, $0) }, uniquingKeysWith: { first, _ in first })
        }
        // The live sheet's step: 2.5 kg, or 5 lb.
        let step = units == .metric ? 2.5 : LiftFormat.kilograms(fromDisplay: 5, system: units)
        let order = NSOrderedSet(array: working.map(\.exercise)).array.compactMap { $0 as? String }
        nextTime = order.compactMap { exercise in
            // A plank or a hang is measured by its hold, which this rule does not plan.
            let timed = NoopFitnessExerciseChoice.lookup(exercise)?.definition
                .map { [.duration, .distanceDuration].contains($0.mode) } ?? false
            guard !timed else { return nil }
            let rows = sets.filter { $0.exercise == exercise && $0.reps != 0 }
            let line = lines[exercise]
            let item = LiftPlanItem(
                exercise: exercise, targetRepsLow: line?.targetRepsLow, targetRepsHigh: line?.targetRepsHigh,
                routinePlan: line?.planJSON.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode(RoutineExercise.self, from: $0) })
            guard let note = LiftCoachNote.make(lastSession: LiftSetCarry.bySetNumber(rows), item: item, incrementKg: step,
                                                effort: LiftCoachNote.effort(sets: rows, sessionRpe: record.sessionRpe),
                                                bodyweight: true) else { return nil }
            return NoopLiftNextLine(exercise: exercise, note: NoopGymKit.owned(note, exercise: exercise, routine: item.routinePlan, system: units),
                                    units: units)
        }
    }

    private var nextTimeCard: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            ForEach(nextTime) { line in
                HStack(spacing: 10) {
                    Image(systemName: line.symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(NoopHTMLColor.volt)
                        .frame(width: 22, height: 22).background(NoopHTMLColor.volt.opacity(0.14), in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(line.exercise.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                            .lineLimit(1).minimumScaleFactor(0.85)
                        Text(line.advice).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            .monospacedDigit()
                    }
                    Spacer(minLength: 4)
                    if let why = line.why {
                        Text(why).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk()).lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(tint: NoopHTMLColor.volt, radius: NoopRadius.panel))
    }

    private func load() async {
        if let startTs = navigation.liftDetailStartTs {
            navigation.liftDetailStartTs = nil
            await flow.refresh(repo: repo)
            navigation.selectedLiftSessionID = flow.sessions.first { $0.startTs == startTs }?.id
            await flow.loadSession(id: navigation.selectedLiftSessionID, repo: repo)
            await loadRecords()
            return
        }
        if let shown = flow.selectedSession, !flow.sessionSets.isEmpty,
           navigation.selectedLiftSessionID == nil || shown.id == navigation.selectedLiftSessionID {
            await loadRecords()
            return
        }
        await flow.refresh(repo: repo)
        let id = navigation.selectedLiftSessionID ?? flow.sessions.first?.id
        navigation.selectedLiftSessionID = id
        await flow.loadSession(id: id, repo: repo)
        await loadRecords()
    }

    private func detailSubtitle(_ row: LiftSessionRow) -> String {
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
        let minutes = row.endTs.map { max(1, ($0 - row.startTs) / 60) }
        let end = row.endTs.map { Date(timeIntervalSince1970: TimeInterval($0)).noopLiftTime }
        _ = minutes
        return "\(start.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))), \(start.noopLiftTime)" + (end.map { " – \($0)" } ?? "")
    }

    private func groupedWeight(_ kg: Double) -> String {
        let display = LiftFormat.display(fromKilograms: kg, system: units)
        // Whole numbers once volume is in the hundreds; below that a 2.5 kg set must not read as 2.
        return display.formatted(.number.precision(.fractionLength(display < 100 ? 0...1 : 0...0)).grouping(.automatic))
    }

    private func exerciseMeta(_ exercise: String, rows: [LiftSetRow]) -> String {
        return String(localized: "\(rows.count) working sets")
    }

}

/// One exercise's "Next time" line, worded once when the page loads.
struct NoopLiftNextLine: Identifiable, Equatable {
    let exercise: String
    let symbol: String
    /// What to lift: "Go up to 82.5 kg for 8".
    let advice: String
    /// Why, when the effort changed the answer; nil when the reps alone decided it.
    let why: String?

    var id: String { exercise }

    init(exercise: String, note: LiftCoachNote, units: UnitSystem) {
        let unit = LiftFormat.weightUnit(units).noopLocalized
        func w(_ kg: Double) -> String { LiftFormat.shown(LiftFormat.display(fromKilograms: kg, system: units)) }
        self.exercise = exercise
        switch note.advice {
        case .addWeight(let to, _, let reps):
            symbol = "arrow.up.right"
            advice = String(localized: "Go up to \(w(to)) \(unit) for \(reps)")
        case .addRep(let kg?, let reps):
            symbol = "plus"
            advice = String(localized: "\(w(kg)) \(unit) again, aim for \(reps) reps")
        case .addRep(.none, let reps):
            symbol = "plus"
            advice = String(localized: "Aim for \(reps) reps")
        case .repeatTarget(let kg?, let reps):
            symbol = "arrow.counterclockwise"
            advice = String(localized: "Hold \(w(kg)) \(unit) for \(reps)")
        case .repeatTarget(.none, let reps):
            symbol = "arrow.counterclockwise"
            advice = String(localized: "Hold at \(reps) reps")
        }
        switch note.reason {
        case .feltEasy: why = String(localized: "Felt easy")
        case .feltTooHard: why = String(localized: "At your limit")
        case .reps: why = nil
        }
    }
}
#endif
