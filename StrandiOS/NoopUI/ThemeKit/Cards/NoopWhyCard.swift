import StrandAnalytics
import SwiftUI
import WhoopStore

// MARK: - Why this score
//
// The readings that made the morning's recovery, the one that moved it most first. The points are the score's own
// (`ChargeDrivers`): the score less the score with that one reading at the wearer's normal. They are not parts of a sum.

/// What a day's recovery was made of, or why there is nothing to say yet.
enum NoopScoreReasons: Equatable {
    struct Row: Equatable, Identifiable {
        enum Reading: String, CaseIterable {
            case hrv = "Heart rate variability", resting = "Resting heart rate", sleep = "Sleep quality", breathing = "Respiratory rate", skin = "Skin temperature"

            var vital: String? {
                switch self {
                case .hrv: "hrv"
                case .resting: "rhr"
                case .breathing: "resp"
                case .skin: "skin"
                case .sleep: nil
                }
            }
            var name: String {
                switch self {
                case .hrv: String(localized: "HRV")
                case .resting: String(localized: "Resting heart rate")
                case .sleep: String(localized: "Sleep")
                case .breathing: String(localized: "Breathing rate")
                case .skin: String(localized: "Skin temperature")
                }
            }
        }
        /// Where the reading stands: 0 is the low end of the wearer's normal and 1 the high end.
        struct Usual: Equatable { let at: Double, low: String, high: String, unit: String }

        let reading: Reading
        let figure: String
        /// Above 0 raised the score, below 0 lowered it.
        let points: Int
        let usual: Usual?
        var id: Reading { reading }
    }

    /// `exact`: the points are those the score was stored with. Otherwise only their direction is shown.
    case reasons([Row], exact: Bool)
    case learning(nights: Int, needed: Int)
    /// A day without a score, and why if that is known.
    case noScore(String?)
    /// A score that came from elsewhere, or whose readings are gone.
    case unexplained

    init(recovery: Double?, gap: RecoveryScorer.Gap?, stored: (recovery: Double?, drivers: [ChargeDriver])?,
         again: (score: Double?, drivers: [ChargeDriver])?, vitals: [NoopVital]) {
        guard let recovery else {
            if case .calibrating(let nights, let needed) = gap { self = .learning(nights: nights, needed: needed) } else {
                self = .noScore(gap.map(NoopRecoveryGapLine.text))
            }
            return
        }
        func rows(_ drivers: [ChargeDriver]) -> [Row] { drivers.compactMap { Self.row($0, vitals) } }
        // Drivers are only told for the score they made.
        if let stored, let score = stored.recovery, abs(score - recovery) < 0.5, !stored.drivers.isEmpty {
            self = .reasons(rows(stored.drivers), exact: true)
        } else if let again, let score = again.score, abs(score - recovery) < 1.5, !again.drivers.isEmpty {
            self = .reasons(rows(again.drivers), exact: false)
        } else {
            self = .unexplained
        }
    }

    private static func row(_ driver: ChargeDriver, _ vitals: [NoopVital]) -> Row? {
        guard let reading = Row.Reading(rawValue: driver.label) else { return nil }
        let vital = reading.vital.flatMap { key in vitals.first { $0.key == key } }
        // Without a normal of their own there is no range to show.
        let usual = vital.flatMap { v in
            v.baseline == nil ? nil : Row.Usual(at: (v.value - v.low) / max(v.high - v.low, 1e-6), low: v.format(v.low), high: v.format(v.high), unit: v.unit.noopLocalized)
        }
        return Row(reading: reading, figure: vital.map { "\($0.format($0.value)) \($0.unit.noopLocalized)" } ?? driver.valueText, points: driver.deltaPoints, usual: usual)
    }
}

/// Reads a day's reasons once per change of data.
struct NoopScoreReasonsReader<Card: View>: View {
    /// The day's key.
    let day: String
    let recovery: Double?
    let gap: RecoveryScorer.Gap?
    /// The day's vitals where the page has them.
    var vitals: [NoopVital]? = nil
    /// Off while the page still loads its day: a score not read yet is no missing score.
    var ready = true
    @ViewBuilder let card: (NoopScoreReasons?) -> Card
    @Environment(Repository.self) private var repo
    @Environment(AppModel.self) private var app
    @State private var reasons: NoopScoreReasons?

