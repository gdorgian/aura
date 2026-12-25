import Foundation

/// The few questions worth asking about the wearer's own days, picked from one `InsightReport`. Each is
/// answered by the report's own numbers, so it needs no model. Pure and database-free.
public enum InsightQuestions {
    /// What a question is about, and the numbers that answer it.
    public enum Subject: Equatable, Sendable {
        /// "Late caffeine: how does it affect my Charge?"
        case finding(PersonalInsight)
        /// "Coffee: does more of it affect my HRV?" or, for timing, its hours before bed.
        case slope(HabitSlope)

        public var input: String {
            switch self {
            case .finding(let f): f.input
            case .slope(let s): s.input
            }
        }
    }

    /// Enough to read at a glance; more is a list, not a few questions.
    public static let limit = 4

    /// Clear findings first, then dose and timing slopes, then early signs, each in the report's own order
    /// (strongest first). One question per habit: its strongest answer stands for it.
    public static func pick(_ report: InsightReport, limit: Int = limit) -> [Subject] {
        let ordered: [Subject] = report.findings.filter { $0.level == .clear }.map(Subject.finding)
            + report.slopes.map(Subject.slope)
            + report.findings.filter { $0.level == .early }.map(Subject.finding)
        var seen = Set<String>()
        return Array(ordered.filter { seen.insert($0.input).inserted }.prefix(limit))
    }
}
