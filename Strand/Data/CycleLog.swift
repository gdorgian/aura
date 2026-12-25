import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - CycleLog — what the wearer logs about their cycle
//
// Flow and symptoms are day-log rows (`LogBook.deviceId`), so the Timeline shows them, backups carry them and
// Delete my data removes them like any other log. Each is one row per item and day, `m-cycle-<day>-<item>`: a
// second answer for the same day replaces the first, and the id is what Apple Health keeps as its sync
// identifier. Flow rows keep the level in `amount` (`CycleTracking.Flow`, nil when not given); symptom rows keep
// the severity (1 mild, 2 moderate, 3 severe). Bleeding read from Apple Health lands as `health-period-<day>`
// rows with the `.health` source: shown, never edited, never written back.
enum CycleLog {
    /// The switch (Profile › Cycle tracking). Off by default; the key is the cycle-awareness opt-in the phase
    /// engine and Svea already read.
    static var on: Bool { UserDefaults.standard.bool(forKey: AppModel.cycleAwarenessKey) }

    /// Natural cycle or hormonal contraception, from the setup. Predictions pause on hormonal contraception.
    static let modeKey = "noop.cycle.mode"
    enum Mode: String { case natural, hormonal }
    static var mode: Mode { Mode(rawValue: UserDefaults.standard.string(forKey: modeKey) ?? "") ?? .natural }

    /// The usual cycle and period length the wearer gave in the setup, in days. Predictions start from these
    /// until Aura has two logged periods of its own.
    static let cycleLengthKey = "noop.cycle.length"
    static let periodLengthKey = "noop.cycle.periodLength"
    static let cycleLengths = 21...45
    static let periodLengths = 2...10
    static var cycleLength: Int { stored(cycleLengthKey, in: cycleLengths) ?? 28 }
    static var periodLength: Int { stored(periodLengthKey, in: periodLengths) ?? 5 }
    private static func stored(_ key: String, in range: ClosedRange<Int>) -> Int? {
        let v = UserDefaults.standard.integer(forKey: key)
        return range.contains(v) ? v : nil
    }

    /// What Aura logs is also saved to Apple Health (cycle types only). Set in the setup.
    static let healthKey = "noop.cycle.health"
    static var savesToHealth: Bool { UserDefaults.standard.bool(forKey: healthKey) }

    static let periodItem = "period"
    static let flowUnit = "flow"
    static let severityUnit = "severity"

    /// Where on the body a symptom is, for the log's groups.
    enum Area: String, CaseIterable, Identifiable {
        case belly, aches, mind, skin, sleep, other
        var id: String { rawValue }
        var title: String {
            switch self {
            case .belly: String(localized: "Belly and digestion")
            case .aches: String(localized: "Aches")
            case .mind: String(localized: "Mood and energy")
            case .skin: String(localized: "Skin and hair")
            case .sleep: String(localized: "Sleep and temperature")
            case .other: String(localized: "Other")
            }
        }
    }

    struct Symptom: Identifiable, Hashable {
        let id: String
        let name: String
        let symbol: String
        let area: Area
    }

