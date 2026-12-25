import SwiftUI
import WhoopStore

/// The last twenty weeks of one score, a square a day in the score's own colours, and what share of the days each colour has.
struct NoopScoreCalendarCard: View {
    static let section = NoopPageSection(id: "score-calendar", title: "Score calendar", detail: "Twenty weeks of sleep, recovery or strain, a square a day",
                                         topic: .body, theme: NoopThemeRecipe.summit.id)
    static let weeks = 20

    enum Score: String, CaseIterable {
        case sleep, recovery, strain
        var name: String { ["sleep": "Sleep", "recovery": "Recovery", "strain": "Strain"][rawValue]! }
        var kind: NoopHeroScore.Kind { self == .sleep ? .sleep : self == .recovery ? .recovery : .strain }
        /// Where the middle and the high step begin: the bands every page names these scores by.
        var steps: (middle: Double, high: Double) {
            switch self {
            case .sleep: (70, 85)
            case .recovery: (34, 67)
            case .strain: (10.0 / 21 * 100, NoopTrainingDays.hard)
            }
        }
    }

    struct Loaded: Equatable, Sendable {
        var grid: NoopDayGrid
        var scores: [Score: NoopScoreDays]
    }

    /// The day Today shows, and its scores as the rings above have them.
    let last: Date
    let rings: NoopRingValues

    @Environment(Repository.self) private var repo
    @Environment(\.noopKit) private var kit
    @AppStorage("noop.card.scoreCalendar") private var chosen = Score.recovery
    @State private var loaded: Loaded?

    var body: some View {
        NoopScoreCalendarFace(recipe: kit ?? .summit, loaded: loaded, score: $chosen)
            .noopFrontTask(id: "\(Repository.localDayKey(last))|\(repo.refreshSeq)|\(rings.sleep ?? -1)|\(rings.recovery ?? -1)|\(rings.strain ?? -1)") {
                let days = repo.days, last = last
                let back = max(0, Calendar.current.dateComponents([.day], from: last, to: Date()).day ?? 0)
                let sleep = await repo.exploreSeries(key: "sleep_performance", source: "my-whoop", days: Self.weeks * 7 + back + 2)
                let today: [Score: Double?] = [.sleep: rings.sleep.map { min(1, $0) * 100 }, .recovery: rings.recovery, .strain: rings.strain]
                loaded = await Task.detached { Self.build(days: days, sleep: sleep, today: today, last: last) }.value
            }
    }

    /// Off the main thread. The shown day takes the rings' own scores, so the card never disagrees with them.
    nonisolated static func build(days: [DailyMetric], sleep: [(day: String, value: Double)], today: [Score: Double?], last: Date, calendar: Calendar = .current) -> Loaded {
        let grid = NoopDayGrid(weeks: weeks, to: last, calendar: calendar)
        let recent = days.suffix(weeks * 7 + 400)
        let by: [Score: [String: Double]] = [
            .sleep: Dictionary(sleep.map { ($0.day, $0.value) }, uniquingKeysWith: { _, new in new }),
            .recovery: recent.reduce(into: [:]) { $0[$1.day] = $1.recovery },
            .strain: recent.reduce(into: [:]) { $0[$1.day] = $1.strain },
        ]
        let scores = by.map { score, values in
            (score, NoopScoreDays(grid.days.enumerated().map { i, day in (i == grid.days.count - 1 ? today[score] ?? nil : nil) ?? values[day] }, steps: score.steps))
        }
        return Loaded(grid: grid, scores: Dictionary(uniqueKeysWithValues: scores))
    }
}

/// The card's drawing, for the picker's previews and the tests too.
struct NoopScoreCalendarFace: View {
    let recipe: NoopThemeRecipe
    /// Nil until the days have been read.
    let loaded: NoopScoreCalendarCard.Loaded?
    @Binding var score: NoopScoreCalendarCard.Score

    private static let left: CGFloat = 20, top: CGFloat = 22, gap: CGFloat = 3.5
    private var days: NoopScoreDays? { loaded?.scores[score] }

    /// Strain has no good or bad side: three depths of its own colour.
    private func color(_ step: Int) -> Color {
        guard score != .strain else { return recipe.score(.strain, 50).opacity([0.38, 0.66, 1][step]) }
        return Color(hex: [recipe.scores.low, recipe.scores.medium, recipe.scores.high][step])
    }

    private func bound(_ v: Double) -> String {
        guard score == .strain else { return "\(Int(v))" }
        return "\(Int(UnitFormatter.effortValue(v, scale: noopEffortScale).rounded()))"
    }

    /// The last whole number under a step.
    private func below(_ v: Double) -> String { Int(bound(v)).map { "\($0 - 1)" } ?? "" }

