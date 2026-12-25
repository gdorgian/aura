#if os(iOS)
import SwiftUI
import StrandFitness

/// The card a Fitness detail page is about.
enum NoopFitnessMetric: Hashable {
    case cardioLoad, muscularLoad, activeTime, activeEnergy, vo2, recovery, focus, zones, sets, volume

    var title: String {
        switch self {
        case .cardioLoad: "Cardio load"
        case .muscularLoad: "Muscular load"
        case .activeTime: "Active time"
        case .activeEnergy: "Active energy"
        case .vo2: "VO₂ max"
        case .recovery: "Heart rate recovery"
        case .focus: "Cardio focus"
        case .zones: "Heart rate zones"
        case .sets: "Working sets"
        case .volume: "Volume"
        }
    }
}

/// Routes every Fitness screen to its view.
struct NoopFitnessScreens: View {
    var navigation: NoopNavigation
    let fitness: NoopFitnessModel
    let layout: NoopFitnessSettings
    /// The route this draws, from the shell. Read from `navigation` instead, a tab's page was redrawn whenever
    /// the path changed, the page of a hidden tab too (phone log, 8 Dec 2026). Nil outside the shell.
    var shownRoute: NoopRoute? = nil
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        screen.noopFrontTask(id: "\(repo.refreshSeq)-\(fitness.changeTick)") { await fitness.load(repo: repo, profile: profile) }
    }

    @ViewBuilder
    private var screen: some View {
        switch shownRoute ?? navigation.route {
        case .fitnessDetail: NoopFitnessDetailScreen(navigation: navigation, fitness: fitness)
        case .fitnessMuscles: NoopFitnessMuscleGroupsScreen(navigation: navigation, fitness: fitness)
        case .fitnessEdit: NoopFitnessEditScreen(navigation: navigation, layout: layout)
        case .fitnessRoutine: NoopFitnessRoutineScreen(navigation: navigation, fitness: fitness)
        case .fitnessCalendar: NoopFitnessCalendarScreen(navigation: navigation, fitness: fitness)
        case .fitnessRoutineEdit: NoopFitnessRoutineEditor(navigation: navigation, fitness: fitness)
        case .fitnessBody: NoopFitnessBodyScreen(navigation: navigation)
        case .fitnessReport: NoopFitnessReportScreen(navigation: navigation, fitness: fitness)
        case .fitnessProgram: NoopFitnessProgramBuilder(navigation: navigation, fitness: fitness).environment(layout)
        case .fitnessHeatmap: NoopFitnessHeatmapScreen(navigation: navigation)
        case .fitnessGoals: NoopGoalsScreen(navigation: navigation)
        default: NoopFitnessHome(navigation: navigation, fitness: fitness, layout: layout)
        }
    }
}

// MARK: - Shared pieces

private struct NoopFitnessInSheetKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// True inside the Fitness detail sheet: pages draw the sheet's close header instead of Back.
    var noopFitnessInSheet: Bool {
        get { self[NoopFitnessInSheetKey.self] }
        set { self[NoopFitnessInSheetKey.self] = newValue }
    }
}

/// The Fitness detail pages as a native large sheet over the Fitness page, the same container the
/// metric details use: grabber, swipe down to dismiss, the page underneath stays where it was.
struct NoopFitnessSheet: View {
    var navigation: NoopNavigation
    let fitness: NoopFitnessModel
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @State private var scrollMemory = NoopScrollMemory()

    var body: some View {
        Group {
            switch navigation.fitnessSheet {
            case .fitnessMuscles: NoopFitnessMuscleGroupsScreen(navigation: navigation, fitness: fitness)
            default: NoopFitnessDetailScreen(navigation: navigation, fitness: fitness)
            }
        }
        .environment(\.noopFitnessInSheet, true)
        .environment(\.noopLiveBarInset, 0)
        // Its own scroll memory, fresh per presentation: the shared one restored the Fitness page's
        // offset into the sheet, which opened at the bottom of Muscle groups.
        .environment(\.noopScrollMemory, scrollMemory)
        .environment(\.noopScrollKey, "fitness-sheet")
        .task(id: "\(repo.refreshSeq)-\(fitness.changeTick)") { await fitness.load(repo: repo, profile: profile) }
        .noopSheet()
        .preferredColorScheme(.dark)
    }
}

