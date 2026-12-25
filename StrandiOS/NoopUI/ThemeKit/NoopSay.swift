import StrandAnalytics
import SwiftUI

// MARK: - The day in a sentence
//
// A header that is a sentence, for a recipe with `Header.sentence`. A rule picks one of a few whole sentences, which
// the catalog holds in every language, and puts the page's own figures into it. Nothing is scored here and nothing is
// glued: where a header has two sentences, each is one of the catalog's.

/// A sentence with its readings in their colours.
struct NoopSay: Equatable {
    enum Tint: Character, CaseIterable { case sleep = "s", high = "h", medium = "m", low = "l", strain = "t", food = "f", plain = "p" }
    struct Run: Equatable {
        let text: String
        /// Nil for the words around a reading.
        let tint: Tint?
    }

    let runs: [Run]
    /// What VoiceOver reads.
    var plain: String { runs.map(\.text).joined() }

    /// A reading for the place of `%@`. The marks survive a translation that moves it.
    static func mark(_ text: String, _ tint: Tint) -> String { "\u{E000}\(tint.rawValue)\(text)\u{E001}" }

    /// `[words]` in the catalog's text are set white.
    init(_ sentences: String...) {
        let text = sentences.joined(separator: " ").replacingOccurrences(of: "[", with: "\u{E000}p").replacingOccurrences(of: "]", with: "\u{E001}")
        let parts = text.components(separatedBy: "\u{E000}")
        var runs = parts[0].isEmpty ? [] : [Run(text: parts[0], tint: nil)]
        for part in parts.dropFirst() {
            let cut = part.components(separatedBy: "\u{E001}")
            // A reading never breaks inside.
            runs.append(Run(text: cut[0].dropFirst().replacingOccurrences(of: " ", with: "\u{00A0}"), tint: cut[0].first.flatMap(Tint.init) ?? .plain))
            if cut.count > 1, !cut[1].isEmpty { runs.append(Run(text: cut[1], tint: nil)) }
        }
        self.runs = runs
    }

    static func recovery(_ value: Double) -> Tint { value >= 67 ? .high : value >= 34 ? .medium : .low }

    /// Where a reading stands against the wearer's own normal; `unknown` without a range of their own.
    enum Side { case below, within, above, unknown }
}

/// Today's: the night, the two scores it gave, and HRV. A past day's reads the same, without "last night" or "today".
struct NoopDaySentence: Equatable {
    /// Minutes asleep; nil without a night.
    var asleep: Double? = nil
    /// Minutes of need; nil or 0 when it is not known.
    var need: Double? = nil
    /// Both 0…100.
    var sleep: Double? = nil
    var recovery: Double? = nil
    var gap: RecoveryScorer.Gap? = nil
    /// In milliseconds.
    var hrv: Double? = nil
    var hrvSide = NoopSay.Side.unknown
    var isToday = true
    /// No night has ever been recorded.
    var isFirst = false

    var say: NoopSay {
        if asleep == nil, isFirst, recovery == nil {
            return NoopSay(String(localized: "No night recorded yet. Sleep has a score after your [first night], recovery after [four nights]."))
        }
        return NoopSay([night, scores, pulse].compactMap { $0 }.joined(separator: " "))
    }

    private var night: String {
        guard let asleep else {
            guard recovery == nil else {
                return isToday ? String(localized: "No sleep recorded last night.") : String(localized: "No sleep recorded that night.")
            }
            return isToday ? String(localized: "No sleep recorded last night, so sleep and recovery have no score today.")
                : String(localized: "No sleep recorded that night, so sleep and recovery have no score.")
        }
        let slept = NoopSay.mark(NoopRestRecord.duration(asleep), .sleep)
        guard let need, need > 0 else { return String(localized: "You slept \(slept).") }
        let short = (need - asleep).rounded()
        guard short >= 1 else { return String(localized: "You slept \(slept), enough to cover your need.") }
        return String(localized: "You slept \(slept), \(NoopSay.mark(NoopRestRecord.duration(short), .plain)) short of your need.")
    }

    private var scores: String? {
        let sleep = sleep.map { NoopSay.mark("\(Int($0.rounded()))", .sleep) }
        if let recovery {
            let read = NoopSay.mark("\(Int(recovery.rounded()))%", NoopSay.recovery(recovery))
            guard asleep != nil, let sleep else { return String(localized: "Recovery is \(read).") }
            return String(localized: "Sleep is \(sleep), recovery \(read).")
        }
        guard asleep != nil else { return nil }
        return [sleep.map { String(localized: "Sleep is \($0).") }, why].compactMap { $0 }.joined(separator: " ")
    }

