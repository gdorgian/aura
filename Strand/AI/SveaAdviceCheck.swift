import Foundation
import WhoopStore
import StrandAnalytics

// MARK: - How Svea's recent advice went
//
// For each session she suggested and the wearer took up in the last 14 days: was it done, and how was
// Charge the next morning against their usual. Once a kind of session has been done 3 times, the average
// next-morning change for it. Sent with every question, so she builds on what worked for this person and
// stops repeating what did not.

enum SveaAdviceCheck {
    static let windowDays = 14

    /// The lines for the snapshot; the Charge parts only when `withCharge` (the vitals grant).
    static func lines(proposals: [PlanProposal], days: [DailyMetric], today: String, withCharge: Bool) -> [String] {
        let charge = Dictionary(days.compactMap { d in d.recovery.map { (d.day, $0) } }, uniquingKeysWith: { _, last in last })
        let recent = charge.filter { $0.key < today }.sorted { $0.key > $1.key }.prefix(30).map(\.value)
        let usual = recent.count >= 7 ? recent.reduce(0, +) / Double(recent.count) : nil
        guard let from = CorrelationEngine.shiftDay(today, by: -windowDays) else { return [] }
        let taken = proposals.filter { $0.day >= from && $0.day < today && $0.status.isDecided && $0.status != .declined
            && $0.status != .proposed }
            .sorted { $0.day > $1.day }

        var out: [String] = []
        var changesByIntent: [PlanProposal.Intent: [Double]] = [:]
        for p in taken {
            let done = p.status == .completed || p.completionEvidence != nil
            var line = "\(p.day): you suggested \(p.intent.label.lowercased()) \(p.sport)"
            if done {
                line += ", done"
            } else if p.status == .skipped {
                line += ", skipped" + (p.skipReason.map { " (\($0.label.lowercased()))" } ?? "")
            } else {
                line += ", not done"
            }
            if withCharge, done, let usual, let next = CorrelationEngine.shiftDay(p.day, by: 1).flatMap({ charge[$0] }) {
                line += "; Charge next morning \(Int(next.rounded())) against their usual \(Int(usual.rounded()))"
                changesByIntent[p.intent, default: []].append(next - usual)
            }
            out.append(line + ".")
        }
        for (intent, changes) in changesByIntent.sorted(by: { $0.key.rawValue < $1.key.rawValue }) where changes.count >= 3 {
            let mean = changes.reduce(0, +) / Double(changes.count)
            let sign = mean >= 0 ? "+" : "−"
            out.append("\(intent.label) sessions you suggested, when done, were followed by Charge \(sign)\(Int(abs(mean).rounded())) "
                + "against usual on average (\(changes.count) times).")
        }
        return out
    }
}

extension AICoachEngine {
    /// "" when nothing was suggested and taken up in the window, or the effort grant is off.
    func adviceCheckBlock(grants: SveaDataGrants, now: Date = Date()) -> String {
        guard grants.allows(.effort) else { return "" }
        let lines = SveaAdviceCheck.lines(proposals: CoachPlanStore.shared.proposals, days: repo.days,
                                          today: Repository.localDayKey(now), withCharge: grants.allows(.vitals))
        guard !lines.isEmpty else { return "" }
        return "HOW YOUR RECENT ADVICE WENT (last \(SveaAdviceCheck.windowDays) days; build on what worked, "
            + "don't repeat what didn't):\n" + lines.map { "• " + $0 }.joined(separator: "\n")
    }
}