struct NoopFitnessPage<Content: View>: View {
    var navigation: NoopNavigation
    let title: String
    var subtitle: String? = nil
    /// The page lays itself out in two columns on a wide window (`NoopScreen.columns`).
    var columns = false
    @ViewBuilder var content: Content
    @Environment(\.noopFitnessInSheet) private var inSheet

    var body: some View {
        if inSheet { sheetBody } else { pageBody }
    }

    /// Close button and centred title pinned above the scroll, as in the metric sheet.
    private var sheetBody: some View {
        NoopScreen(bottomInset: 32, topInset: 6) {
            VStack(alignment: .leading, spacing: 0) {
                if let subtitle {
                    Text(subtitle.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 12)
                }
                content
            }
        }
        .noopSheetHeader {
            NoopSheetHeader(title: title) { navigation.back() }
        }
        .background(NoopCanvasFill())
    }

    private var pageBody: some View {
        NoopScreen(topInset: 56, columns: columns) {
            VStack(alignment: .leading, spacing: 0) {
                NoopBackHeader(label: "Fitness", title: title) { navigation.back(or: .fitness) }
                    .padding(.bottom, 14)
                if let subtitle {
                    Text(subtitle.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                        // On a split page it stays before the fold, over the column it introduces.
                        .noopFirstColumn()
                }
                content.padding(.top, 18)
            }
            .modifier(NoopGlowCardPage())
        }
    }
}

/// A plain card for detail pages.
struct NoopFitnessPanel<Content: View>: View {
    /// An open section under a hairline with a sheet-sized title, as on the metric sheet (detail pages).
    var flat = false
    var label: String? = nil
    @ViewBuilder var content: Content
    @Environment(\.noopGlow) private var glow

    var body: some View {
        // Where the theme lights its cards, an open section is a card too.
        if flat, glow == nil {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                if let label {
                    Text(label.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                }
                content
            }
            .modifier(NoopMetricSection(flat: true))
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if let label {
                    if flat {
                        Text(label.noopLocalized).noopCardFont(.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    } else {
                        NoopSectionLabel(label)
                    }
                }
                content
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        }
    }
}

struct NoopFitnessRow: View {
    let title: String
    var detail: String? = nil
    let value: String
    var valueColor: Color = NoopHTMLColor.ink

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.noopLocalized).noopCardFont(.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                if let detail {
                    Text(detail.noopLocalized).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
            Spacer(minLength: 10)
            Text(value.noopLocalized).noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(valueColor)
        }
        .padding(.vertical, 4)
    }
}

private func fmtDate(_ d: Date) -> String { d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: - Muscle groups

/// Six weeks of one muscle's working sets as small bars, the 10–20 range drawn behind them; this week
/// is the last, brighter bar.
struct NoopFitnessWeeklySetBars: View {
    let weeks: [Double]
    let range: ClosedRange<Double>

    var body: some View { chartBody.noopChartZoom() }

    @ViewBuilder private var chartBody: some View {
        let ceiling = max(range.upperBound + 4, weeks.max() ?? 0)
        let h: CGFloat = 32
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(NoopHTMLColor.green.opacity(0.07))
                .frame(height: h * CGFloat((range.upperBound - range.lowerBound) / ceiling))
                .offset(y: -h * CGFloat(range.lowerBound / ceiling))
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { i, n in
                    let isNow = i == weeks.count - 1
                    let tint: Color = n > range.upperBound ? NoopHTMLColor.warm : n >= range.lowerBound ? NoopHTMLColor.green : NoopHTMLColor.inkSoft
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(tint.opacity(n == 0 ? 0.2 : isNow ? 0.95 : 0.45))
                        .frame(width: 7, height: max(2, h * CGFloat(min(n, ceiling) / ceiling)))
                }
            }
        }
        .frame(width: CGFloat(weeks.count) * 11, height: h, alignment: .bottom)
        .accessibilityElement()
        .accessibilityLabel("Last six weeks: \(weeks.map { String(format: "%.0f", locale: AppLanguage.activeLocale, $0) }.joined(separator: ", ")) sets")
    }
}

