import Foundation
import WhoopStore

// MARK: - FeltEnergy — how the wearer says their energy is
//
// The Energy curve's rates are set by hand. These answers are what they will be fitted against: a 1–5 score,
// each with its time. The journal keeps one answer a day (`j-<day>-energy`); the Energy sheet's "How do you feel
// now?" adds one row per answer (`m-energy-…`, so edits and deletes stay away from the journal).

enum FeltEnergy {
    static let item = "energy"
    static let scale: ClosedRange<Int> = 1...5
    /// A second tap this soon after the last one corrects it instead of adding a point.
    static let correctionWindow = 600

    /// A score on the curve's 0–100 axis: 1 → 10, 5 → 90.
    static func level(_ score: Int) -> Double { Double(10 + 20 * (min(scale.upperBound, max(scale.lowerBound, score)) - 1)) }

    static func label(_ score: Int) -> String {
        switch score {
        case ...1: String(localized: "Drained")
        case 2: String(localized: "Low")
        case 3: String(localized: "Okay")
        case 4: String(localized: "Good")
        default: String(localized: "Full of energy")
        }
    }

    static func journalId(day: String) -> String { "j-\(day)-\(item)" }

    /// The journal's answer for `day`. It carries the time only when it was given on that day.
    static func journalRow(day: String, score: Int, now: Int, onTheDay: Bool, source: LogBook.Source) -> LogEntryRow {
        LogEntryRow(id: journalId(day: day), deviceId: LogBook.deviceId, item: item, day: day,
                    start: onTheDay ? now : nil, amount: Double(score), unit: "score",
                    source: source.rawValue, createdAt: now, editedAt: now)
    }

    /// One answer from the Energy sheet: a new point, or the last one corrected when it is under ten minutes old.
    static func sheetRow(day: String, score: Int, now: Int, last: LogEntryRow?) -> LogEntryRow {
        if var last, isCorrectable(last, now: now) {
            last.amount = Double(score)
            last.editedAt = now
            return last
        }
        return LogEntryRow(id: "m-\(item)-\(UUID().uuidString)", deviceId: LogBook.deviceId, item: item, day: day,
                           start: now, amount: Double(score), unit: "score", source: LogBook.Source.sheet.rawValue,
                           createdAt: now)
    }

    static func isCorrectable(_ row: LogEntryRow, now: Int) -> Bool {
        row.id.hasPrefix("m-") && now - row.createdAt < correctionWindow
    }

    /// The newest sheet answer among `rows`.
    static func lastSheetRow(_ rows: [LogEntryRow]) -> LogEntryRow? {
        rows.filter { $0.item == item && $0.id.hasPrefix("m-") }.max { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    struct Point: Equatable, Sendable {
        let time: Date
        let score: Int
    }

    /// The answers that have a time, oldest first.
    static func points(_ rows: [LogEntryRow]) -> [Point] {
        rows.filter { $0.item == item }
            .compactMap { r in
                guard let start = r.start, let a = r.amount else { return nil }
                return Point(time: Date(timeIntervalSince1970: TimeInterval(start)), score: Int(a.rounded()))
            }
            .sorted { $0.time < $1.time }
    }

    /// One JSON line per answer, for fitting the curve offline. `t` is when it was felt (nil for a journal answer
    /// given on a later day); `logged` is when it was written.
    static func jsonl(_ rows: [LogEntryRow]) -> String {
        rows.filter { $0.item == item && $0.amount != nil }
            .sorted { ($0.start ?? $0.createdAt) < ($1.start ?? $1.createdAt) }
            .map { r in
                let t = r.start.map(String.init) ?? "null"
                let from = r.id.hasPrefix("m-") ? "sheet" : "journal"
                return "{\"day\":\"\(r.day)\",\"t\":\(t),\"logged\":\(r.editedAt ?? r.createdAt),\"score\":\(Int((r.amount ?? 0).rounded())),\"from\":\"\(from)\"}\n"
            }
            .joined()
    }
}

extension Repository {
    /// Every felt-energy answer from `from` to `to` (day keys): the read the offline fit uses.
    func feltEnergy(from: String, to: String) async -> [LogEntryRow] {
        await logEntries(from: from, to: to).filter { $0.item == FeltEnergy.item }
    }

    /// The journal's answer for `day`.
    func saveFeltEnergy(day: String, score: Int, onTheDay: Bool) async {
        guard FeltEnergy.scale.contains(score), let store = await storeHandle() else { return }
        let row = FeltEnergy.journalRow(day: day, score: score, now: Int(Date().timeIntervalSince1970),
                                        onTheDay: onTheDay, source: LogBook.source)
        _ = try? await store.upsertLogEntries([row])
    }

    func clearFeltEnergy(day: String) async {
        guard let store = await storeHandle() else { return }
        _ = try? await store.deleteLogEntries(ids: [FeltEnergy.journalId(day: day)])
    }

    /// An answer from the Energy sheet, timed now, on the day still open.
    @discardableResult
    func logFeltEnergyNow(day: String, score: Int) async -> LogEntryRow? {
        guard FeltEnergy.scale.contains(score), let store = await storeHandle() else { return nil }
        let last = FeltEnergy.lastSheetRow(await logEntries(day: day))
        let row = FeltEnergy.sheetRow(day: day, score: score, now: Int(Date().timeIntervalSince1970), last: last)
        _ = try? await store.upsertLogEntries([row])
        return row
    }
}