    /// The symptoms Apple Health keeps for cycle tracking, in Aura's words. Names are catalog keys, shown with
    /// `noopLocalized` as every log item's name is.
    static let symptoms: [Symptom] = [
        .init(id: "cycle.cramps", name: "Cramps", symbol: "bolt.heart", area: .belly),
        .init(id: "cycle.bloating", name: "Bloating", symbol: "circle.dashed", area: .belly),
        .init(id: "cycle.nausea", name: "Nausea", symbol: "tornado", area: .belly),
        .init(id: "cycle.appetite", name: "Appetite changes", symbol: "fork.knife", area: .belly),
        .init(id: "cycle.constipation", name: "Constipation", symbol: "staroflife", area: .belly),
        .init(id: "cycle.diarrhea", name: "Diarrhea", symbol: "drop.triangle", area: .belly),
        .init(id: "cycle.headache", name: "Headache", symbol: "brain.head.profile", area: .aches),
        .init(id: "cycle.lowerBack", name: "Lower back pain", symbol: "figure.walk", area: .aches),
        .init(id: "cycle.pelvic", name: "Pelvic pain", symbol: "circle.circle", area: .aches),
        .init(id: "cycle.breast", name: "Breast tenderness", symbol: "heart", area: .aches),
        .init(id: "cycle.mood", name: "Mood changes", symbol: "cloud.sun", area: .mind),
        .init(id: "cycle.fatigue", name: "Fatigue", symbol: "battery.25percent", area: .mind),
        .init(id: "cycle.memory", name: "Forgetfulness", symbol: "brain", area: .mind),
        .init(id: "cycle.acne", name: "Acne", symbol: "circle.grid.3x3", area: .skin),
        .init(id: "cycle.drySkin", name: "Dry skin", symbol: "hand.raised", area: .skin),
        .init(id: "cycle.hairLoss", name: "Hair loss", symbol: "comb", area: .skin),
        .init(id: "cycle.sleep", name: "Sleep changes", symbol: "moon.zzz", area: .sleep),
        .init(id: "cycle.hotFlashes", name: "Hot flashes", symbol: "flame", area: .sleep),
        .init(id: "cycle.nightSweats", name: "Night sweats", symbol: "drop.degreesign", area: .sleep),
        .init(id: "cycle.chills", name: "Chills", symbol: "snowflake", area: .sleep),
        .init(id: "cycle.dryness", name: "Vaginal dryness", symbol: "drop.halffull", area: .other),
        .init(id: "cycle.bladder", name: "Bladder leaks", symbol: "drop", area: .other),
    ]

    private static let symptomById = Dictionary(uniqueKeysWithValues: symptoms.map { ($0.id, $0) })
    static func symptom(_ id: String) -> Symptom? { symptomById[id] }

    /// Every item a cycle row can hold.
    static let itemIds: Set<String> = Set(symptoms.map(\.id)).union([periodItem])
    static func isCycleItem(_ id: String) -> Bool { itemIds.contains(id) }

    /// The + sheet's entry while tracking is on: picking it opens the cycle log. Kept out of `LogCatalog.items`,
    /// whose items any picker (journal, Shortcuts, double tap) logs as a plain yes.
    static let logItem = LogItem(id: periodItem, name: "Period day", symbol: "drop.fill", group: .health, when: .day,
                                 kind: .yesNo, aliases: ["period", "menstruation", "bleeding", "spotting", "flow", "cycle", "symptoms"],
                                 questions: ["Period day"])

    /// A cycle row's item, for the Timeline's name and icon. Symptoms are in no picker: the cycle log asks for them.
    static func item(id: String) -> LogItem? {
        if id == periodItem { return logItem }
        guard let s = symptomById[id] else { return nil }
        return LogItem(id: s.id, name: s.name, symbol: s.symbol, group: .health, when: .day, kind: .yesNo,
                       aliases: [], questions: [s.name])
    }

    static func rowId(item: String, day: String) -> String { "m-cycle-\(day)-\(item)" }
    static func healthRowId(day: String) -> String { "health-period-\(day)" }

    /// The flow a period row holds; nil inside the optional when it was not given.
    static func flow(_ row: LogEntryRow) -> CycleTracking.Flow? {
        row.amount.flatMap { CycleTracking.Flow(rawValue: Int($0.rounded())) }
    }

    /// Bleeding by day from period rows (Aura's own and Health's). A day logged in both keeps Aura's.
    static func bleeding(_ rows: [LogEntryRow]) -> [String: CycleTracking.Flow?] {
        var out: [String: CycleTracking.Flow?] = [:]
        for row in rows where row.item == periodItem && row.answer != false {
            let own = row.source != LogBook.Source.health.rawValue
            if out[row.day] == nil || own { out[row.day] = .some(flow(row)) }
        }
        return out
    }

    static func flowName(_ flow: CycleTracking.Flow) -> String {
        switch flow {
        case .spotting: String(localized: "Spotting")
        case .light: String(localized: "Light flow")
        case .medium: String(localized: "Medium flow")
        case .heavy: String(localized: "Heavy flow")
        }
    }

