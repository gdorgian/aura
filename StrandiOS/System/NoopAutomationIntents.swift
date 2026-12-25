#if os(iOS)
import AppIntents
import Foundation
import WhoopStore

// Shortcuts actions for automations and the Action Button. Reads wait briefly for the app, because iOS may launch
// it to run one, and every action says plainly when it could not do what was asked.

@MainActor
func readyModel(needsData: Bool = true, waitSeconds: Int = 8) async -> AppModel? {
    for _ in 0..<(waitSeconds * 5) {
        if let model = AppModel.shared, !needsData || model.repo.loaded { return model }
        try? await Task.sleep(nanoseconds: 200_000_000)
    }
    return AppModel.shared
}

// MARK: Sync and backup

struct SyncStrapAndHealthIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Sync Strap and Apple Health"
    static var description = IntentDescription("Pull your strap's stored history into Aura, then update Apple Health.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await AppModel.startStrapSyncFromShortcut()
        guard let model = AppModel.shared else { return .result(dialog: "Aura isn't ready yet. Try again in a moment.") }
        guard PhoneActivity.locked == false else {
            return .result(dialog: "Strap sync started. Apple Health updates once the phone is unlocked.")
        }
        await model.healthWriteBack?()
        switch outcome {
        case .started, .alreadyRunning: return .result(dialog: "Syncing your strap, and Apple Health is up to date.")
        case .willSyncWhenConnected: return .result(dialog: "Apple Health is up to date. The strap syncs as soon as it connects.")
        case .strapNotReady, .notStarted: return .result(dialog: "Apple Health is up to date, but the strap isn't connected.")
        }
    }
}

struct BackUpNowIntent: AppIntent {
    static var title: LocalizedStringResource = "Back Up Aura"
    static var description = IntentDescription("Take a backup to your chosen folder now.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = await readyModel() else { return .result(dialog: "Aura isn't ready yet.") }
        guard FolderBackup.folderLabel() != nil else {
            return .result(dialog: "Choose a backup folder in Aura first.")
        }
        switch await FolderBackup.backupNow(checkpoint: { await model.repo.checkpointForBackup() }) {
        case .exported: return .result(dialog: "Backup saved.")
        case .noSpace(let message): return .result(dialog: "\(message)")
        default: return .result(dialog: "The backup didn't finish. Open Aura to try again.")
        }
    }
}

// MARK: Values to build on

enum NoopScoreKind: String, AppEnum {
    case recovery, strain, sleepMinutes, hrv, restingHeartRate

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Score"
    static var caseDisplayRepresentations: [NoopScoreKind: DisplayRepresentation] = [
        .recovery: "Recovery",
        .strain: "Strain",
        .sleepMinutes: "Minutes asleep",
        .hrv: "Heart rate variability",
        .restingHeartRate: "Resting heart rate",
    ]
}

/// A number an automation can test: "if recovery is under 33, turn on Do Not Disturb".
struct GetScoreIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Today's Score"
    static var description = IntentDescription("Today's value for one score, or nothing if it isn't scored yet.")
    static var openAppWhenRun = false

    @Parameter(title: "Score", default: .recovery)
    var score: NoopScoreKind

    static var parameterSummary: some ParameterSummary { Summary("Get today's \(\.$score)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double?> & ProvidesDialog {
        guard let model = await readyModel() else { return .result(value: nil, dialog: "Aura isn't ready yet.") }
        let today = model.repo.days.last { $0.day == Repository.localDayKey(Date()) }
        let value: Double? = switch score {
        case .recovery: today?.recovery
        case .strain: today?.strain
        case .sleepMinutes: today?.totalSleepMin
        case .hrv: today?.avgHrv
        case .restingHeartRate: today?.restingHr.map(Double.init)
        }
        guard let value else { return .result(value: nil, dialog: "Not scored yet today.") }
        return .result(value: value, dialog: "\(Int(value.rounded()))")
    }
}

