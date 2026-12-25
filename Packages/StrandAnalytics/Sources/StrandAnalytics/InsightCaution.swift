// InsightCaution.swift — a finding says when the days behind it are weak.
//
// Worked out after `PersonalInsights.find`, from the same days. It never changes what is found, its size or its order.

/// Why a finding's days are weak evidence.
public enum InsightCaution: String, Codable, Sendable {
    /// Half or more of the answers on one side were copied from the day before.
    case copied
    /// The habit falls on the same one or two weekdays, so the weekday may be the reason.
    case weekdays

    /// Share of one side's days that are copies.
    static let copiedShare = 0.5
    /// Share of the days with the habit that its two most common weekdays hold.
    static let weekdayShare = 0.8

    /// - Parameter copied: days whose answer was copied from the day before.
    public static func of(_ input: InsightInput, copied: Set<String>) -> InsightCaution? {
        for side in [input.withDays, input.controlDays] where !side.isEmpty {
            if Double(side.intersection(copied).count) >= copiedShare * Double(side.count) { return .copied }
        }
        return onSameWeekdays(input) ? .weekdays : nil
    }

    /// The two weekdays the habit happens on most hold nearly all of its days, and under half of the days without.
    /// Days without that fall on the same weekdays make a fair comparison.
    private static func onSameWeekdays(_ input: InsightInput) -> Bool {
        func counts(_ days: Set<String>) -> [Int: Int] {
            Dictionary(grouping: days.compactMap(DayNumber.of)) { (($0 % 7) + 7) % 7 }.mapValues(\.count)
        }
        let with = counts(input.withDays), without = counts(input.controlDays)
        let total = with.values.reduce(0, +), other = without.values.reduce(0, +)
        guard total >= PersonalInsights.earlyPairs, other > 0 else { return false }
        let top = with.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(2)
        return Double(top.reduce(0) { $0 + $1.value }) >= weekdayShare * Double(total)
            && Double(top.reduce(0) { $0 + (without[$1.key] ?? 0) }) < 0.5 * Double(other)
    }
}

extension InsightReport {
    /// The same report, each finding saying when its days are weak. `copied`: habit name → days copied from the day before.
    public func cautioned(inputs: [InsightInput], copied: [String: Set<String>]) -> InsightReport {
        let byName = Dictionary(inputs.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        return InsightReport(findings: findings.map { finding in
            var next = finding
            next.caution = byName[finding.input].flatMap { InsightCaution.of($0, copied: copied[finding.input] ?? []) }
            return next
        }, progress: progress, slopes: slopes)
    }
}
