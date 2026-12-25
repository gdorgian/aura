#if os(iOS)
import SwiftUI
import StrandFitness
import StrandAnalytics
import UniformTypeIdentifiers
import Security
import WhoopStore
import StrandImport
import StrandTraining

// MARK: - Act 10 · The lift

/// Route-to-route Lift state. The running workout deliberately does not live here — it is owned by
/// `LiftSessionController` above the shell, so leaving this Act cannot stop its clock or strap tap.
@MainActor
@Observable
final class NoopLiftFlowModel {
    var programs: [LiftProgramRow] = []
    var archivedPrograms: [LiftProgramRow] = []
    var sessions: [LiftSessionRow] = []
    var selectedProgram: LiftProgramRow?
    var programItems: [LiftProgramItemRow] = []
    var selectedSession: LiftSessionRow?
    var sessionSets: [LiftSetRow] = []
    var importResult: LiftingImportResult?
    var importFileName: String?
    /// How a Hevy file counts dumbbells and warm-ups; nil when the file is not Hevy's.
    var hevyChoices: HevyChoices?
    /// The Hevy file itself, read again with the choices when it is added.
    @ObservationIgnored private var hevyData: Data?
    /// The same Hevy or OpenGym file read set by set, so a commit can store the sets as well as the session totals.
    @ObservationIgnored private var importWorkouts: [HevyCSVWorkout] = []
    /// Whether that file came from OpenGym, whose sets carry ExerciseDB ids, rather than Hevy.
    @ObservationIgnored private var importIsOpenGym = false
    /// A Strong or FitNotes file, when that is what was picked.
    @ObservationIgnored private var importOther: StrongFitNotesExport.Format?
    var importError: String?
    /// An OpenGym plan file the wearer picked, waiting for them to choose which routines to add.
    var openGymPlan: OpenGymPlan.Read?
    var importCommitted = false
    var isReadingImport = false
    var deletedSetIDs: Set<String> = []
    var editSaved = false
    var isLoaded = false

    func refresh(repo: Repository) async {
        guard let store = await repo.storeHandle() else { return }
        let allPrograms = (try? await store.liftPrograms(deviceId: repo.deviceId, includeArchived: true)) ?? []
        programs = allPrograms.filter { !$0.archived }
        archivedPrograms = allPrograms.filter(\.archived)
        let now = Int(Date().timeIntervalSince1970)
        sessions = (try? await store.liftSessions(deviceId: repo.deviceId, fromTs: 0, toTs: now)) ?? []
        isLoaded = true
    }

    func loadSession(id: String?, repo: Repository) async {
        guard let id, let store = await repo.storeHandle() else {
            selectedSession = nil
            sessionSets = []
            return
        }
        if !isLoaded { await refresh(repo: repo) }
        selectedSession = sessions.first { $0.id == id }
        sessionSets = (try? await store.liftSets(sessionId: id)) ?? []
        deletedSetIDs = []
        editSaved = false
    }

    func readImport(url: URL) async {
        isReadingImport = true
        importError = nil
        importCommitted = false
        defer { isReadingImport = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            if OpenGymPlan.isPlan(data) {
                importResult = nil
                importFileName = url.lastPathComponent
                let read = OpenGymPlan.read(data) { id in TrainingExerciseLibrary.all.first { $0.id == id }?.title }
                if let read, !read.routines.isEmpty { openGymPlan = read }
                else { importError = "The plan file holds no routines Aura can add. Nothing was added." }
                return
            }
            importIsOpenGym = OpenGymExport.isHistoryCSV(data)
            importOther = importIsOpenGym ? nil : StrongFitNotesExport.detect(data)
            // Strong writes weights in the unit it was set to and does not say which: Aura's own unit is the
            // best guess, since someone moving across usually keeps it.
            let pounds = (UserDefaults.standard.string(forKey: UnitPrefs.systemKey)).flatMap(UnitSystem.init(rawValue:)) == .imperial
            let parsed = importIsOpenGym ? OpenGymExport.parse(data: data)
                : importOther != nil ? StrongFitNotesExport.parse(data: data, strongWeightsInPounds: pounds)
                : LiftingImporter.parse(data: data)
            guard parsed.sessionCount > 0 else {
                importResult = nil
                importFileName = url.lastPathComponent
                importError = "No sessions were found. Choose a Hevy, Strong, FitNotes or OpenGym CSV export, or a Liftosaur JSON export. Nothing was added."
                return
            }
            importResult = parsed
            importWorkouts = importIsOpenGym ? OpenGymExport.workouts(data: data).workouts
                : importOther != nil ? StrongFitNotesExport.workouts(data: data, strongWeightsInPounds: pounds).workouts
                : LiftingImporter.detectFormat(data: data) == .hevyCsv ? LiftingImporter.hevyWorkouts(data: data) : []
            let isHevy = !importIsOpenGym && importOther == nil && LiftingImporter.detectFormat(data: data) == .hevyCsv
            hevyChoices = isHevy ? [] : nil
            hevyData = isHevy ? data : nil
            importFileName = url.lastPathComponent
        } catch {
            importResult = nil
            importFileName = url.lastPathComponent
            importError = "The file could not be read. Nothing was added."
        }
    }