    static func severityName(_ value: Int) -> String {
        switch value {
        case ...1: String(localized: "Mild")
        case 2: String(localized: "Moderate")
        default: String(localized: "Severe")
        }
    }

    /// The Timeline's value for a cycle row.
    static func value(_ row: LogEntryRow) -> String? {
        if row.item == periodItem { return flow(row).map(flowName) }
        guard row.unit == severityUnit, let a = row.amount else { return nil }
        return severityName(Int(a.rounded()))
    }
}

extension Notification.Name {
    /// Cycle rows were written or removed: the Cycle page reloads, and Apple Health is brought in line with the
    /// rows named in `userInfo["ids"]` (`CycleHealth.sync`).
    static let noopCycleChanged = Notification.Name("noop.cycle.changed")
}

extension Repository {

    /// Cycle rows (flow and symptoms) for the days `from...to`, oldest first.
    func cycleRows(from: String = CycleTrackingStore.earliestDay, to: String = CycleTrackingStore.latestDay) async -> [LogEntryRow] {
        guard let store = await storeHandle() else { return [] }
        return (try? await store.logEntries(deviceId: LogBook.deviceId, items: CycleLog.itemIds, from: from, to: to)) ?? []
    }

    /// Sets one item for one day: the flow (`amount` a `CycleTracking.Flow`, nil when not given) or a symptom's
    /// severity (1 to 3). Replaces what that day held for the item.
    @discardableResult
    func setCycleEntry(item: String, day: String, amount: Double?, source: LogBook.Source = .sheet) async -> LogEntryRow? {
        guard CycleLog.isCycleItem(item), let store = await storeHandle() else { return nil }
        let id = CycleLog.rowId(item: item, day: day)
        let now = Int(Date().timeIntervalSince1970)
        let old = try? await store.logEntries(deviceId: LogBook.deviceId, ids: [id]).first
        let row = LogEntryRow(id: id, deviceId: LogBook.deviceId, item: item, day: day, amount: amount,
                              unit: item == CycleLog.periodItem ? CycleLog.flowUnit : CycleLog.severityUnit,
                              answer: true, source: source.rawValue, createdAt: old?.createdAt ?? now,
                              editedAt: old == nil ? nil : now)
        _ = try? await store.upsertLogEntries([row])
        await cycleChanged(ids: [id])
        return row
    }

    /// Removes one item from one day.
    func removeCycleEntry(item: String, day: String) async {
        guard let store = await storeHandle() else { return }
        let id = CycleLog.rowId(item: item, day: day)
        _ = try? await store.deleteLogEntries(ids: [id])
        await cycleChanged(ids: [id])
    }

    /// Bleeding read from Apple Health over `from...to`: replaces the Health rows there, so a sample removed in
    /// Health leaves Aura on the next import. Aura's own rows are never touched.
    func replaceHealthPeriods(_ days: [String: CycleTracking.Flow?], from: String, to: String) async {
        guard let store = await storeHandle() else { return }
        let old = await cycleRows(from: from, to: to)
            .filter { $0.item == CycleLog.periodItem && $0.source == LogBook.Source.health.rawValue }
        let keep = Set(days.keys.map(CycleLog.healthRowId))
        _ = try? await store.deleteLogEntries(ids: old.map(\.id).filter { !keep.contains($0) })
        let now = Int(Date().timeIntervalSince1970)
        let rows = days.map { day, flow in
            LogEntryRow(id: CycleLog.healthRowId(day: day), deviceId: LogBook.deviceId, item: CycleLog.periodItem, day: day,
                        amount: flow.map { Double($0.rawValue) }, unit: CycleLog.flowUnit, answer: true,
                        source: LogBook.Source.health.rawValue, createdAt: now)
        }
        _ = try? await store.upsertLogEntries(rows)
        await cycleChanged(ids: [])
    }

    /// `ids`: the rows of Aura's own that changed, for Apple Health; Health's own rows are never written back.
    func cycleChanged(ids: [String]) async {
        PersonalInsightsStore.invalidate()
        await MainActor.run { NotificationCenter.default.post(name: .noopCycleChanged, object: nil, userInfo: ["ids": ids]) }
    }
}