    /// Why recovery has no score.
    private var why: String? {
        switch gap {
        case .noBeatTiming: isToday ? String(localized: "No beat timing last night, so recovery has no score.") : String(localized: "No beat timing that night, so recovery has no score.")
        case .calibrating(let nights, let needed):
            String(localized: "Recovery is calibrating: \(NoopSay.mark("\(nights)", .plain)) of \(NoopSay.mark("\(needed)", .plain)) nights.")
        case .noSleep, nil: nil
        }
    }

    private var pulse: String? {
        guard asleep != nil, let hrv else { return nil }
        let read = NoopSay.mark(String(localized: "\(Int(hrv.rounded())) ms"), .plain)
        return switch hrvSide {
        case .above: String(localized: "HRV is \(read), above your normal.")
        case .within: String(localized: "HRV is \(read), within your normal.")
        case .below: String(localized: "HRV is \(read), below your normal.")
        case .unknown: String(localized: "HRV is \(read).")
        }
    }
}

/// The other pages'.
enum NoopPageSentence {
    static func sleep(asleep: Double?, need: Double?, score: Double?) -> NoopSay {
        guard let asleep else { return NoopSay(String(localized: "No sleep recorded for this night.")) }
        let slept = NoopSay.mark(NoopRestRecord.duration(asleep), .sleep)
        var said = String(localized: "You slept \(slept).")
        if let need, need > 0 {
            let wanted = NoopSay.mark(NoopRestRecord.duration(need), .plain)
            said = (need - asleep).rounded() >= 1 ? String(localized: "You slept \(slept) of the \(wanted) you need.") : String(localized: "You slept \(slept) and needed \(wanted).")
        }
        guard let score else { return NoopSay(said) }
        return NoopSay(said, String(localized: "That is a score of \(NoopSay.mark("\(Int(score.rounded()))", .sleep))."))
    }

    /// `hrv` and `resting` are how far the night was from the wearer's own normal; nil without one.
    static func recovery(_ value: Double?, hrv: Double?, resting: Double?, gap: RecoveryScorer.Gap?) -> NoopSay {
        guard let value else { return NoopSay(gap.map(NoopRecoveryGapLine.text) ?? String(localized: "No recovery for this day.")) }
        var said = [String(localized: "Recovery is \(NoopSay.mark("\(Int(value.rounded()))%", NoopSay.recovery(value))).")]
        if let hrv = hrv.map({ Int($0.rounded()) }) {
            let read = NoopSay.mark(String(localized: "\(abs(hrv)) ms"), .plain)
            said.append(hrv == 0 ? String(localized: "HRV is right on your normal.")
                : hrv > 0 ? String(localized: "HRV is \(read) over your normal.") : String(localized: "HRV is \(read) under your normal."))
        }
        if let resting = resting.map({ Int($0.rounded()) }) {
            let read = NoopSay.mark(String(localized: "\(abs(resting)) bpm"), .plain)
            said.append(resting == 0 ? String(localized: "Resting heart rate is right on it.")
                : resting > 0 ? String(localized: "Resting heart rate is \(read) over it.") : String(localized: "Resting heart rate is \(read) under it."))
        }
        // "It" is the normal of the sentence before.
        return NoopSay((hrv == nil ? Array(said.prefix(1)) : said).joined(separator: " "))
    }

    /// `value` and `target` are fractions of the scale; the texts are the page's own.
    static func strain(_ value: Double?, text: String?, outOf: String, target: ClosedRange<Double>?, targetText: String?) -> NoopSay {
        guard let value, let text else { return NoopSay(String(localized: "No strain recorded for this day.")) }
        let read = NoopSay.mark(text, .strain)
        guard let target, let targetText else { return NoopSay(String(localized: "Strain is \(read) of \(outOf).")) }
        let aim = NoopSay.mark(targetText.replacingOccurrences(of: " ", with: ""), .plain)
        return NoopSay(value < target.lowerBound ? String(localized: "Strain is \(read) of \(outOf), below your target of \(aim).")
            : value > target.upperBound ? String(localized: "Strain is \(read) of \(outOf), above your target of \(aim).")
            : String(localized: "Strain is \(read) of \(outOf), inside your target of \(aim)."))
    }