    /// Each Hevy or OpenGym workout as a lift session with its sets, so it opens exercise by exercise like
    /// one recorded here. The id comes from the start time, so importing the same file again replaces the
    /// same sets rather than adding a second copy; a session Noop recorded itself at that time stands, and
    /// so does one from the other app (OpenGym imports Hevy's history, so both files can hold one workout).
    private func storeImportedSets(store: WhoopStore, deviceId: String) async throws {
        var guesses: [String: (LiftMuscle?, [LiftMuscle])?] = [:]
        func guessed(_ name: String) -> (LiftMuscle?, [LiftMuscle])? {
            if let known = guesses[name] { return known }
            let g = NoopFitnessExerciseChoice.guessedMuscles(name).map { ($0.primary, $0.secondaries) }
            guesses[name] = g
            return g
        }
        let prefix = importIsOpenGym ? "opengym" : importOther == .strong ? "strong" : importOther == .fitNotes ? "fitnotes" : "hevy"
        let source = importIsOpenGym ? "OpenGym" : importOther == .strong ? "Strong" : importOther == .fitNotes ? "FitNotes" : "Hevy"
        for w in importWorkouts {
            let start = Int(w.start.timeIntervalSince1970), end = Int(w.end.timeIntervalSince1970)
            let nearby = (try? await store.liftSessions(deviceId: deviceId, fromTs: start - 30 * 60, toTs: max(end, start))) ?? []
            if nearby.contains(where: { !$0.id.hasPrefix(prefix) && abs($0.startTs - start) < 30 * 60 }) { continue }
            let sessionId = importIsOpenGym ? "opengym-\(start)" : importOther == nil ? "hevycsv-\(start)" : "\(prefix)-\(start)"
            var perExercise: [String: Int] = [:]
            let rows = w.sets.enumerated().map { ord, set -> LiftSetRow in
                let name = Self.catalogueName(exerciseDBId: set.exerciseId) ?? HevySync.noopName(set.exercise)
                let choice = NoopFitnessExerciseChoice.lookup(name)
                let muscles = choice.map { ($0.primary, $0.secondaries) } ?? guessed(name)
                let index = perExercise[name, default: 0]
                perExercise[name] = index + 1
                return LiftSetRow(id: "\(sessionId)-\(ord)", deviceId: deviceId, sessionId: sessionId, ord: ord,
                                  exercise: name, primaryMuscle: muscles?.0, secondaryMuscles: muscles?.1 ?? [],
                                  setIndex: index, weightKg: set.weightKg, reps: set.reps, rpe: set.rpe,
                                  isWarmup: set.isWarmup, startTs: nil, endTs: nil, restSec: nil,
                                  // The first set of each run of the exercise keeps its note: a lift done in two
                                  // supersets carries two notes (openGym #1689).
                                  note: ord == 0 || w.sets[ord - 1].exercise != set.exercise ? set.note : nil,
                                  setKind: set.setType == "dropset" ? .drop : set.setType == "failure" ? .failure : nil)
            }
            _ = try await store.upsertLiftSessions([LiftSessionRow(
                id: sessionId, deviceId: deviceId, startTs: start, endTs: end, sport: LiftingImporter.sport,
                programId: nil, programName: w.title, sessionRpe: nil,
                note: String(localized: "From a \(source) export"))])
            _ = try await store.replaceLiftSessionSets(sessionId: sessionId, rows: rows)
        }
    }

    /// Add the chosen routines of the OpenGym plan to Programs, each line with its own sets, so ranges, pyramids,
    /// holds and supersets arrive as planned. A routine added again replaces its first copy. Returns how many.
    func addOpenGymRoutines(_ ids: Set<String>, repo: Repository) async -> Int {
        guard let read = openGymPlan, let store = await repo.storeHandle() else { return 0 }
        let now = Int(Date().timeIntervalSince1970)
        let vocabulary = (try? await store.liftExercises(deviceId: repo.deviceId)) ?? []
        // A routine added again keeps the note written for it.
        let ownNotes = await HevySync.ownNotes(store: store, deviceId: repo.deviceId)
        var count = 0
        for r in read.routines where ids.contains(r.sourceId) {
            let programId = "opengym-routine-\(r.sourceId)"
            do {
                let items = try r.lines.enumerated().map { ord, line -> LiftProgramItemRow in
                    let work = line.plan.sets.first { $0.phase == .work }
                    return LiftProgramItemRow(
                        id: "\(programId)-\(ord)", deviceId: repo.deviceId, programId: programId, ord: ord,
                        exercise: line.title, targetSets: line.plan.sets.count,
                        targetRepsLow: work?.repsMin, targetRepsHigh: work?.repsMax, targetRpe: nil,
                        targetWeightKg: work?.targetWeightKg, restSec: line.plan.restSeconds, note: line.plan.note,
                        planJSON: String(decoding: try JSONEncoder().encode(line.plan), as: UTF8.self))
                }
                // Each exercise joins the vocabulary with its catalogue muscles, as a routine built here does;
                // one already there keeps how the wearer classified it.
                let exercises = r.lines.compactMap { line -> LiftExerciseRow? in
                    guard !vocabulary.contains(where: { $0.name == line.title }) else { return nil }
                    let choice = NoopFitnessExerciseChoice.lookup(line.title)
                    return LiftExerciseRow(id: "ex-\(UUID().uuidString)", deviceId: repo.deviceId, name: line.title,
                                           primaryMuscle: choice?.primary, secondaryMuscles: choice?.secondaries ?? [],
                                           createdAt: now, lastUsedTs: nil)
                }
                if !exercises.isEmpty { _ = try await store.upsertLiftExercises(exercises) }
                try await store.saveLiftProgram(LiftProgramRow(id: programId, deviceId: repo.deviceId, name: r.title,
                                                               note: ownNotes[programId] ?? "From OpenGym", createdAt: now, updatedAt: now,
                                                               archived: false), items: items)
                count += 1
            } catch { continue }
        }
        if count > 0 {
            NoopFitnessModel.markChanged()
            await refresh(repo: repo)
        }
        return count
    }