    var body: some View {
        card(reasons)
            .noopFrontTask(id: "\(repo.refreshSeq)|\(day)|\(recovery ?? -1)|\(vitals?.count ?? -1)|\(app.intelligence.results.count)|\(ready)") { await read() }
    }

    private func read() async {
        guard recovery != nil else {
            guard ready else { return }
            reasons = NoopScoreReasons(recovery: nil, gap: gap, stored: nil, again: nil, vitals: [])
            return
        }
        let stored = app.intelligence.results.first { $0.day == day }.map { (recovery: $0.recovery, drivers: $0.drivers) }
        var again: (score: Double?, drivers: [ChargeDriver])?
        if stored?.drivers.isEmpty != false, let row = repo.days.last(where: { $0.day == day }), let hrv = row.avgHrv, let rhr = row.restingHr {
            let past = repo.days.filter { $0.day <= day }
            again = await Task.detached { AICoachEngine.chargeBreakdown(of: row, hrv: hrv, rhr: rhr, days: past) }.value
        }
        guard !Task.isCancelled else { return }
        reasons = NoopScoreReasons(recovery: recovery, gap: gap, stored: stored, again: again, vitals: vitals ?? Self.vitals(repo, day))
    }

    /// The day's readings against the normal of that day, as Vitals shows them.
    private static func vitals(_ repo: Repository, _ day: String) -> [NoopVital] {
        guard let noon = Repository.dayKeyDate(day)?.addingTimeInterval(12 * 3600) else { return [] }
        return BodyVitalSigns.readings(sourceRows: repo.vitalMetricRows.filter { $0.metric.day <= day }, temperatureUnit: .celsius, now: noon)
            .filter { $0.day == day }.compactMap { NoopVital(reading: $0) }
    }
}

struct NoopWhyCard: View {
    static let section = NoopPageSection(id: "why-score", title: "Why this score", detail: "Each reading of the night, and whether it raised or lowered your recovery",
                                         topic: .details, theme: NoopThemeRecipe.flare.id)

    /// Nil until it was read.
    let reasons: NoopScoreReasons?
    @Environment(\.noopKit) private var kit

    var body: some View {
        let look = kit ?? .aura
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text("Why this score").font(look.sectionTitle).foregroundStyle(NoopHTMLColor.ink).padding(.horizontal, NoopSpace.xxs)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 15) {
                switch reasons {
                case .reasons(let rows, let exact):
                    ForEach(rows) { row in
                        if row != rows.first { NoopWhyLine() }
                        NoopWhyRow(recipe: look, row: row, exact: exact)
                    }
                    NoopWhyLine()
                    words(exact ? String(localized: "Points: how far the score would move if that one reading had sat at your normal. They do not add up to the score.")
                          : String(localized: "Raised or lowered: which way the score would move if that one reading had sat at your normal."), look)
                case .learning(let nights, let needed):
                    empty(String(localized: "Your first reasons come with your first score"),
                          String(localized: "Recovery needs \(needed) nights to learn your normal. After that, each reading is listed here with what it did to the score."), look)
                    HStack(spacing: 6) {
                        ForEach(0..<max(1, needed), id: \.self) { i in
                            Capsule().fill(Color(hex: i < nights ? look.scores.high : look.ring.track)).frame(height: 6)
                        }
                    }
                    .accessibilityHidden(true)
                    words(String(localized: "\(nights) of \(needed) nights"), look)
                case .noScore(let why):
                    empty(String(localized: "No score, so no reasons"), why ?? String(localized: "There was no recovery score on this day."), look)
                case .unexplained:
                    empty(String(localized: "No reasons for this score"), String(localized: "It came without the night's readings, so Aura can't say what raised or lowered it."), look)
                case nil:
                    words(" ", look)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopKitSurface(recipe: look))
            .noopKitOpen(inset: 18)
        }
    }

    private func words(_ text: String, _ look: NoopThemeRecipe) -> some View {
        Text(verbatim: text).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(look.quiet).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }

    private func empty(_ title: String, _ text: String, _ look: NoopThemeRecipe) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Text(verbatim: title).font(NoopHTMLFont.sans(NoopType.body, weight: .bold)).foregroundStyle(NoopHTMLColor.ink).fixedSize(horizontal: false, vertical: true)
            words(text, look)
        }
    }
}