struct GetStrapBatteryIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Strap Battery"
    static var description = IntentDescription("The strap's battery percentage, once it has reported one.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int?> & ProvidesDialog {
        guard let model = await readyModel(), let pct = WidgetSnapshot.activeBatteryPct(from: model) else {
            return .result(value: nil, dialog: "The strap hasn't reported its battery yet.")
        }
        return .result(value: pct, dialog: "\(pct) percent.")
    }
}

struct GetLastSyncIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Last Strap Sync"
    static var description = IntentDescription("When the strap last finished syncing.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Date?> & ProvidesDialog {
        guard let model = await readyModel(), let at = model.live.lastSyncedAt else {
            return .result(value: nil, dialog: "No sync on record yet.")
        }
        let date = Date(timeIntervalSince1970: at)
        return .result(value: date, dialog: "Last synced \(date.formatted(.relative(presentation: .named))).")
    }
}

// MARK: Logging

/// Anything in the log catalogue, offered by name in Shortcuts and matched as you type.
struct LogItemEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Log item"
    static var defaultQuery = LogItemQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    struct LogItemQuery: EntityStringQuery {
        private func all() -> [LogItemEntity] {
            LogCatalog.items.map { LogItemEntity(id: $0.id, name: $0.name.noopLocalized) }
        }

        func entities(for identifiers: [String]) async throws -> [LogItemEntity] {
            all().filter { identifiers.contains($0.id) }
        }

        func entities(matching string: String) async throws -> [LogItemEntity] {
            let query = string.lowercased()
            return LogCatalog.items.filter {
                $0.name.lowercased().contains(query) || $0.name.noopLocalized.lowercased().contains(query)
                    || $0.aliases.contains { $0.lowercased().contains(query) }
            }.map { LogItemEntity(id: $0.id, name: $0.name.noopLocalized) }
        }

        func suggestedEntities() async throws -> [LogItemEntity] { all() }
    }
}

struct LogItemIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Something"
    static var description = IntentDescription("Add a coffee, a supplement, or anything else from your log, right now.")
    static var openAppWhenRun = false

    @Parameter(title: "What")
    var item: LogItemEntity

    @Parameter(title: "Amount", description: "For something measured, such as water in millilitres.")
    var amount: Double?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$item)") { \.$amount }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Writing needs only the store, not the loaded history: an Action Button press should not wait for that.
        guard let model = await readyModel(needsData: false), let logged = LogCatalog.items.first(where: { $0.id == item.id }) else {
            return .result(dialog: "Aura isn't ready yet.")
        }
        // Water is the one-tap drink: no amount means the wearer's usual glass, and the answer says where the day stands.
        if logged.id == "water" {
            let line = await DrinkLoggingHook.log("water", ml: amount.map { Int($0.rounded()) })
            return .result(dialog: IntentDialog(stringLiteral: line))
        }
        // A set of push-ups needs its count. A Siri phrase cannot carry a number (App Shortcuts take only listed
        // values), so "Log pull-ups in Aura" is answered with the question.
        if let exercise = Tally.exercise(itemID: logged.id) {
            var count = amount
            if count == nil {
                count = try await $amount.requestValue(IntentDialog(stringLiteral: exercise.seconds
                    ? String(localized: "\(exercise.name.noopLocalized): how many seconds?")
                    : String(localized: "\(exercise.name.noopLocalized): how many?")))
            }
            let reps = Int((count ?? 0).rounded())
            guard reps > 0, let set = await TallyLoggingHook.log(exercise, amount: reps, source: .voice) else {
                return .result(dialog: "That didn't save. Open Aura to try again.")
            }
            NoopTallyPrefs.remember(reps, for: exercise)
            return .result(dialog: IntentDialog(stringLiteral: TallyLoggingHook.line(exercise, set)))
        }
        var unit: String?
        if case .amount(let measured) = logged.kind { unit = measured }
        let place = NoopCycleDay.filing(logged.id, at: Date())
        let added = await model.repo.addLogEntry(item: logged.id, day: place.day, start: place.start,
                                                 amount: amount, unit: amount == nil ? nil : unit,
                                                 answer: { if case .yesNo = logged.kind { return true } else { return nil } }())
        return .result(dialog: added.isEmpty ? "That didn't save. Open Aura to try again." : "Logged \(logged.name).")
    }
}

