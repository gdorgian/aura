import SwiftUI
import WhoopStore

/// Twelve weeks of training days, and a moon on every night that reached the wearer's need.
struct NoopTrainingGridCard: View {
    static let section = NoopPageSection(id: "training-grid", title: "Training and sleep", detail: "Twelve weeks of training days and nights that reached your need",
                                         topic: .fitness, theme: NoopThemeRecipe.summit.id)
    static let weeks = 12

    struct Loaded: Equatable, Sendable {
        var grid: NoopDayGrid
        var days: NoopTrainingDays
    }

    /// The day Today shows, and its strain as the rings above have it.
    let last: Date
    let strain: Double?

    @Environment(Repository.self) private var repo
    @Environment(\.noopKit) private var kit
    @State private var loaded: Loaded?

    var body: some View {
        NoopTrainingGridFace(recipe: kit ?? .summit, loaded: loaded)
            .noopFrontTask(id: "\(Repository.localDayKey(last))|\(repo.refreshSeq)|\(strain ?? -1)") {
                let days = repo.days, last = last, strain = strain
                let back = max(0, Calendar.current.dateComponents([.day], from: last, to: Date()).day ?? 0)
                // The list of activities as the wearer sees it: removed and hidden sessions are not in it. No heart rate is read.
                let sessions = await repo.workoutRows(days: Self.weeks * 7 + back + 2, reconcileHrCap: 0).map(\.startTs)
                loaded = await Task.detached { Self.build(days: days, sessions: sessions, strain: strain, last: last) }.value
            }
    }

    /// Off the main thread.
    nonisolated static func build(days: [DailyMetric], sessions: [Int], strain: Double?, last: Date, calendar: Calendar = .current) -> Loaded {
        let grid = NoopDayGrid(weeks: weeks, to: last, calendar: calendar), recent = days.suffix(weeks * 7 + 400)
        var hard: [String: Double] = recent.reduce(into: [:]) { $0[$1.day] = $1.strain }
        if let strain, let day = grid.days.last { hard[day] = strain }
        return Loaded(grid: grid, days: NoopTrainingDays(
            days: grid.days, asleep: recent.reduce(into: [:]) { $0[$1.day] = $1.totalSleepMin }, strain: hard,
            workouts: Set(sessions.map { NoopDayGrid.key(Date(timeIntervalSince1970: TimeInterval($0)), calendar) }), need: SleepModel.debtNeedMin(days: days)))
    }
}

struct NoopTrainingGridFace: View {
    let recipe: NoopThemeRecipe
    /// Nil until the days have been read.
    let loaded: NoopTrainingGridCard.Loaded?

    private static let left: CGFloat = 26, gap: CGFloat = 4.5
    /// Rest, trained, a hard day.
    private var fills: [Color] {
        let strain = recipe.score(.strain, 50)
        return [Color(hex: recipe.card.raised), strain.opacity(0.42), strain]
    }
    private var limit: String { "\(Int(UnitFormatter.effortValue(NoopTrainingDays.hard, scale: noopEffortScale).rounded()))" }

    private var title: String {
        guard let days = loaded?.days else { return " " }
        if days.trained == 0 { return String(localized: "No training days yet") }
        guard let week = days.perWeek else { return String(localized: "Training days so far: \(days.trained)") }
        return String(localized: "\(week.formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.activeLocale))) training days a week")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NoopKitTitle(recipe: recipe, text: String(localized: "Training and sleep · 12 weeks"), topic: .neutral)
            Text(verbatim: title).font(recipe.headline).foregroundStyle(recipe.letters).padding(.top, NoopSpace.xs)
                .fixedSize(horizontal: false, vertical: true)
            if let days = loaded?.days, days.trained == 0 {
                Text("A workout fills its square, and a night that reached your need adds a moon.").font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(recipe.quiet).padding(.top, NoopSpace.xxs).fixedSize(horizontal: false, vertical: true)
            }
            // Twelve columns beside the weekdays, seven rows.
            Color.clear.aspectRatio(CGFloat(NoopTrainingGridCard.weeks) / 7, contentMode: .fit)
                .padding(.bottom, 2 - Self.left * 7 / CGFloat(NoopTrainingGridCard.weeks))
                .overlay { Canvas { g, size in draw(g, size) } }
                .padding(.top, NoopSpace.m)
                .accessibilityElement()
                .accessibilityLabel(Text(verbatim: title))
            NoopFlowLayout(spacing: 12) {
                key(0, String(localized: "Rest day"))
                key(1, String(localized: "Under strain \(limit)"))
                key(2, String(localized: "\(limit) and up"))
                HStack(spacing: 6) {
                    Image(systemName: "moon.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(recipe.tone(.night))
                    Text("Slept your need").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(recipe.quiet).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
            .padding(.top, NoopSpace.s)
            if let days = loaded?.days, days.span > 0 {
                Rectangle().fill(.white.opacity(0.1)).frame(height: 1).padding(.vertical, 15)
                HStack(alignment: .top, spacing: 14) {
                    stat("Training days", days.trained, days.span, .move)
                    stat("Slept on target", days.onTarget, days.span, .night)
                }
            }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .noopCardFill(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
    }

    private func stat(_ name: String, _ count: Int, _ of: Int, _ topic: NoopGlowTopic) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xxs) {
            NoopKitTitle(recipe: recipe, text: name.noopLocalized, topic: .neutral, small: true)
            Text("\(count) of \(of)").font(recipe.figures == .serif ? NoopKitSerif.title(23) : recipe.font(23)).foregroundStyle(recipe.tone(topic))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func draw(_ g: GraphicsContext, _ size: CGSize) {
        guard let loaded else { return }
        let step = (size.width - Self.left) / CGFloat(NoopTrainingGridCard.weeks), side = step - Self.gap, fills = fills
        for (row, letter) in NoopDayGrid.letters().enumerated() {
            g.draw(Text(verbatim: letter).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(recipe.quiet), at: CGPoint(x: 0, y: step * CGFloat(row) + side / 2), anchor: .leading)
        }
        for i in loaded.days.levels.indices {
            let box = CGRect(x: Self.left + step * CGFloat(i / 7), y: 2 + step * CGFloat(i % 7), width: side, height: side), level = loaded.days.levels[i]
            g.fill(Path(roundedRect: box, cornerRadius: 5.5), with: .color(fills[level.rawValue]))
            if level == .rest { g.stroke(Path(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 5), with: .color(Color(hex: recipe.ring.range)), lineWidth: 1) }
            if loaded.days.slept[i] {
                let moon = level == .hard ? Color(hex: recipe.page.foot) : level == .trained ? recipe.letters : recipe.tone(.night)
                g.draw(Text(Image(systemName: "moon.fill")).font(.system(size: 11, weight: .semibold)).foregroundStyle(moon), at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
            }
            if i == loaded.days.levels.count - 1 {
                g.stroke(Path(roundedRect: box.insetBy(dx: -1.8, dy: -1.8), cornerRadius: 7), with: .color(recipe.letters), lineWidth: 1.6)
            }
        }
    }

    private func key(_ level: Int, _ text: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(fills[level]).frame(width: 12, height: 12)
                .overlay { if level == 0 { RoundedRectangle(cornerRadius: 3).strokeBorder(recipe.quiet, lineWidth: 1) } }
            Text(verbatim: text).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(recipe.quiet).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}
