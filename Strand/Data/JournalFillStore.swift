import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - The journal answers itself from what Aura holds
//
// The one place a journal answer is filled (`JournalFill` holds the rule). It runs when the journal shows a
// day and before Personal insights read the journal, never after a sync: a day is filled when it is read.
// A filled answer is written through the same two tables a hand answer is (the journal row and its day log
// row), so the insights read it exactly as they read a hand answer. Only its day log `source` says where it
// came from.

extension Repository {

    /// The items the wearer tracks in the journal (Journal › Customize). A fill never adds a row.
    private var journalTrackedItems: Set<String> {
        Set(NoopJournalPrefs.ids(UserDefaults.standard.string(forKey: NoopJournalPrefs.enabledKey) ?? ""))
    }

    /// Fills `from...to` (day keys) and returns whether anything changed. `workouts` and `sleeps` are passed
    /// by a caller that read them already; they must cover the range.
    @discardableResult
    func fillJournal(from: String, to: String, workouts: [WorkoutRow]? = nil,
                     sleeps: [CachedSleepSession]? = nil) async -> Bool {
        let tracked = journalTrackedItems.filter(JournalFill.canFill)
        guard !tracked.isEmpty, from <= to, let store = await storeHandle(),
              let first = Repository.dayKeyDate(from) else { return false }
        let back = max(1, (Calendar.current.dateComponents([.day], from: first, to: Date()).day ?? 0) + 2)
        var days = Set<String>()
        var cursor = first
        while true {
            let key = Repository.localDayKey(cursor)
            guard key <= to else { break }
            days.insert(key)
            guard let next = Calendar.current.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }

        var wants: [JournalFill.Want] = []
        let sportItems = Set(JournalFill.sportItems.values.map(\.item))
        let ownIDs = tracked.filter { $0.hasPrefix("q:") }
        if !tracked.isDisjoint(with: sportItems) || !ownIDs.isEmpty {
            var list = workouts ?? []
            if workouts == nil { list = await workoutRows(days: back, reconcileHrCap: 0) }
            wants += JournalFill.fromWorkouts(list.map {
                (day: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.startTs))),
                 sportKey: WorkoutSource.sportKey($0.sport))
            })
            if !ownIDs.isEmpty {
                let counted = Set(JournalCatalogStore.persistedItems().filter { if case .numeric = $0.kind { true } else { false } }
                    .map(\.canonical))
                wants += JournalFill.fromWorkouts(list.map {
                    (day: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.startTs))),
                     names: [WorkoutSource.sportKey($0.sport),
                             JournalFill.fold(WorkoutSource.editableSport($0.sport).noopLocalized)])
                }, own: ownIDs.map { let question = String($0.dropFirst(2)); return (question: question, counted: counted.contains(question)) })
            }
        }
        if tracked.contains("nap") {
            var blocks = sleeps ?? []
            if sleeps == nil { blocks = await allSleepSessions(days: back) }
            let habitual = await habitualMidsleepSec(days: 60)
            wants += JournalFill.fromNaps(Self.napsByDay(blocks, habitualMidsleepSec: habitual))
        }
        if tracked.contains("alcohol") {
            let foods = await foodDays(from: from, to: to)
            var drinks: [(day: String, alcoholG: Double?, servings: Double)] = []
            for (day, food) in foods {
                for f in food.foods { drinks.append((day: day, alcoholG: f.food.nutrients[.alcohol], servings: f.food.servings)) }
            }
            wants += JournalFill.fromFoods(drinks)
        }

        let rows = await logEntries(from: from, to: to)
        // Imported history, read through the wearer's merged questions as Insights read it.
        var imported = Set<String>()
        let aliases = journalAliases().map
        for id in importedReadIds {
            for e in (try? await store.journalEntries(deviceId: id, from: from, to: to)) ?? [] {
                let question = aliases[JournalCatalogStore.norm(e.question)] ?? e.question
                imported.insert(e.day + "|" + LogBook.item(forQuestion: question))
            }
        }
        let declined = Set(((try? await store.logEntries(deviceId: JournalFill.declinedDeviceId, from: from, to: to)) ?? [])
            .map { $0.day + "|" + $0.item })

        let actions = JournalFill.plan(wants: wants, days: days, rows: rows, importedAnswers: imported,
                                       declined: declined, tracked: tracked)
        guard !actions.isEmpty else { return false }
        let now = Int(Date().timeIntervalSince1970)
        for action in actions {
            switch action {
            case .write(let want):
                // The same journal row a hand answer writes (`saveJournalAnswer` / `saveJournalNumeric`).
                _ = try? await store.upsertJournal([JournalEntry(day: want.day, question: question(forItem: want.item), answeredYes: true,
                                                                 notes: nil, numericValue: want.count.map(Double.init))],
                                                   deviceId: Self.journalDeviceId)
                _ = try? await store.upsertLogEntries([JournalFill.row(for: want, deviceId: LogBook.deviceId, now: now)])
            case .remove(let day, let id):
                // Taken back by the fill itself, so no clear is remembered.
                await LogBook.$source.withValue(.workout) {
                    for q in questions(forItem: id) {
                        await clearJournalAnswer(day: day, question: q)
                    }
                }
            }
        }
        return true
    }

    /// Naps per wake day: sleep blocks outside the day's main night with real sleep in them, as the Sleep page
    /// counts them (`SleepNightDecode.napSleepMinutes`).
    static func napsByDay(_ blocks: [CachedSleepSession], habitualMidsleepSec: Int?) -> [String: Int] {
        var out: [String: Int] = [:]
        for group in SleepModel.navDays(navSessions: blocks) {
            guard let end = group.first?.endTs else { continue }
            let main = Set(SleepNightDecode.mainNightGroup(group, habitualMidsleepSec: habitualMidsleepSec).map(\.startTs))
            let naps = group.filter {
                !main.contains($0.startTs)
                    && SleepNightDecode.decodedAsleepMinutes($0.stagesJSON, effectiveStartTs: $0.effectiveStartTs)
                    >= SleepNightDecode.napMinAsleepMin
            }.count
            if naps > 0 { out[Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(end)))] = naps }
        }
        return out
    }
}