struct NoopWhyLine: View {
    var body: some View { Rectangle().fill(.white.opacity(0.12)).frame(height: 1).accessibilityHidden(true) }
}

/// One reading: its figure, what it did, and where it stands in the wearer's normal.
struct NoopWhyRow: View {
    let recipe: NoopThemeRecipe
    let row: NoopScoreReasons.Row
    let exact: Bool
    /// On a raised box, not on the card itself.
    var raised = false

    private var color: Color { row.points == 0 ? recipe.quiet : Color(hex: row.points > 0 ? (recipe.words ?? recipe.scores).high : (recipe.words ?? recipe.scores).medium) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) { name; Spacer(minLength: 0); figure; verdict }
                VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                    name
                    HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) { figure; Spacer(minLength: 0); verdict }
                }
            }
            if let usual = row.usual { NoopWhyBar(ground: Color(hex: raised ? recipe.card.raised : recipe.card.fill), at: usual.at, color: color) }
            Text(verbatim: normal).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(recipe.quiet).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: row.reading.name))
        .accessibilityValue(Text(verbatim: [row.figure, Self.word(row.points, exact: exact), normal].filter { !$0.isEmpty }.joined(separator: ", ")))
    }

    private var name: some View {
        Text(verbatim: raised && row.reading == .breathing ? String(localized: "Breathing") : row.reading.name).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink).lineLimit(1)
    }
    private var figure: some View {
        NoopOutlineFigure(text: row.figure, size: 19, unitColor: recipe.quiet).foregroundStyle(NoopHTMLColor.ink)
    }
    private var verdict: some View {
        HStack(spacing: 4) {
            Image(systemName: row.points > 0 ? "arrow.up" : row.points < 0 ? "arrow.down" : "minus").font(.system(size: 11, weight: .semibold))
            Text(verbatim: Self.word(row.points, exact: exact)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).monospacedDigit()
        }
        .foregroundStyle(color).lineLimit(1)
    }

    static func word(_ points: Int, exact: Bool) -> String {
        if points == 0 { return String(localized: "no change") }
        let much = abs(points)
        if points > 0 { return exact ? String(localized: "raised \(much)") : String(localized: "raised") }
        return exact ? String(localized: "lowered \(much)") : String(localized: "lowered")
    }

    private var normal: String {
        if let usual = row.usual { return String(localized: "Your normal \(usual.low) to \(usual.high) \(usual.unit)") }
        if row.reading == .sleep { return String(localized: "Read against a fixed \(Int((RecoveryScorer.sleepPerfCenter * 100).rounded()))%, the same for everyone") }
        return String(localized: "Read against your own normal")
    }
}

/// The wearer's normal in the middle third of a track, and a dot at the reading.
struct NoopWhyBar: View {
    /// Behind it, so the dot stands clear of the track.
    let ground: Color
    let at: Double
    let color: Color

    var body: some View {
        Canvas { context, size in
            let y = size.height / 2, part = size.width / 3
            context.fill(Path(roundedRect: CGRect(x: 0, y: y - 3, width: size.width, height: 6), cornerRadius: 3), with: .color(.white.opacity(0.13)))
            context.fill(Path(roundedRect: CGRect(x: part, y: y - 3, width: part, height: 6), cornerRadius: 3), with: .color(Color(hex: 0x4B5F6E)))
            let x = min(size.width - 8, max(8, part * (1 + at)))
            context.fill(Path(ellipseIn: CGRect(x: x - 8, y: y - 8, width: 16, height: 16)), with: .color(ground))
            context.fill(Path(ellipseIn: CGRect(x: x - 5.75, y: y - 5.75, width: 11.5, height: 11.5)), with: .color(color))
        }
        .frame(height: 18)
        .accessibilityHidden(true)
    }
}