    /// Aura's own name for an ExerciseDB-numbered exercise (OpenGym's ids), when the catalogue has it.
    nonisolated static func catalogueName(exerciseDBId id: String?) -> String? {
        guard let id, !id.isEmpty else { return nil }
        return TrainingExerciseLibrary.all.first { $0.id == "exdb:\(id)" }?.title
    }

    /// How each workout of the Hevy file is counted, by start: as picked when it is new, and as before when it
    /// is already here, since a newer export holds the whole history again.
    private func hevyCounted(picked: HevyChoices, store: WhoopStore, deviceId: String) async -> [Date: HevyChoices] {
        var counted: [Date: HevyChoices] = [:]
        for w in importWorkouts {
            let start = Int(w.start.timeIntervalSince1970)
            let here = ((try? await store.liftSessions(deviceId: deviceId, fromTs: start, toTs: start)) ?? [])
                .first { $0.id.hasPrefix("hevy") }
            let known = (try? await store.hasWorkout(sport: LiftingImporter.sport, startTs: start)) ?? false
            guard here != nil || known else { counted[w.start] = picked; continue }
            var stored: [LiftSetRow] = []
            if let here { stored = (try? await store.liftSets(sessionId: here.id)) ?? [] }
            counted[w.start] = HevyChoices.counted(
                file: w.sets.map { (exercise: $0.exercise, weightKg: $0.weightKg, isWarmup: $0.isWarmup) },
                stored: stored.map { (weightKg: $0.weightKg, isWarmup: $0.isWarmup) })
        }
        return counted
    }

    func commitImport(repo: Repository) async -> Bool {
        guard !importCommitted, let result = importResult,
              let store = await repo.storeHandle() else { return false }
        var sessions = result.sessions
        if let hevyData, let hevyChoices {
            let counted = await hevyCounted(picked: hevyChoices, store: store, deviceId: repo.deviceId)
            sessions = []
            importWorkouts = []
            for choices in Set(counted.values) {
                sessions += LiftingImporter.parseHevy(data: hevyData, choices: choices).sessions.filter { counted[$0.start] == choices }
                importWorkouts += LiftingImporter.hevyWorkouts(data: hevyData, choices: choices).filter { counted[$0.start] == choices }
            }
        }
        let rows = sessions.map { item in
            WorkoutRow(
                startTs: Int(item.start.timeIntervalSince1970), endTs: Int(item.end.timeIntervalSince1970),
                sport: LiftingImporter.sport, source: LiftingImporter.sourceId,
                durationS: item.durationS, energyKcal: nil, avgHr: nil, maxHr: nil,
                strain: nil, distanceM: nil, zonesJSON: nil,
                notes: item.volumeLoadNote(), steps: nil, kcalTyped: nil, avgHrTyped: nil
            )
        }
        do {
            try await store.upsertWorkouts(rows, deviceId: LiftingImporter.sourceId)
            try await storeImportedSets(store: store, deviceId: repo.deviceId)
            NoopFitnessModel.markChanged()
            importCommitted = true
            hevyData = nil
            await repo.refresh()
            await refresh(repo: repo)
            return true
        } catch {
            importError = "The sessions could not be written to the local record. Nothing was added."
            return false
        }
    }
}

struct NoopAct10Screens: View {
    var navigation: NoopNavigation
    let flow: NoopLiftFlowModel

    var body: some View {
        switch navigation.route {
        case .liftLive: NoopLiftLiveScreen(navigation: navigation, flow: flow)
        case .liftDetail: NoopLiftDetailScreen(navigation: navigation, flow: flow)
        case .liftEdit: NoopLiftEditScreen(navigation: navigation, flow: flow)
        case .liftImport: NoopLiftImportScreen(navigation: navigation, flow: flow)
        case .liftReview: NoopLiftReviewScreen(navigation: navigation, flow: flow)
        case .liftMuscles: NoopLiftMusclesScreen(navigation: navigation, flow: flow)
        // The Programs list was retired for Fitness; navigation sends its route there, and so does this.
        default: Color.clear.onAppear { navigation.reset(to: .fitness) }
        }
    }
}
#endif