    private var title: String {
        guard let days else { return " " }
        if days.scored == 0 { return String(localized: "No scored days yet") }
        if score == .strain { return String(localized: "\(bound(score.steps.high)) or more on \(days.counts[2]) of \(days.scored) days") }
        return String(localized: "Green on \(days.counts[2]) of \(days.scored) days")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NoopKitTitle(recipe: recipe, text: String(localized: "Calendar · last 20 weeks"), topic: .neutral)
            Text(verbatim: title).font(recipe.headline).foregroundStyle(recipe.letters).padding(.top, NoopSpace.xs)
                .fixedSize(horizontal: false, vertical: true)
            if days?.scored == 0 {
                Text("One square a day, once it has a score.").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(recipe.quiet).padding(.top, NoopSpace.xxs)
            }
            NoopTabs(options: NoopScoreCalendarCard.Score.allCases.map { ($0.name, $0) }, selection: $score).padding(.top, NoopSpace.s)
            // Seven rows of a twentieth of the width beside the weekdays, under the months.
            Color.clear.aspectRatio(CGFloat(NoopScoreCalendarCard.weeks) / 7, contentMode: .fit)
                .padding(.bottom, Self.top - Self.left * 7 / CGFloat(NoopScoreCalendarCard.weeks))
                .overlay { Canvas { g, size in draw(g, size) } }
                .padding(.top, NoopSpace.s)
                .accessibilityElement()
                .accessibilityLabel(Text(verbatim: "\(score.name.noopLocalized), \(title)"))
            NoopFlowLayout(spacing: 12) {
                key(color(2), String(localized: "\(bound(score.steps.high)) and up"))
                key(color(1), "\(bound(score.steps.middle))–\(below(score.steps.high))")
                key(color(0), String(localized: "below \(bound(score.steps.middle))"))
                key(nil, String(localized: "no score"))
            }
            .padding(.top, NoopSpace.s)
            if let days, days.scored > 0 {
                Rectangle().fill(.white.opacity(0.1)).frame(height: 1).padding(.vertical, 15)
                HStack(alignment: .top, spacing: 14) {
                    ForEach([2, 1, 0], id: \.self) { step in share(step, days) }
                }
            }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .noopCardFill(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .noopAnimation(NoopMotion.swap, value: score)
    }

    private func draw(_ g: GraphicsContext, _ size: CGSize) {
        guard let loaded, let days else { return }
        let step = (size.width - Self.left) / CGFloat(NoopScoreCalendarCard.weeks), side = step - Self.gap
        func word(_ s: String, _ at: CGPoint, _ anchor: UnitPoint) {
            g.draw(Text(verbatim: s).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(recipe.quiet), at: at, anchor: anchor)
        }
        for month in loaded.grid.months {
            word(month.date.formatted(.dateTime.month(.narrow).locale(AppLanguage.activeLocale)), CGPoint(x: Self.left + step * CGFloat(month.column) + side / 2, y: 8), .center)
        }
        for (row, letter) in NoopDayGrid.letters().enumerated() where row % 2 == 0 { word(letter, CGPoint(x: 0, y: Self.top + step * CGFloat(row) + side / 2), .leading) }
        for i in days.values.indices {
            let box = CGRect(x: Self.left + step * CGFloat(i / 7), y: Self.top + step * CGFloat(i % 7), width: side, height: side)
            if let value = days.values[i] {
                g.fill(Path(roundedRect: box, cornerRadius: 3.5), with: .color(color(NoopScoreDays.step(value, score.steps)).opacity(0.9)))
            } else {
                g.stroke(Path(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 3.5), with: .color(Color(hex: recipe.ring.range)), lineWidth: 1)
            }
            if i == days.values.count - 1 {
                g.stroke(Path(roundedRect: box.insetBy(dx: -1.6, dy: -1.6), cornerRadius: 5), with: .color(recipe.letters), lineWidth: 1.6)
            }
        }
    }

    private func key(_ color: Color?, _ text: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(color ?? .clear).frame(width: 11, height: 11)
                .overlay { if color == nil { RoundedRectangle(cornerRadius: 3).strokeBorder(recipe.quiet, lineWidth: 1) } }
            Text(verbatim: text).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(recipe.quiet).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private func share(_ step: Int, _ days: NoopScoreDays) -> some View {
        let part = days.share(step), names = score == .strain ? ["Low", "Medium", "High"] : ["Red", "Yellow", "Green"]
        return VStack(alignment: .leading, spacing: 5) {
            NoopKitTitle(recipe: recipe, text: names[step].noopLocalized, topic: .neutral, small: true)
            NoopOutlineFigure(text: part.formatted(.percent.precision(.fractionLength(0)).locale(AppLanguage.activeLocale)), size: 23, unitColor: recipe.quiet).foregroundStyle(recipe.letters)
            GeometryReader { frame in
                Capsule().fill(Color(hex: recipe.ring.track))
                    .overlay(alignment: .leading) { if part > 0 { Capsule().fill(color(step)).frame(width: max(4, frame.size.width * part)) } }
            }
            .frame(height: 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