/// "Log a meal": the words are read on the phone (MealReader) and logged as foods, with no model and
/// no network. A food it does not know is named back, never guessed.
struct LogMealIntent: AppIntent {
    static var title: LocalizedStringResource = "Log a Meal"
    static var description = IntentDescription("Say what you ate, such as \"two eggs, toast and a latte\" or \"the usual\", and it is logged with its calories and protein.")
    static var openAppWhenRun = false

    @Parameter(title: "What you ate", requestValueDialog: "What did you eat?")
    var meal: String

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$meal)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = await readyModel(needsData: false) else {
            return .result(dialog: "Aura isn't ready yet.")
        }
        let repo = model.repo
        var reading = await MealReader.read(meal, library: await repo.foodLibrary())
        // "the usual", "my usual breakfast": the meal the log has learned.
        if let slot = FoodRoutine.usualMeal(in: meal, now: Date()) {
            guard let usual = await repo.foodSuggestions(day: NoopCycleDay.day(), at: Date(), meal: slot).usual else {
                return .result(dialog: "I haven't learned your usual \(slot.lowercased()) yet. Log it a few times first.")
            }
            reading = MealReader.Reading(items: usual.foods.map {
                FoodAI.Item(name: $0.name, serving: $0.serving ?? "1 serving", grams: $0.grams, nutrients: $0.nutrients, makeup: $0.makeup)
            }, unknown: [])
        }
        guard !reading.items.isEmpty else {
            return .result(dialog: "I couldn't match that to a food. Open Aura to add it.")
        }
        let now = Date()
        var saved = 0
        for item in reading.items {
            let row = await repo.addFood(FoodDraft(name: item.name, serving: item.unit ?? item.serving, servings: item.servings, grams: item.grams,
                                                   nutrients: item.nutrients, source: "voice", estimate: item.estimate, makeup: item.madeOf),
                                         day: NoopCycleDay.day(for: now), start: Int(now.timeIntervalSince1970), source: .voice)
            if row != nil { saved += 1 }
        }
        guard saved > 0 else { return .result(dialog: "That didn't save. Open Aura to try again.") }
        let names = reading.items.map(\.name).formatted(.list(type: .and))
        let kcal = Int(reading.kcal.rounded())
        if reading.unknown.isEmpty {
            return .result(dialog: "Logged \(names), \(kcal) calories.")
        }
        let missed = reading.unknown.formatted(.list(type: .and))
        return .result(dialog: "Logged \(names), \(kcal) calories. I didn't know \(missed), so add it in the app.")
    }
}

// MARK: Training

struct SportOptions: DynamicOptionsProvider {
    func results() async throws -> [String] { WorkoutCatalog.all.map(\.name) }
}

struct StartSessionIntent: AppIntent {
    static var title: LocalizedStringResource = "Start a Session"
    static var description = IntentDescription("Opens Aura and starts recording a sport.")
    static var openAppWhenRun = true

    @Parameter(title: "Sport", optionsProvider: SportOptions())
    var sport: String

    static var parameterSummary: some ParameterSummary { Summary("Start \(\.$sport)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationPresenter.shared.deliver(WidgetLink.startSport(sport).url)
        return .result()
    }
}

struct RoutineEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Routine"
    static var defaultQuery = RoutineQuery()

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    struct RoutineQuery: EntityQuery {
        /// Every saved routine, or the recent ones the Train widget knows if the app has not finished starting.
        @MainActor private func all() async -> [RoutineEntity] {
            if let model = await readyModel(needsData: false), let store = await model.repo.storeHandle(),
               let programs = try? await store.liftPrograms(deviceId: model.repo.deviceId), !programs.isEmpty {
                return programs.sorted { $0.updatedAt > $1.updatedAt }.map { RoutineEntity(id: $0.id, name: $0.name) }
            }
            return (WidgetPanels.load()?.training?.starts ?? []).filter(\.strength)
                .map { RoutineEntity(id: $0.key, name: $0.title) }
        }

        func entities(for identifiers: [String]) async throws -> [RoutineEntity] {
            await all().filter { identifiers.contains($0.id) }
        }

        func suggestedEntities() async throws -> [RoutineEntity] { await all() }
    }
}

