import Foundation
import StrandAnalytics

/// The Last night answers, each checked against what was measured, before Svea reads them. A tap can be a mistake, so
/// she never takes one blindly: an answer the data backs is a fact, one the
/// data contradicts is a question for the wearer, and one nothing measures is only what they said.
enum SveaAnswerCheck {
    enum Verdict: String { case fits, conflicts, unchecked }

    struct Line: Equatable {
        let answer: String
        let verdict: Verdict
        let why: String
    }

    /// What was measured for the night the answers are about.
    struct Measured: Equatable {
        /// The 0–100 sleep score and the morning's recovery (0–100).
        var sleepScore: Double?
        var recovery: Double?
        /// Awake minutes between first sleep and the final waking; nil without a real timeline.
        var interruptionsMin: Double?
        /// Minutes from the last logged food to bedtime; nil when no timed food was logged that evening.
        var lastFoodBeforeBedMin: Double?
        var illness: IllnessSignalEngine.Level?
        /// Why the illness signal is at its level: a quiet level is either normal vitals or a baseline still
        /// being learned, and only the first says anything about the vitals.
        var illnessMessage: IllnessSignalEngine.Message?
        /// The signals that fired, as the engine names them ("RHR +6").
        var illnessSignals: [String] = []
        /// Items another source (Apple Health, the food log) logged as happening that evening.
        var loggedElsewhere: Set<String> = []
    }

    /// "Rested", "Okay" or "Rough" against the sleep score and recovery. A rough morning is how they felt,
    /// so high scores never dispute it: it is kept as their report beside the figures.
    static func feel(_ feel: String, _ m: Measured) -> Line {
        let label = "Felt \(feel)"
        guard m.sleepScore != nil || m.recovery != nil else {
            return Line(answer: label, verdict: .unchecked, why: "no sleep score or recovery yet")
        }
        let figures = [m.sleepScore.map { "sleep score \(Int($0.rounded()))" },
                       m.recovery.map { "recovery \(Int($0.rounded()))%" }].compactMap { $0 }.joined(separator: ", ")
        let poor = (m.sleepScore ?? 100) < 50 || (m.recovery ?? 100) < 34
        let good = (m.sleepScore ?? 0) >= 85 && (m.recovery ?? 0) >= 67
        let verdict: Verdict
        switch feel {
        case "rested": verdict = poor ? .conflicts : (m.sleepScore ?? 0) >= 70 || (m.recovery ?? 0) >= 67 ? .fits : .unchecked
        case "rough": verdict = (m.sleepScore ?? 100) < 70 || (m.recovery ?? 100) < 34 ? .fits : .unchecked
        default: verdict = poor || good ? .unchecked : .fits
        }
        return Line(answer: label, verdict: verdict, why: figures)
    }

    /// One yes/no night answer. `item` is the log catalog id, `name` its label.
    static func answer(item: String, name: String, yes: Bool, _ m: Measured) -> Line {
        let label = "\(name): \(yes ? "yes" : "no")"
        switch item {
        case "lateMeal":
            guard let gap = m.lastFoodBeforeBedMin else {
                return Line(answer: label, verdict: .unchecked, why: "no timed food logged that evening")
            }
            let late = gap < 180
            let why = "last food logged \(clock(gap)) before bed"
            return Line(answer: label, verdict: late == yes ? .fits : (yes ? .unchecked : .conflicts), why: why)
        case "sleepInterruption":
            guard let awake = m.interruptionsMin else {
                return Line(answer: label, verdict: .unchecked, why: "no sleep timeline for the night")
            }
            let why = "\(Int(awake.rounded())) min awake between falling asleep and waking"
            if yes { return Line(answer: label, verdict: awake >= 10 ? .fits : awake < 2 ? .conflicts : .unchecked, why: why) }
            return Line(answer: label, verdict: awake >= 20 ? .conflicts : awake < 10 ? .fits : .unchecked, why: why)
        case "sick":
            guard let level = m.illness else {
                return Line(answer: label, verdict: .unchecked, why: "no illness signal yet")
            }
            if m.illnessMessage == .learningBaseline {
                return Line(answer: label, verdict: .unchecked, why: "baseline still being learned, so nothing to compare yet")
            }
            let signal = level == .raised || level == .mild || level == .suppressed || m.illnessMessage == .alreadyUnwellAgree
            let fired = m.illnessSignals.isEmpty ? "" : " (\(m.illnessSignals.joined(separator: ", ")))"
            let normal = m.illnessMessage == .normal
            let why = signal ? "resting pulse, skin temperature or breathing are off their usual" + fired
                : normal ? "vitals are at their usual" : "no clear illness signal"
            if yes { return Line(answer: label, verdict: signal ? .fits : .unchecked, why: why) }
            return Line(answer: label, verdict: level == .raised ? .conflicts : normal ? .fits : .unchecked, why: why)
        default:
            if !yes, m.loggedElsewhere.contains(item) {
                return Line(answer: label, verdict: .conflicts, why: "the log has \(name.lowercased()) that evening from another source")
            }
            return Line(answer: label, verdict: .unchecked, why: "nothing measured to check it")
        }
    }

    /// The block Svea reads, with how to treat each kind of line.
    static func block(_ lines: [Line]) -> String {
        guard !lines.isEmpty else { return "" }
        var out = ["LAST NIGHT, AS THE WEARER ANSWERED THIS MORNING (each checked against the data; a tap can be a mistake):"]
        for l in lines { out.append("- \(l.answer) [\(l.verdict.rawValue)]: \(l.why)") }
        out.append("Treat [fits] as fact. [unchecked] is only what they said: use it, never as measured. For a "
                   + "[conflicts] line, take neither side: name what they answered and what the data shows, and ask "
                   + "which is right in one short question.")
        return out.joined(separator: "\n")
    }

    private static func clock(_ minutes: Double) -> String {
        let m = Int(max(0, minutes).rounded())
        return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
    }
}