struct NoopFitnessMuscleGroupsScreen: View {
    enum Mode: String, CaseIterable { case freshness = "Freshness", sets = "Sets", load = "Muscular load", volume = "Volume" }

    /// The weekly working-set range the growth research centres on: clear gains from about ten hard sets a
    /// week per muscle, with returns flattening past about twenty. A reference line, not a target.
    static let setRange: ClosedRange<Double> = 10...20

    var navigation: NoopNavigation
    let fitness: NoopFitnessModel
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    @Environment(\.noopFitnessInSheet) private var inSheet
    @State private var mode: Mode = .freshness
    @State private var filter: MuscleFreshness.Status?
    @State private var dayOffset = 0
    @State private var leastFirst = true

    var body: some View {
        NoopFitnessPage(navigation: navigation, title: "Muscle groups", columns: true) {
            if let h = fitness.snapshot?.history {
                content(h)
            }
        }
        // In a sheet the page keeps Aura's look, as every sheet does.
        .noopFitnessCards(inSheet ? .noop : theme, .weights)
        .onAppear {
            if navigation.fitnessMusclesByLoad { mode = .load }
            navigation.fitnessMusclesByLoad = false
        }
    }

    @ViewBuilder
    private func content(_ h: NoopFitnessHistory) -> some View {
        let day = Calendar.current.date(byAdding: .day, value: -dayOffset, to: h.now) ?? h.now
        let fresh = Dictionary(uniqueKeysWithValues: h.freshness(asOf: day).map { ($0.group, $0) })
        let values: [FitnessMuscleGroup: Double] = switch mode {
        case .freshness: fresh.mapValues(\.percent)
        case .sets: h.setsByGroup(asOf: day)
        case .load: h.loadByGroup(asOf: day)
        case .volume: h.volumeByGroup(asOf: day)
        }
        let top = max(values.values.max() ?? 1, 0.0001)
        let weekly = mode == .sets ? h.weeklySetsByGroup(weeks: 6, endingAt: day) : []
        NoopSpreadStack(spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Mode.allCases, id: \.self) { m in
                        chip(m.rawValue, selected: mode == m) { noopWithAnimation(NoopMotion.swap) { mode = m; filter = nil } }
                    }
                }
            }
            .noopRowFade()
            NoopFitnessBodyMap(color: { g in color(g, mode: mode, values: values, fresh: fresh, top: top) })
                .frame(height: 300)
                .frame(maxWidth: .infinity)
                .modifier(NoopFitnessPlate())
            if mode == .freshness {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        chip("All", selected: filter == nil) { filter = nil }
                        ForEach([MuscleFreshness.Status.recovered, .fatigued, .depleted, .calibrating], id: \.self) { s in
                            chip(s.rawValue.capitalized, selected: filter == s, dot: NoopFitnessFreshnessCard.color(s)) { filter = s }
                        }
                    }
                }
                .noopRowFade()
            }
            HStack {
                arrow(.left, enabled: dayOffset < 41) { dayOffset += 1 }
                Text(dayOffset == 0 ? String(localized: "Today") : fmtDate(day))
                    .noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .frame(maxWidth: .infinity)
                arrow(.right, enabled: dayOffset > 0) { dayOffset -= 1 }
            }
            .padding(6)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            HStack {
                NoopSectionLabel(mode == .freshness ? "All muscles" : "Last seven days")
                Spacer()
                Button { leastFirst.toggle() } label: {
                    Text(leastFirst ? (mode == .freshness ? "Least recovered first" : "Most first")
                                    : (mode == .freshness ? "Most recovered first" : "Least first"))
                        .noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.blueLight)
                }
                .buttonStyle(NoopHTMLPressStyle())
            }
            let groups = FitnessMuscleGroup.allCases
                .filter { filter == nil || fresh[$0]?.status == filter }
                .sorted { a, b in
                    let va = values[a] ?? 0, vb = values[b] ?? 0
                    let asc = mode == .freshness ? leastFirst : !leastFirst
                    return asc ? va < vb : va > vb
                }
            VStack(spacing: 8) {
                ForEach(groups, id: \.self) { g in
                    HStack(spacing: 12) {
                        Circle().fill(color(g, mode: mode, values: values, fresh: fresh, top: top)).frame(width: 12, height: 12)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g.title.noopLocalized).noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            Text(line(g, values: values, fresh: fresh))
                                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        }
                        Spacer()
                        if mode == .freshness, let r = fresh[g] {
                            NoopFitnessDotMeter(percent: r.untracked ? 0 : r.percent, color: NoopFitnessFreshnessCard.color(r.status))
                        }
                        if mode == .sets {
                            NoopFitnessWeeklySetBars(weeks: weekly.map { $0[g] ?? 0 }, range: Self.setRange)
                        }
                    }
                    .padding(14)
                    .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous), inset: 14)
                    .noopCardRim(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                }
            }
            Text(mode == .freshness
                 ? "Freshness falls with each set and with the leg work in cardio, and recovers at each muscle's own pace — about a day and a half to halve for legs and lower back, less for arms, calves and abs."
                 : mode == .sets ? "Working sets in the seven days shown: a set counts once for its main muscle and half for each helper. Most growth studies see clear gains from about 10 hard sets a week per muscle, with less to gain past about 20. The bars are the last six weeks."
                 : mode == .load ? "Muscular load per muscle: hard sets count in full, easy ones less, helpers half."
                 : "Weight moved, credited to each exercise's main muscle.")
                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func line(_ g: FitnessMuscleGroup, values: [FitnessMuscleGroup: Double],
                      fresh: [FitnessMuscleGroup: MuscleFreshness.Reading]) -> String {
        switch mode {
        case .freshness:
            guard let r = fresh[g] else { return "" }
            if r.untracked { return String(localized: "No sets logged yet") }
            let status = (r.status == .calibrating ? "Calibrating" : r.status.rawValue.capitalized).noopLocalized
            return "\(status) · \(Int(r.percent.rounded()))%"
        case .sets:
            let n = values[g] ?? 0
            let count = n == n.rounded() ? "\(Int(n))" : String(format: "%.1f", locale: AppLanguage.activeLocale, n)
            let place = n == 0 ? String(localized: "none this week") : n < Self.setRange.lowerBound ? String(localized: "under 10")
                : n > Self.setRange.upperBound ? String(localized: "over 20") : String(localized: "in the 10–20 range")
            return String(localized: "\(count) sets · \(place)")
        case .load: return String(format: "%.0f load".noopLocalized, locale: AppLanguage.activeLocale, values[g] ?? 0)
        case .volume: return NoopFitnessFormat.kg(values[g] ?? 0)
        }
    }

    private func color(_ g: FitnessMuscleGroup, mode: Mode, values: [FitnessMuscleGroup: Double],
                       fresh: [FitnessMuscleGroup: MuscleFreshness.Reading], top: Double) -> Color {
        if let filter, fresh[g]?.status != filter { return Color.white.opacity(0.08) }
        switch mode {
        case .freshness:
            return NoopFitnessFreshnessCard.color(fresh[g]?.status ?? .calibrating).opacity(0.85)
        case .sets:
            let n = values[g] ?? 0
            if n <= 0 { return Color.white.opacity(0.1) }
            if n < Self.setRange.lowerBound { return NoopHTMLColor.green.opacity(0.22 + 0.4 * n / Self.setRange.lowerBound) }
            return n > Self.setRange.upperBound ? NoopHTMLColor.warm.opacity(0.85) : NoopHTMLColor.green.opacity(0.9)
        case .load, .volume:
            let v = (values[g] ?? 0) / top
            return v <= 0 ? Color.white.opacity(0.1) : (mode == .load ? NoopHTMLColor.warm : NoopHTMLColor.blush).opacity(0.25 + 0.7 * v)
        }
    }

    private func chip(_ t: String, selected: Bool, dot: Color? = nil, action: @escaping () -> Void) -> some View {
        NoopChip(title: t, dot: dot, isOn: selected, action: action)
    }

    private func arrow(_ d: NoopFixedChevron.Direction, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            NoopFixedChevron(direction: d, color: enabled ? NoopHTMLColor.inkSoft : NoopHTMLColor.chevronDim)
                .frame(width: 44, height: 40)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(!enabled)
    }
}

#endif