struct StartRoutineIntent: AppIntent {
    static var title: LocalizedStringResource = "Start a Routine"
    static var description = IntentDescription("Opens Aura and starts one of your saved routines.")
    static var openAppWhenRun = true

    @Parameter(title: "Routine")
    var routine: RoutineEntity

    static var parameterSummary: some ParameterSummary { Summary("Start \(\.$routine)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationPresenter.shared.deliver(WidgetLink.startRoutine(routine.id).url)
        return .result()
    }
}

/// Ending needs the wearer: the live screen's own confirmation saves the session.
struct EndSessionIntent: AppIntent {
    static var title: LocalizedStringResource = "End the Session"
    static var description = IntentDescription("Opens the running session, ready to finish it.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationPresenter.shared.deliver(WidgetLink.liveSession.url)
        return .result()
    }
}

// MARK: Sleep and Svea

struct SmartAlarmIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Smart Alarm"
    static var description = IntentDescription("Turn the strap's alarm on or off, optionally at a new time.")
    static var openAppWhenRun = false

    @Parameter(title: "On", default: true)
    var on: Bool

    @Parameter(title: "Wake time", kind: .time)
    var wakeTime: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Turn smart alarm \(\.$on)") { \.$wakeTime }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = await readyModel() else { return .result(dialog: "Aura isn't ready yet.") }
        if let wakeTime {
            let c = Calendar.current.dateComponents([.hour, .minute], from: wakeTime)
            model.behavior.smartAlarmMinutes = (c.hour ?? 7) * 60 + (c.minute ?? 0)
        }
        model.behavior.smartAlarmEnabled = on
        model.applySmartAlarm()
        return .result(dialog: on ? "Smart alarm is on." : "Smart alarm is off.")
    }
}

struct ReadMorningBriefIntent: AppIntent {
    static var title: LocalizedStringResource = "Read My Morning Brief"
    static var description = IntentDescription("Today's brief from Svea, to read or have spoken.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String?> & ProvidesDialog {
        guard let model = await readyModel(),
              let brief = model.coach.conversations.lazy.flatMap(\.messages).first(where: {
                  $0.origin == .brief && Calendar.current.isDateInToday($0.date)
              }) else {
            return .result(value: nil, dialog: "Svea hasn't written today's brief yet.")
        }
        let text = CoachReplyMarkdown.plain(brief.text)
        return .result(value: text, dialog: "\(text)")
    }
}

// MARK: Screens

enum NoopScreenChoice: String, AppEnum {
    case today, sleep, tonight, recovery, strain, heart, stress, energy, vitals, fitness, svea, strap

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Screen"
    static var caseDisplayRepresentations: [NoopScreenChoice: DisplayRepresentation] = [
        .today: "Today", .sleep: "Sleep", .tonight: "Tonight", .recovery: "Recovery", .strain: "Strain",
        .heart: "Heart", .stress: "Stress", .energy: "Energy", .vitals: "Vitals", .fitness: "Fitness",
        .svea: "Svea", .strap: "Strap",
    ]

    var link: WidgetLink {
        switch self {
        case .today: .today
        case .sleep: .sleep
        case .tonight: WidgetLink(route: "tonight", parent: "today")
        case .recovery: .recovery
        case .strain: WidgetLink(route: "strain", parent: "today")
        case .heart: .heart
        case .stress: .stress
        case .energy: .energy
        case .vitals: .vitals
        case .fitness: .workouts
        case .svea: .coach
        case .strap: .strap
        }
    }
}

struct OpenScreenIntent: AppIntent {
    static var title: LocalizedStringResource = "Open in Aura"
    static var description = IntentDescription("Go straight to a screen.")
    static var openAppWhenRun = true

    @Parameter(title: "Screen", default: .today)
    var screen: NoopScreenChoice

    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$screen)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationPresenter.shared.deliver(screen.link.url)
        return .result()
    }
}
#endif