    /// `out` is the first signal outside its zone.
    static func vitals(inside: Int, of all: Int, out: (name: String, value: String, above: Bool)?) -> NoopSay? {
        guard all > 0 else { return nil }
        let count = inside == all ? String(localized: "All \(NoopSay.mark("\(all)", .high)) signals are in your normal zone.")
            : String(localized: "\(NoopSay.mark("\(inside)", .high)) of \(all) signals are in your normal zone.")
        guard let out else { return NoopSay(count) }
        let read = NoopSay.mark(out.value, .plain)
        return NoopSay(count, out.above ? String(localized: "\(out.name) is \(read), above your normal.") : String(localized: "\(out.name) is \(read), below your normal."))
    }

    /// 0…3; `text` as the page writes it.
    static func stress(_ level: Double?, text: String) -> NoopSay {
        guard let level else { return NoopSay(String(localized: "No stress reading yet.")) }
        return NoopSay(level < 1 ? String(localized: "Stress is \(NoopSay.mark(text, .plain)), low.")
            : level < 2 ? String(localized: "Stress is \(NoopSay.mark(text, .medium)), medium.") : String(localized: "Stress is \(NoopSay.mark(text, .low)), high."))
    }

    static func food(eaten: Double?, goal: Double?, protein: Double?, proteinGoal: Double?) -> NoopSay {
        guard let eaten, eaten > 0 else { return NoopSay(String(localized: "Nothing eaten is logged for this day.")) }
        func whole(_ value: Double) -> String { Int(value.rounded()).formatted() }
        let ate = NoopSay.mark(String(localized: "\(whole(eaten)) kcal"), .food)
        var said = [String(localized: "You ate \(ate).")]
        if let goal, goal > 0 {
            let left = (goal - eaten).rounded()
            said = [left >= 0 ? String(localized: "You ate \(ate), \(NoopSay.mark(whole(left), .plain)) left of \(whole(goal)).")
                : String(localized: "You ate \(ate), \(NoopSay.mark(whole(-left), .plain)) over your \(whole(goal)).")]
        }
        if let protein, let proteinGoal, proteinGoal > 0 {
            let read = NoopSay.mark(String(localized: "\(whole(protein)) g"), .food), short = (proteinGoal - protein).rounded()
            said.append(short >= 1 ? String(localized: "Protein is \(read), \(NoopSay.mark(String(localized: "\(whole(short)) g"), .plain)) short of your goal.")
                : String(localized: "Protein is \(read), your goal is reached."))
        }
        return NoopSay(said.joined(separator: " "))
    }

    /// Minutes trained this week and today.
    static func fitness(week: Double, sessions: Int, today: Double) -> NoopSay {
        guard sessions > 0 else { return NoopSay(String(localized: "No training recorded this week yet.")) }
        let said = String(localized: "\(NoopSay.mark(NoopRestRecord.duration(week), .strain)) this week in [\(sessions) sessions].")
        guard today >= 1 else { return NoopSay(said) }
        return NoopSay(said, String(localized: "Today you trained \(NoopSay.mark(NoopRestRecord.duration(today), .strain))."))
    }
}

/// The sentence as it stands at the top of a page.
struct NoopSayText: View {
    let say: NoopSay
    /// On the page itself, where a darker grey is still easy to read.
    var quiet = false
    var large = true
    @Environment(\.noopRecipe) private var recipe
    @Environment(\.noopSkyBehind) private var sky
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .title2) private var scale: CGFloat = 1

    /// More than five lines of the large letters are set a step smaller.
    private var size: CGFloat { (!large ? 18 : say.plain.count > 145 ? 21 : 24) * scale }
    private var grey: Color { sky || contrast == .increased ? NoopHTMLColor.ink : Color(hex: quiet ? 0xA3A3A7 : 0xC8C8CC) }

    var body: some View {
        say.runs.reduce(Text(verbatim: "")) { line, run in
            line + Text(verbatim: run.text).font(.system(size: size, weight: run.tint == nil ? .medium : .semibold, design: .rounded))
                .foregroundStyle(run.tint.map(color) ?? grey)
        }
        .monospacedDigit().tracking(size * 0.006).lineSpacing(size * 0.135)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .accessibilityLabel(Text(verbatim: say.plain))
    }

    private func color(_ tint: NoopSay.Tint) -> Color {
        guard let recipe else { return NoopHTMLColor.ink }
        return switch tint {
        case .sleep: Color(hex: recipe.scores.sleep)
        case .strain: Color(hex: recipe.scores.strain)
        case .high: Color(hex: recipe.scores.high)
        case .medium: Color(hex: recipe.scores.medium)
        // A light red: the bars' own is too dark for words on the lit panel.
        case .low: Color(hex: 0xFA91AA)
        case .food: Color(hex: recipe.sand?.food.from ?? recipe.tones.move)
        case .plain: NoopHTMLColor.ink
        }
    }
}
