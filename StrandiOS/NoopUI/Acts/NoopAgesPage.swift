#if os(iOS)
import SwiftUI
import Charts
import StrandAnalytics
import StrandDesign

// Your ages (redesign, 18 Nov 2026), after WHOOP's Healthspan: the body-age orb on a dark stage that
// docks into the header as the page scrolls, a week stepper that replays the orb's change, pace of aging,
// then each factor as a range bar (six-month average above, last 30 days below, signed years at the
// side) grouped Sleep / Movement / Heart, and the body-age trend. Everything follows the chosen week.

/// One factor as the page draws it.
struct AgesFactor: Identifiable, Equatable {
    let key: String
    let name: String
    let years: Double
    let sixMonth: Double?
    let thirtyDay: Double?
    let low: Double, high: Double
    /// Higher is better (false for resting heart rate).
    let higherBetter: Bool
    let unit: String
    /// Where this factor adds nothing, from the engine's own reference; nil where it is personal.
    let zero: Double?
    let perStep: String
    /// The wearer's own best 4-week average, which caps a suggested change; nil with too little history.
    var best: Double? = nil
    var id: String { key }

    func show(_ v: Double) -> String {
        switch key {
        case "sleep":
            let m = Int((v * 60).rounded())
            return "\(m / 60):\(String(format: "%02d", m % 60))"
        case "steps": return (v * 1000).formatted(.number.precision(.fractionLength(0)))
        case "rhr", "hrv", "consistency": return "\(Int(v.rounded()))"
        case "waist": return v.formatted(.number.precision(.fractionLength(2)))
        case "exercise", "strength": return "\(Int(v.rounded()))"
        case "alcohol": return (v / 14).formatted(.number.precision(.fractionLength(0...1)))
        case "nutrition": return "\(Int(v.rounded()))"
        default: return v.formatted(.number.precision(.fractionLength(1)))
        }
    }
    /// The number and its unit, apart, so the unit can be drawn small.
    func parts(_ v: Double) -> (String, String) {
        switch key {
        case "consistency": ("\(show(v))%", "")
        case "bodyfat": ("\(show(v))%", "")
        case "sleep": (show(v), String(localized: "h"))
        case "steps": (show(v), String(localized: "steps"))
        case "vo2max": (show(v), String(localized: "ml/kg/min"))
        case "rhr": (show(v), String(localized: "bpm"))
        case "hrv": (show(v), String(localized: "ms"))
        case "exercise", "strength": (show(v), String(localized: "min a week"))
        case "alcohol": (show(v), String(localized: "drinks a week"))
        case "nutrition": (show(v), String(localized: "food score"))
        default: (show(v), unit)
        }
    }
    func spoken(_ v: Double) -> String { let (n, u) = parts(v); return u.isEmpty ? n : "\(n) \(u)" }
    /// The bar's two ends, short: "40%", "5h", "2K", "42 bpm".
    func endLabel(_ v: Double) -> String {
        switch key {
        case "consistency": "\(Int(v))%"
        case "waist": v.formatted(.number.precision(.fractionLength(2)))
        case "bodyfat": "\(Int(v))%"
        case "sleep": String(localized: "\(Int(v))h")
        case "steps": "\(Int(v))K"
        case "rhr": String(localized: "\(Int(v)) bpm")
        case "hrv": String(localized: "\(Int(v)) ms")
        case "alcohol": "\(Int((v / 14).rounded()))"
        default: "\(Int(v))"
        }
    }
    func at(_ v: Double) -> CGFloat { CGFloat(min(max((v - low) / (high - low), 0), 1)) }
}

enum AgesData {
    /// The factors as they stood `ago` weeks back: both averages end at that week, and the years are the
    /// engine's result for that week.
    static func factors(_ r: NoopAgesRecord, ago: Int = 0) -> [AgesFactor] {
        r.drivers.compactMap { now -> AgesFactor? in
            let all = r.weeklyInputs[now.key] ?? []
            let weeks = Array(all.dropLast(min(ago, all.count)))
            let six = mean(Array(weeks.suffix(26)))
            let thirty = mean(Array(weeks.suffix(4)))
            let d = NoopAgesRecord.Driver(key: now.key, name: now.name,
                                          // The engine's own years for that week; today's when that week has none.
                                          years: (Array((r.weeklyYears[now.key] ?? []).dropLast(ago)).last ?? nil) ?? now.years)
            switch d.key {
            case "rhr": return .init(key: d.key, name: String(localized: "Resting heart rate"), years: d.years, sixMonth: six, thirtyDay: thirty,
                                     low: 42, high: 78, higherBetter: false, unit: "bpm", zero: r.currentInputs?.restingHRNorm,
                                     perStep: String(localized: "Each 10 bpm lower takes about 0.9 yr off."))
            case "vo2max": return .init(key: d.key, name: String(localized: "Cardio fitness"), years: d.years, sixMonth: six, thirtyDay: thirty,
                                        low: 30, high: 55, higherBetter: true, unit: "ml/kg/min", zero: thirty.map { $0 + d.years / 0.322 },
                                        perStep: String(localized: "Each 1 ml/kg/min more takes about 0.3 yr off."))
            case "consistency": return .init(key: d.key, name: String(localized: "Sleep regularity"), years: d.years, sixMonth: six, thirtyDay: thirty,
                                             low: 40, high: 100, higherBetter: true, unit: "%", zero: 75,
                                             perStep: String(localized: "Each 10 points more regular takes about 0.4 yr off."))
            case "steps": return .init(key: d.key, name: String(localized: "Daily movement"), years: d.years, sixMonth: six, thirtyDay: thirty,
                                       low: 2, high: 14, higherBetter: true, unit: "steps", zero: 7,
                                       perStep: String(localized: "Each 1,000 steps more takes about 0.6 yr off, up to 11,000."))
            case "hrv": return .init(key: d.key, name: String(localized: "HRV for your age"), years: d.years, sixMonth: six, thirtyDay: thirty,
                                     low: 30, high: 110, higherBetter: true, unit: "ms", zero: thirty.map { $0 / max(0.2, 1 - d.years / 1.386) },
                                     perStep: String(localized: "Each 10% above the norm for your age takes about 0.1 yr off."))
            case "waist": return .init(key: d.key, name: String(localized: "Waist to height"), years: d.years, sixMonth: six, thirtyDay: thirty,
                                       low: 0.40, high: 0.65, higherBetter: false, unit: "", zero: 0.5,
                                       perStep: String(localized: "Up to 0.5 it adds nothing; each 0.1 above adds about 1.9 yr."))
            case "bodyfat":
                let ref = r.currentInputs?.bodyFatReference ?? 25
                return .init(key: d.key, name: String(localized: "Body fat"), years: d.years, sixMonth: six, thirtyDay: thirty,
                             low: ref - 15, high: ref + 20, higherBetter: false, unit: "%", zero: ref,
                             perStep: String(localized: "Up to \(Int(ref))% it adds nothing; each 10 points above adds about 0.9 yr. From your scale, averaged over recent weigh-ins."))
            case "sleep": return .init(key: d.key, name: String(localized: "Hours of sleep"), years: d.years, sixMonth: six, thirtyDay: thirty,
                                       low: 5, high: 9, higherBetter: true, unit: "h", zero: 7.5,
                                       perStep: String(localized: "Anywhere from 7:00 to 8:00 adds nothing."))
            case "exercise": return .init(key: d.key, name: String(localized: "Exercise minutes"), years: d.years, sixMonth: six, thirtyDay: thirty,
                                          low: 0, high: 450, higherBetter: true, unit: "min", zero: 150,
                                          perStep: String(localized: "From your workouts; hard minutes count double. 150 a week adds nothing, none adds about 2 yr, 450 takes about 0.7 yr off."))
            case "strength": return .init(key: d.key, name: String(localized: "Strength training"), years: d.years, sixMonth: six, thirtyDay: thirty,
                                          low: 0, high: 240, higherBetter: true, unit: "min", zero: 0,
                                          perStep: String(localized: "From your workouts. 30 to 130 minutes a week takes about 1.4 yr off; it never adds years."))
            case "alcohol": return .init(key: d.key, name: String(localized: "Alcohol"), years: d.years, sixMonth: six, thirtyDay: thirty,
                                         low: 0, high: 420, higherBetter: false, unit: "g", zero: 100,
                                         perStep: String(localized: "From your logged drinks, 14 g each. Up to 7 a week adds nothing; 14 adds about 0.7 yr, 21 about 1.5 yr."))
            case "nutrition": return .init(key: d.key, name: String(localized: "Nutrition"), years: d.years, sixMonth: six, thirtyDay: thirty,
                                           low: 0, high: 100, higherBetter: true, unit: "", zero: 50,
                                           perStep: String(localized: "Your food score from logged meals, 7 days in 4 weeks at least. 50 adds nothing; 90 takes about 0.7 yr off, 10 adds about 0.7 yr."))
            default: return nil
            }
        }
        .map { f in var f = f; f.best = r.bests[f.key]; return f }
    }

    static func mean(_ values: [Double?]) -> Double? {
        let v = values.compactMap { $0 }
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }
}

// MARK: - Page

struct NoopAgesPage<Footer: View>: View {
    let record: NoopAgesRecord
    /// Opens a factor's history (its metric sheet), by factor key.
    var openTrend: (String) -> Void
    /// Opens Fitness › Body for the waist, which has no metric sheet. Nil hides that link.
    var openBody: (() -> Void)? = nil
    /// The back row of the page spread at the fold: the page it goes back to, and the way there. Nil in the sheet,
    /// whose header closes it.
    var back: (label: String, action: () -> Void)? = nil
    /// Fitness age, the method and health links and the disclaimer, from the screens around it.
    @ViewBuilder var footer: Footer

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopWindow) private var window
    @Environment(\.noopInSheet) private var inSheet
    @State private var scroll = AgesScroll()
    /// The spread's hero never docks: it stands before the fold while the rows scroll after it.
    @State private var restScroll = AgesScroll()
    @State private var week = AgesWeek()
    @State private var whatIf = AgesWhatIf()
    @State private var planOpen = false
    @State private var open: String?
    @State private var shown = false
    /// The groups opened to their bars (27 Nov 2026: each group is one row, until tapped).
    @State private var groupsOpen: Set<String> = []
    @State private var bloodBook = NoopLabBook()
    @State private var labSheet: NoopMetricSheetRequest?
    /// The smoking answer (`VitalityEngine.Smoking`), read by the ages load; empty when not answered.
    @AppStorage(NoopAgesRecord.smokingKey) private var smokingRaw = ""
    /// The first-time setup (questions and reveal), shown once and on demand from the Smoking row.
    @AppStorage(AgesSetupAnswers.doneKey) private var setupDone = false
    @State private var setupOpen = false
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile

    private var r: NoopAgesRecord { record }
    /// How many weeks back the chosen week is, matched by date: a week without a result is missing
    /// from the history, so its index alone would drift.
    /// Weeks back from now of the week on show (0 for this week).
    private var weeksAgo: Int {
        week.index.flatMap { i -> Int? in
            guard r.history.indices.contains(i), let at = r.weeklyInputDates.lastIndex(of: r.history[i].end) else { return nil }
            return r.weeklyInputDates.count - 1 - at
        } ?? 0
    }

    private var factors: [AgesFactor] { AgesData.factors(r, ago: weeksAgo) }

    /// What a group's years moved since the week before the one on show, from the engine's weekly years;
    /// nil when either week lacks every measure of it, or the move is under a twentieth.
    private func weekChange(_ keys: [String]) -> Double? {
        func total(_ back: Int) -> Double? {
            let values = keys.compactMap { k -> Double? in
                guard let w = r.weeklyYears[k], w.count > back else { return nil }
                return w[w.count - 1 - back]
            }
            return values.isEmpty ? nil : values.reduce(0, +)
        }
        guard let now = total(weeksAgo), let before = total(weeksAgo + 1) else { return nil }
        let change = ((now - before) * 10).rounded() / 10
        return abs(change) >= 0.1 ? change : nil
    }

    /// On a split window (the iPhone Duo open), outside a sheet, the page is a spread: the columns across the window.
    private var spread: (first: (x: CGFloat, width: CGFloat), second: (x: CGFloat, width: CGFloat))? {
        inSheet ? nil : window.panes(margin: NoopSpace.gutter)
    }

    var body: some View {
        Group {
            if let spread {
                spreadLayout(spread)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // The hero rides over what follows it once it docks.
                        AgesHero(record: r, scroll: scroll, selection: week, whatIf: whatIf).zIndex(1)
                        factorGroups
                        trendCard
                        footer
                            .padding(.bottom, 40)
                    }
                    .padding(.horizontal, NoopSpace.gutter)
                }
                .scrollIndicators(.hidden)
                .modifier(AgesDockTracking(scroll: scroll))
            }
        }
        .sheet(isPresented: $planOpen) {
            if let inputs = r.currentInputs {
                AgesPlanSheet(factors: factors, inputs: inputs, chronoAge: r.exactChronoAge) { planOpen = false }
                    .noopSheet()
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0), value: AgesTargets.shared.all)
        // Goals reads targets from the snapshot, so it follows every change made here.
        .onChange(of: AgesTargets.shared.all) { AgesTargets.shared.refresh(from: record) }
        .onAppear {
            if reduceMotion { shown = true } else { withAnimation(.spring(duration: 0.7, bounce: 0).delay(0.15)) { shown = true } }
        }
        // A target card opening a factor opens its group too, so the bar it points at is on screen.
        .onChange(of: open) { _, key in
            guard let key, let group = AgesGroups.all.first(where: { $0.keys.contains(key) }) else { return }
            groupsOpen.insert(group.title)
        }
        .task(id: "\(repo.deviceId)-\(repo.refreshSeq)") {
            await bloodBook.load(store: await repo.storeHandle(), deviceId: repo.deviceId)
        }
        .task {
            // First visit: the questions before the number, a beat after the page settles.
            guard !setupDone else { return }
            try? await Task.sleep(for: .milliseconds(450))
            setupOpen = true
        }
        .fullScreenCover(isPresented: $setupOpen) {
            AgesSetupFlow(bodyAge: { record.bodyAge }, chronoAge: record.exactChronoAge) { setupOpen = false }
        }
    }


    /// The spread: the back row, the hero and the trend before the fold, the factors and the footer after it, each
    /// side scrolling on its own. With the hero alone before the fold, the lower half of that side sat empty (Duo
    /// review, 17 Dec 2026).
    private func spreadLayout(_ spread: (first: (x: CGFloat, width: CGFloat), second: (x: CGFloat, width: CGFloat))) -> some View {
        HStack(alignment: .top, spacing: NoopWindowMetrics.foldGap) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let back { NoopAgeBackRow(label: back.label, action: back.action) }
                    AgesHero(record: r, scroll: restScroll, selection: week, whatIf: whatIf, docks: false)
                    trendCard
                }
                .padding(.top, Self.spreadTop)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .frame(width: spread.first.width)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    factorGroups
                    footer
                        .padding(.bottom, 40)
                }
                .padding(.top, Self.spreadTop)
            }
            .scrollIndicators(.hidden)
            .frame(width: spread.second.width)
        }
        .padding(.leading, spread.first.x)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The spread's columns start where a page's header does (`NoopScreen`'s top inset on the age pages).
    private static var spreadTop: CGFloat { 56 }

    // MARK: Factors

    private var factorGroups: some View {
        VStack(alignment: .leading, spacing: 14) {
            // The page's first answer: what to change now. This week only, as the plan's way in below.
            if let lever = r.lever, weeksAgo == 0 {
                AgesLeverLine(move: lever) {
                    NoopHaptics.play(.tick)
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.42, bounce: 0)) {
                        open = lever.factor.key
                        if let group = AgesGroups.all.first(where: { $0.keys.contains(lever.factor.key) }) { groupsOpen.insert(group.title) }
                    }
                }
            }
            // One card for the plan: the targets once there are any, otherwise a one-line way in. The plan
            // itself is chosen in its own sheet, so the page stays a page about you.
            if let inputs = r.currentInputs {
                if !AgesTargets.shared.all.isEmpty {
                    AgesTargetCard(factors: factors, inputs: inputs, targets: AgesTargets.shared, change: { planOpen = true }) { key in
                        NoopHaptics.play(.tick)
                        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.42, bounce: 0)) { open = key }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                } else if week.index == nil || week.index == r.history.count - 1 {
                    AgesPlanEntry(factors: factors, inputs: inputs) { planOpen = true }
                        .transition(.opacity)
                }
            }
            VStack(spacing: 10) {
                ForEach(AgesGroups.all, id: \.title) { group in
                    let rows = group.keys.compactMap { k in factors.first { $0.key == k } }
                    // Lifestyle always shows: it holds the smoking question even before anything is logged.
                    if !rows.isEmpty || group.title == "Lifestyle" {
                        groupCard(group.title, symbol: group.symbol, keys: group.keys, rows: rows)
                    }
                }
                bloodGroup
            }
        }
    }

    /// One group: a row with its ring, name and years; tapped, its bars open under it in the same card.
    private func groupCard(_ title: String, symbol: String, keys: [String], rows: [AgesFactor]) -> some View {
        let isOpen = groupsOpen.contains(title)
        // Smoking has no bar, only its answer; its years still count in the group and light its arc.
        let smoking = keys.contains("smoking") ? r.drivers.first { $0.key == "smoking" }?.years : nil
        let sum = rows.reduce(0) { $0 + $1.years } + (smoking ?? 0)
        let tone = AgesGroupRing.tone(sum)
        // A segment per measure the group can hold; one without a reading stays grey.
        let segments = keys.compactMap { k -> Color? in
            if let f = rows.first(where: { $0.key == k }) { return AgesGroupRing.tone(f.years) }
            if k == "smoking", let smoking { return smoking < 0.05 ? NoopHTMLColor.green : AgesGroupRing.tone(smoking) }
            return k == "waist" ? nil : NoopHTMLColor.faint.opacity(0.5)
        }
        return NoopHTMLCard(radius: 22, padding: 0) {
            VStack(spacing: 0) {
                Button { toggle(title) } label: {
                    groupHeader(title, symbol: symbol, segments: segments, tone: tone, isOpen: isOpen, change: weekChange(keys),
                                line: abs(sum) < 0.05 ? String(localized: "No effect on body age")
                                    : String(localized: "\(AgesFormat.plain(abs(sum))) years \(sum < 0 ? String(localized: "younger") : String(localized: "older"))"))
                }
                .buttonStyle(NoopHTMLPressStyle())
                if isOpen {
                    Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5).padding(.horizontal, 16)
                    // The key sits in the open card it explains, so opening a card moves nothing above it.
                    VStack(spacing: 0) {
                        if !rows.isEmpty { legend.padding(.horizontal, 16).padding(.top, 10) }
                        rowsStack(rows) { f, i in valueRow(f, index: i) }
                    }
                    .transition(.opacity.combined(with: .offset(y: -6)))
                    if keys.contains("smoking") {
                        if !rows.isEmpty { Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5).padding(.horizontal, 16) }
                        smokingRow(years: smoking)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// Smoking, asked once and changed here: never, when you quit, or now (Jha 2013). The answer stays on the
    /// phone; leaving it unanswered keeps it out of body age.
    private func smokingRow(years: Double?) -> some View {
        let answer = VitalityEngine.Smoking(rawValue: smokingRaw)
        let words: (VitalityEngine.Smoking) -> String = {
            switch $0 {
            case .never: String(localized: "Never smoked")
            case .quitBefore35: String(localized: "Quit before 35")
            case .quit35to44: String(localized: "Quit at 35–44")
            case .quit45to54: String(localized: "Quit at 45–54")
            case .quit55Plus: String(localized: "Quit at 55 or later")
            case .current: String(localized: "Smoke now")
            case .vapeOnly: String(localized: "Vape only")
            }
        }
        return HStack(spacing: 12) {
            NoopSectionLabel("Smoking", color: NoopHTMLColor.inkSoft)
            Spacer(minLength: 8)
            Menu {
                ForEach(VitalityEngine.Smoking.allCases, id: \.self) { s in
                    Button(words(s)) { smokingRaw = s.rawValue }
                }
                Button(String(localized: "Answer the questions again")) { setupOpen = true }
                if answer != nil { Button(String(localized: "Leave it out"), role: .destructive) { smokingRaw = "" } }
            } label: {
                HStack(spacing: 6) {
                    Text(answer.map(words) ?? String(localized: "Answer"))
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(answer == nil ? NoopHTMLColor.green : NoopHTMLColor.ink)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.chevronDim)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            if let years, answer != nil {
                Text(AgesFormat.years(years)).font(NoopHTMLFont.outfit(NoopType.subhead))
                    .foregroundStyle(years <= 0.05 ? NoopHTMLColor.green : NoopHTMLColor.warm)
                    .monospacedDigit()
                    .frame(width: 44)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private func toggle(_ title: String) {
        NoopHaptics.play(.tick)
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.42, bounce: 0)) {
            if groupsOpen.contains(title) { groupsOpen.remove(title) } else { groupsOpen.insert(title) }
        }
    }

    private func groupHeader(_ title: String, symbol: String, segments: [Color], tone: Color, isOpen: Bool,
                             change: Double? = nil, line: String) -> some View {
        HStack(spacing: 14) {
            AgesGroupRing(symbol: symbol, segments: segments, tone: tone, shown: shown)
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.noopLocalized).font(NoopHTMLFont.outfit(NoopType.body, weight: .light)).foregroundStyle(NoopHTMLColor.ink)
                Text(line).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(tone).monospacedDigit()
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 8)
            // This week against last, on the row it belongs to.
            if let change {
                HStack(spacing: 3) {
                    Image(systemName: change < 0 ? "arrow.down" : "arrow.up").font(.system(size: 10, weight: .bold))
                    Text(AgesFormat.plain(abs(change))).monospacedDigit()
                }
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                .foregroundStyle(change < 0 ? NoopHTMLColor.green : NoopHTMLColor.warm)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill((change < 0 ? NoopHTMLColor.green : NoopHTMLColor.warm).opacity(0.12)))
                .accessibilityLabel(Text("\(AgesFormat.plain(abs(change))) years \(change < 0 ? String(localized: "younger") : String(localized: "older")) than last week"))
                .transition(.opacity)
            }
            Image(systemName: "chevron.down")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.chevronDim)
                .rotationEffect(.degrees(isOpen ? 180 : 0))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background { AgesGroupWash(tone: tone) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(isOpen ? "Hides its measures" : "Shows its measures"))
    }

    /// Blood, after the strap's groups: Levine's PhenoAge from the nine markers, as its own row. Its years are
    /// blood age against real age, shown beside body age, not added to it (that waits for the engine merge).
    @ViewBuilder private var bloodGroup: some View {
        let states = Dictionary(bloodBook.markers.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let result = NoopBloodAge.compute(states: states, dateOfBirth: profile.dateOfBirth)
        let tests = NoopBloodAge.history(states: states, dateOfBirth: profile.dateOfBirth)
        let isOpen = groupsOpen.contains("Blood")
        let (line, tone): (String, Color) = {
            // Body age is weekly: a test from this week joins it on Monday.
            if case let .ready(_, _, tested) = result, tested > NoopAgesRecord.weekEnd(Date()) {
                return (String(localized: "New test · counts from Monday"), NoopHTMLColor.copy)
            }
            switch result {
            case .ready where abs(r.bloodYears) >= 0.05:
                // Blood now counts in body age: say what it moves it by, as the other groups do.
                return (String(localized: "\(AgesFormat.plain(abs(r.bloodYears))) years \(r.bloodYears < 0 ? String(localized: "younger") : String(localized: "older"))"),
                        AgesGroupRing.tone(r.bloodYears))
            case let .ready(years, realAge, _):
                let gap = years - realAge
                if abs(gap) < 0.05 { return (String(localized: "About your real age"), NoopHTMLColor.copy) }
                return (String(localized: "\(AgesFormat.plain(abs(gap))) years \(gap < 0 ? String(localized: "younger") : String(localized: "older"))"),
                        AgesGroupRing.tone(gap))
            case .missing:
                return result.counted == 0 && !result.hasUnusable ? (String(localized: "No results yet"), NoopHTMLColor.muted)
                    : (String(localized: "\(result.counted) of \(NoopBloodAge.keys.count) markers"), NoopHTMLColor.copy)
            case .noProfile:
                return (String(localized: "Confirm your date of birth"), NoopHTMLColor.muted)
            }
        }()
        // A segment per PhenoAge marker: lit when it counts, grey when still needed.
        let missing = Set(result.gaps.map(\.key))
        let segments = NoopBloodAge.keys.map { key -> Color in
            if case .noProfile = result { return NoopHTMLColor.faint.opacity(0.5) }
            return missing.contains(key) ? NoopHTMLColor.faint.opacity(0.5) : tone == NoopHTMLColor.muted ? NoopHTMLColor.faint.opacity(0.5) : tone
        }
        NoopHTMLCard(radius: 22, padding: 0) {
            VStack(spacing: 0) {
                Button { toggle("Blood") } label: {
                    groupHeader("Blood", symbol: "drop.fill", segments: segments, tone: tone, isOpen: isOpen, line: line)
                }
                .buttonStyle(NoopHTMLPressStyle())
                if isOpen {
                    VStack(alignment: .leading, spacing: 0) {
                        Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5).padding(.horizontal, 16)
                        // Blood age itself once there is a complete test, or why recorded results do not count; the
                        // nine markers always, recorded or not.
                        if result.isReady || result.hasUnusable {
                            NoopBloodAgeCard(result: result, tests: tests, bare: true).padding(16)
                            Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5).padding(.horizontal, 16)
                        }
                        ForEach(Array(NoopBloodAge.keys.enumerated()), id: \.element) { i, key in
                            bloodMarkerRow(key, state: states[key])
                            if i < NoopBloodAge.keys.count - 1 {
                                Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5).padding(.horizontal, 16)
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .offset(y: -6)))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .sheet(item: $labSheet) { request in
            NoopMetricSheet(metrics: request.metrics, selectedID: request.selectedID)
                .environment(repo)
                .noopSheet()
        }
    }

    /// One PhenoAge marker: its name, its latest result or that it is not recorded yet, and where it sits in
    /// its lab's range. A recorded one opens its sheet, the other recorded markers as chips.
    private func bloodMarkerRow(_ key: String, state: NoopLabMarkerState?) -> some View {
        let recorded = state?.isRecorded == true
        let zone = state.flatMap { s -> NoopMetric.Zone? in
            guard let v = s.latest?.value, let band = s.referenceText.flatMap(NoopLabBand.init) else { return nil }
            return band.zones.first { $0.range.contains(v) }
        }
        let unit = NoopLabUnit.pretty(state?.unit ?? "")
        return Button {
            guard recorded else { return }
            NoopLabSheetData.shared.states = Dictionary(bloodBook.markers.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            NoopLabSheetData.shared.owners = .init(NoopLabReports.all())
            let peers = NoopBloodAge.keys.filter { k in bloodBook.markers.first(where: { $0.key == k })?.isRecorded == true }
            labSheet = NoopMetricSheetRequest(metricID: NoopMetric.labID(key), group: "lab", peers: peers)
        } label: {
            HStack(spacing: 12) {
                Circle().fill(zone?.color ?? (recorded ? NoopHTMLColor.copy : NoopHTMLColor.faint.opacity(0.5)))
                    .frame(width: 7, height: 7)
                Text(NoopBloodAge.name(key).noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                    .foregroundStyle(recorded ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 8)
                if recorded, let state {
                    Text(unit.isEmpty ? state.valueText : "\(state.valueText) \(unit)")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                    if let zone {
                        Text(zone.label.noopLocalized).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(zone.color)
                    }
                } else {
                    Text("No readings yet").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(!recorded)
        .accessibilityElement(children: .combine)
    }

    // MARK: Shared pieces

    private var legend: some View {
        HStack(spacing: 14) {
            Spacer()
            Label { Text("6-month avg") } icon: { AgesTriangle(down: true).frame(width: 8, height: 6) }
            Label { Text("Last 30 days") } icon: { AgesTriangle(down: false).frame(width: 8, height: 6) }
        }
        .labelStyle(AgesLegendStyle())
        .font(NoopHTMLFont.sans(NoopType.eyebrow))
        .foregroundStyle(NoopQuietInk())
    }

    private func rowsStack<Row: View>(_ rows: [AgesFactor], @ViewBuilder row: @escaping (AgesFactor, Int) -> Row) -> some View {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, f in
                    Button {
                        NoopHaptics.play(.tick)
                        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.42, bounce: 0)) {
                            open = open == f.key ? nil : f.key
                        }
                    } label: { row(f, i) }
                    .buttonStyle(NoopHTMLPressStyle())
                    // Outside the row's button, so the what-if slider owns its drag.
                    if open == f.key {
                        detail(f)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 16)
                            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: -6)), removal: .opacity))
                    }
                    if i < rows.count - 1 { Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5).padding(.horizontal, 16) }
                }
            }
    }

    private func header(_ f: AgesFactor) -> some View {
        HStack {
            NoopSectionLabel(f.name, color: NoopHTMLColor.inkSoft)
            Spacer()
            Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.chevronDim)
                .rotationEffect(.degrees(open == f.key ? 180 : 0))
        }
    }

    private func valueRow(_ f: AgesFactor, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header(f)
            HStack(alignment: .center, spacing: 12) {
                AgesRangeBar(factor: f, shown: shown, delay: Double(index) * 0.05, expanded: open == f.key)
                yearsTag(f.years)
            }
        }
        .padding(16)
        .contentShape(Rectangle())
    }

    private func yearsTag(_ y: Double) -> some View {
        VStack(spacing: 0) {
            Text(AgesFormat.years(y)).font(NoopHTMLFont.outfit(NoopType.subhead))
                .foregroundStyle(y <= 0 ? NoopHTMLColor.green : NoopHTMLColor.warm)
                .contentTransition(.numericText(value: y))
            Text("years").font(NoopHTMLFont.sans(NoopType.eyebrow)).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(NoopQuietInk())
        }
        .frame(width: 44)
        .monospacedDigit()
    }

    private func detail(_ f: AgesFactor) -> some View {
        let better: Bool? = {
            guard let s = f.sixMonth, let t = f.thirtyDay, abs(t - s) > (f.high - f.low) * 0.01 else { return nil }
            return f.higherBetter ? t > s : t < s
        }()
        let (title, color): (String, Color) = f.years <= -0.05 ? (String(localized: "Taking years off"), NoopHTMLColor.green)
            : better == true ? (String(localized: "Moving the right way"), NoopHTMLColor.green)
            : (String(localized: "Room to gain"), NoopHTMLColor.warm)
        let trendLine: String = switch better {
        case true?: String(localized: "Your last 30 days are better than your six-month average.")
        case false?: String(localized: "Your last 30 days are behind your six-month average.")
        case nil: String(localized: "Your last 30 days match your six-month average.")
        }
        let zeroLine = f.key == "sleep" ? "" : f.zero.map { String(localized: "Adds nothing at \(f.spoken($0)).") + " " } ?? ""
        let thisWeek = week.index == nil || week.index == r.history.count - 1
        // This week: the engine's own targets for you. A past week: the general rule.
        var advice = (thisWeek ? r.currentInputs.flatMap { AgesAdvice.text(for: f, inputs: $0) } : nil)
            ?? (zeroLine + f.perStep)
        // Fitness age belongs here, as one plain line, not as a second age beside body age.
        if f.key == "vo2max", let fa = r.fitnessAge {
            advice += " " + String(localized: "On its own, your cardio fitness matches a typical \(Int(fa.rounded()))-year-old.")
        }
        return VStack(alignment: .leading, spacing: 8) {
            // Only for this week: the engine's inputs are kept for now, not for past weeks.
            if thisWeek, let inputs = r.currentInputs,
               AgesWhatIfControl.value(f.key, in: inputs) != nil {
                AgesWhatIfControl(factor: f, inputs: inputs, whatIf: whatIf)
                    .padding(.bottom, 6)
            }
            Text(title).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(color)
            Text(trendLine + " " + advice)
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            if AgesTargets.shared.all.contains(where: { $0.key == f.key }), let expect = AgesCoach.expect(f.key) {
                Label(expect, systemImage: "hourglass")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            let levers = AgesPace.levers(f.key)
            if !levers.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("HOW TO MOVE IT").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.3)
                        .foregroundStyle(NoopHTMLColor.copy)
                    ForEach(levers, id: \.self) { lever in
                        HStack(alignment: .top, spacing: 10) {
                            Circle().fill(lever.evidenced ? NoopHTMLColor.green : NoopHTMLColor.chevronDim)
                                .frame(width: 6, height: 6).padding(.top, 7)
                            Text(lever.text).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                                .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if levers.contains(where: \.evidenced) {
                        Text("Green: shown in studies. Grey: sound practice without a firm number.")
                            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                    }
                }
                .padding(.top, 6)
            }
            if let link = trendLink(f) {
            Button(action: link.action) {
                HStack(spacing: 6) {
                    Text(link.title).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).tracking(1.1)
                    Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .frame(minHeight: 44)
            }
            .buttonStyle(NoopHTMLPressStyle())
            }
        }
    }

    /// Where a factor's history lives: its metric sheet, or Fitness › Body for the waist.
    private func trendLink(_ f: AgesFactor) -> (title: String, action: () -> Void)? {
        if NoopAgesRecord.metricID(for: f.key) != nil { return (String(localized: "View trend").noopCaps, { openTrend(f.key) }) }
        if f.key == "waist", let openBody { return (String(localized: "View in Body").noopCaps, openBody) }
        return nil
    }

    private var trendCard: some View {
        Group {
            AgesRulerCard(realAge: r.exactChronoAge, bodyAge: r.bodyAge, book: bloodBook, dateOfBirth: profile.dateOfBirth)
            if r.history.count > 1 {
                NoopHTMLCard(radius: 22, padding: 16) {
                    AgesTrend(history: r.history, chronoAge: r.exactChronoAge, shown: shown)
                }
            }
            if let age = r.bodyAge, r.chronoAge > 0 {
                NoopHTMLCard(radius: 22, padding: 16) {
                    AgesProjection(bodyAge: age, whatIfAge: whatIf.age, chronoAge: r.exactChronoAge, pace: r.pace)
                }
            }
            NoopHTMLCard(radius: 22, padding: 16) {
                AgesPaceTrend(history: r.paceHistory, weeks: r.paceWeeks, shown: shown)
            }
        }
    }
}

/// Up to two targets, each a factor's value to reach, chosen from its what-if. Progress is this week's
/// value against where it stood when the target was set. Kept on the device until removed.
struct AgesTarget: Codable, Equatable, Identifiable {
    let key: String
    let target: Double
    let start: Double
    let setOn: Date
    var id: String { key }
}

@Observable final class AgesTargets {
    static let shared = AgesTargets()
    /// Enough for a whole plan; one factor at a time is still the usual case.
    static let most = 6
    private static let storeKey = "noop.ages.targets.v1"
    private(set) var all: [AgesTarget]

    private init() {
        all = (UserDefaults.standard.data(forKey: Self.storeKey))
            .flatMap { try? JSONDecoder().decode([AgesTarget].self, from: $0) } ?? []
    }
    func set(_ t: AgesTarget, record: NoopAgesRecord? = nil) {
        all.removeAll { $0.key == t.key }
        if all.count >= Self.most { all.removeFirst() }
        all.append(t)
        save()
        if let record { refresh(from: record) }
    }
    func remove(_ key: String) {
        all.removeAll { $0.key == key }; snapshot.removeAll { $0.key == key }; daily[key] = nil
        save(); saveDaily()
    }

    /// Each target's value as last seen on each day, the last three weeks, so the card can say what moved
    /// since yesterday. The plan is still judged on the 7-day average.
    private static let dailyKey = "noop.ages.targets.daily.v1"
    private(set) var daily: [String: [String: Double]] = (UserDefaults.standard.data(forKey: dailyKey))
        .flatMap { try? JSONDecoder().decode([String: [String: Double]].self, from: $0) } ?? [:]

    func note(_ key: String, value: Double, day: String) {
        var days = daily[key] ?? [:]
        guard days[day] != value else { return }
        days[day] = value
        for old in days.keys.sorted().dropLast(21) { days[old] = nil }
        daily[key] = days
        saveDaily()
    }

    /// The latest value saved on a day before `day`, with that day.
    func previous(_ key: String, before day: String) -> (day: String, value: Double)? {
        daily[key]?.filter { $0.key < day }.max { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    private func saveDaily() { UserDefaults.standard.set(try? JSONEncoder().encode(daily), forKey: Self.dailyKey) }

    /// Each target as Your ages last read it, for Goals and the Monday notice, which run without the page.
    struct Reading: Codable, Equatable, Identifiable {
        let key: String
        let name: String
        let nowText: String
        let targetText: String
        let progress: Double
        let worth: Double
        /// Where steady pace has it by the end of this week, and whether it is on pace: for Today's plan
        /// card, which runs without the page. Nil in snapshots saved before 22 Nov 2026.
        var aimText: String? = nil
        var onPace: Bool? = nil
        var id: String { key }
        var reached: Bool { progress >= 1 }
    }
    private(set) var snapshot: [Reading] = (UserDefaults.standard.data(forKey: "noop.ages.targets.snapshot"))
        .flatMap { try? JSONDecoder().decode([Reading].self, from: $0) } ?? []

    /// Re-read every target from a fresh record: this week's value, progress from where it was set, and
    /// what reaching it is worth by the engine.
    func refresh(from record: NoopAgesRecord) {
        guard let inputs = record.currentInputs else { return }
        let factors = AgesData.factors(record)
        let base = VitalityEngine.compute(inputs)?.bodyAge
        snapshot = all.compactMap { t in
            guard let f = factors.first(where: { $0.key == t.key }) else { return nil }
            let now = AgesWhatIfControl.value(t.key, in: inputs) ?? t.start
            let span = t.target - t.start
            let progress = span == 0 ? 1 : min(max((now - t.start) / span, 0), 1)
            let at = VitalityEngine.compute(AgesWhatIfControl.setting(t.key, to: t.target, in: inputs))?.bodyAge
            let weeksIn = max(0, Date().timeIntervalSince(t.setOn) / (7 * 86_400))
            let aim = AgesPace.expected(t.key, start: t.start, target: t.target, weeks: weeksIn.rounded(.down) + 1)
            let paced = AgesPace.expected(t.key, start: t.start, target: t.target, weeks: weeksIn)
            let expected = span == 0 ? 1 : min(max((paced - t.start) / span, 0), 1)
            return Reading(key: t.key, name: f.name, nowText: f.spoken(now), targetText: f.spoken(t.target),
                           progress: progress, worth: max(0, (base ?? 0) - (at ?? base ?? 0)),
                           aimText: f.spoken(aim), onPace: progress >= 1 || progress >= expected - 1e-9 || weeksIn < 1)
        }
        // Compared as values with what is saved, not as bytes: the same readings can encode with their keys in
        // another order.
        let saved = UserDefaults.standard.data(forKey: "noop.ages.targets.snapshot")
            .flatMap { try? JSONDecoder().decode([Reading].self, from: $0) }
        guard snapshot != saved else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(snapshot), forKey: "noop.ages.targets.snapshot")
    }
    func target(for key: String) -> AgesTarget? { all.first { $0.key == key } }
    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: Self.storeKey) }
}

/// This week's targets, on top of the factors: how far this week's value has come from where it started
/// toward the target, and what reaching it is worth by the engine, from today's inputs.
private struct AgesTargetCard: View {
    let factors: [AgesFactor]
    let inputs: VitalityEngine.Inputs
    let targets: AgesTargets
    var change: (() -> Void)? = nil
    let open: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Folded to one line per target (the full card is long). Kept between visits.
    @AppStorage("noop.ages.plan.folded") private var folded = false

    /// One target as the card reads it: where it stands, where steady pace would have it, what it is worth.
    private struct Line {
        let t: AgesTarget
        let f: AgesFactor
        let now: Double
        let progress: Double
        let expected: Double
        let worth: Double
        let weeksIn: Double
        let total: Int?
        /// The move since the last day saved before today, and that day.
        let delta: Double?
        let since: String?
        var reached: Bool { progress >= 1 }
        /// The move counts toward the target.
        var toward: Bool { (delta ?? 0) * (t.target - t.start) > 0 }
        var weeksLeft: Int? { total.map { max(1, $0 - Int(weeksIn.rounded(.down))) } }
        var onPace: Bool { reached || progress >= expected - 1e-9 }
    }

    private func line(_ t: AgesTarget, _ f: AgesFactor, base: Double?) -> Line {
        let now = AgesWhatIfControl.value(t.key, in: inputs) ?? t.start
        let span = t.target - t.start
        let progress = span == 0 ? 1 : min(max((now - t.start) / span, 0), 1)
        let at = VitalityEngine.compute(AgesWhatIfControl.setting(t.key, to: t.target, in: inputs))?.bodyAge
        let weeksIn = max(0, Date().timeIntervalSince(t.setOn) / (7 * 86_400))
        let paced = AgesPace.expected(t.key, start: t.start, target: t.target, weeks: weeksIn)
        let expected = span == 0 ? 1 : min(max((paced - t.start) / span, 0), 1)
        let prior = targets.previous(t.key, before: Repository.localDayKey(Date()))
        return Line(t: t, f: f, now: now, progress: progress, expected: expected,
                    worth: max(0, (base ?? 0) - (at ?? base ?? 0)), weeksIn: weeksIn,
                    total: AgesPace.weeks(t.key, from: t.start, to: t.target),
                    delta: prior.map { now - $0.value }, since: prior?.day)
    }

    var body: some View {
        let base = VitalityEngine.compute(inputs)?.bodyAge
        let lines = targets.all.compactMap { t in factors.first(where: { $0.key == t.key }).map { line(t, $0, base: base) } }
        var all = inputs
        for t in targets.all { all = AgesWhatIfControl.setting(t.key, to: t.target, in: all) }
        let after = VitalityEngine.compute(all)?.bodyAge
        let overall = lines.isEmpty ? 0 : lines.map(\.progress).reduce(0, +) / Double(lines.count)
        let toGo = lines.compactMap { $0.reached ? nil : $0.weeksLeft }.max()
        let week = Int((lines.map(\.weeksIn).max() ?? 0).rounded(.down)) + 1

        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 16) {
                ring(overall)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("YOUR PLAN").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.2)
                            .foregroundStyle(NoopHTMLColor.green)
                        Spacer()
                        if let change {
                            Button("Change", action: change)
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.inkSoft)
                                .buttonStyle(NoopHTMLPressStyle())
                                .frame(minHeight: 32)
                        }
                    }
                    if let base, let after, base - after > 0.05 {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(AgesFormat.plain(base)).font(NoopHTMLFont.outfit(NoopType.body, weight: .light)).foregroundStyle(NoopHTMLColor.copy)
                            Image(systemName: "arrow.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(NoopHTMLColor.green)
                            Text(AgesFormat.plain(after)).font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).foregroundStyle(NoopHTMLColor.ink)
                            Text("body age").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        }
                        .monospacedDigit()
                    }
                    HStack {
                        Text(toGo.map { String(localized: "Week \(week)") + " \u{00B7} " + String(localized: "about \($0) weeks to go") }
                             ?? String(localized: "Every target reached"))
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(toGo == nil ? NoopHTMLColor.green : NoopHTMLColor.inkSoft)
                        Spacer(minLength: 4)
                        Button {
                            NoopHaptics.play(.tick)
                            withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { folded.toggle() }
                        } label: {
                            Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.inkSoft)
                                .rotationEffect(.degrees(folded ? 0 : 180))
                                .frame(width: 32, height: 32)
                                .background(Circle().fill(Color.white.opacity(0.06)))
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                        .accessibilityLabel(folded ? "Show targets" : "Fold targets")
                    }
                }
            }
            if folded {
                VStack(spacing: 10) { ForEach(lines, id: \.t.key) { compact($0) } }
                    .transition(.opacity)
            } else {
                ForEach(lines, id: \.t.key) { row($0) }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(NoopThemeFade([NoopHTMLColor.green.opacity(0.16)], from: .topLeading, to: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(NoopHTMLColor.green.opacity(0.25), lineWidth: 0.5))
        .task(id: lines.map { "\($0.t.key)=\($0.now)" }.joined(separator: ",")) {
            let today = Repository.localDayKey(Date())
            // First open of the day with something moved toward its target: the ring lights once.
            if glowDay != today, lines.contains(where: { $0.toward && Self.moved($0) != nil }) {
                glowDay = today
                if !reduceMotion {
                    try? await Task.sleep(for: .milliseconds(400))
                    withAnimation(.easeOut(duration: 0.5)) { glow = true }
                    try? await Task.sleep(for: .milliseconds(1400))
                    withAnimation(.easeInOut(duration: 0.9)) { glow = false }
                }
            }
            for l in lines { targets.note(l.t.key, value: l.now, day: today) }
        }
    }

    @AppStorage("noop.ages.plan.glowDay") private var glowDay = ""
    @State private var glow = false

    /// The move in plain words ("180 steps", "12 min"), nil when it rounds to nothing.
    private static func moved(_ l: Line) -> String? {
        guard let d = l.delta else { return nil }
        let m = abs(d)
        let text: String
        switch l.f.key {
        case "sleep":
            let min = Int((m * 60).rounded())
            guard min > 0 else { return nil }
            text = String(localized: "\(min) min")
        default:
            let (n, u) = l.f.parts(m)
            guard Double(n.filter { $0.isNumber || $0 == "." }) ?? 0 > 0 else { return nil }
            text = u.isEmpty ? n : "\(n) \(u)"
        }
        return (d > 0 ? "+" : "\u{2212}") + text
    }

    /// "since yesterday", or the weekday for an older day.
    static func sinceText(_ day: String?) -> String {
        guard let day, let date = Repository.dayKeyDate(day) else { return "" }
        if Calendar.current.isDateInYesterday(date) { return String(localized: "since yesterday") }
        return String(localized: "since \(date.formatted(.dateTime.weekday(.wide)))")
    }

    /// The whole plan's progress: the mean of its targets', green from aqua.
    private func ring(_ value: Double) -> some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.08), lineWidth: 6)
            Circle().trim(from: 0, to: max(0.02, value))
                .stroke(AngularGradient(colors: [NoopHTMLColor.aqua, NoopHTMLColor.green], center: .center),
                        style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: NoopHTMLColor.green.opacity(glow ? 0.95 : 0.5), radius: glow ? 14 : 4)
            Text("\(Int((value * 100).rounded()))%").font(NoopHTMLFont.outfit(NoopType.footnote, weight: .medium)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink)
        }
        .frame(width: 58, height: 58)
        .scaleEffect(glow ? 1.08 : 1)
        .animation(reduceMotion ? nil : .spring(duration: 0.8, bounce: 0), value: value)
    }

    private func row(_ l: Line) -> some View {
        let hue = l.f.hue
        let perWeek = l.total.map { abs(l.t.target - l.t.start) / Double(max(1, $0)) }
        let status: (text: String, color: Color, symbol: String) = l.reached ? (String(localized: "Reached"), NoopHTMLColor.green, "checkmark.circle.fill")
            : l.weeksIn < 1 ? (String(localized: "Week 1"), hue, "flag.fill")
            : l.onPace ? (String(localized: "On pace"), NoopHTMLColor.green, "arrow.up.right.circle.fill")
            : (String(localized: "Behind pace"), NoopHTMLColor.warm, "exclamationmark.circle.fill")
        return Button { open(l.t.key) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: l.f.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(hue)
                        .frame(width: 30, height: 30).background(Circle().fill(hue.opacity(0.16)))
                    Text(l.f.name).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Spacer()
                    if !l.reached, l.worth > 0.05 {
                        Text("\u{2212}\(AgesFormat.plain(l.worth)) yr").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(hue)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(hue.opacity(0.14)))
                    }
                }
                bar(l, hue: hue)
                HStack {
                    Text("\(l.f.spoken(l.now)) now").foregroundStyle(NoopHTMLColor.inkSoft)
                    Spacer()
                    Text("target \(l.f.spoken(l.t.target))").foregroundStyle(NoopHTMLColor.copy)
                }
                .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit()
                if let moved = Self.moved(l) {
                    HStack(spacing: 5) {
                        Image(systemName: l.toward ? "arrow.up.right" : "arrow.down.right").font(.system(size: 10, weight: .bold))
                        Text("\(moved) \(Self.sinceText(l.since))")
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(l.toward ? NoopHTMLColor.green : NoopHTMLColor.warm)
                }
                HStack(spacing: 8) {
                    Label(status.text, systemImage: status.symbol)
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(status.color)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Capsule().fill(status.color.opacity(0.14)))
                    if !l.reached, let perWeek {
                        Text(AgesPlan.weekly(l.f, perWeek).noopCapitalizedFirst)
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !l.reached { thisWeek(l, hue: hue) }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [hue.opacity(0.10), Color.white.opacity(0.02)], startPoint: .leading, endPoint: .trailing)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(hue.opacity(0.2), lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel("\(l.f.name) target \(l.f.spoken(l.t.target)), now \(l.f.spoken(l.now)), \(status.text)")
    }

    /// What to do this week for this target: where to aim by the week's end, and its habits so far.
    private func thisWeek(_ l: Line, hue: Color) -> some View {
        let week = l.weeksIn.rounded(.down) + 1
        let aim = AgesPace.expected(l.t.key, start: l.t.start, target: l.t.target, weeks: week)
        // Week 1 is never behind: nothing has had time to move, as the row's own "Week 1" label says.
        let onPace = l.onPace || l.weeksIn < 1
        let habits = AgesCoach.thisWeek(l.t.key, weeksIn: l.weeksIn, onPace: onPace)
        let next = AgesCoach.weeksToNext(l.t.key, weeksIn: l.weeksIn, onPace: onPace)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text("THIS WEEK").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.2).foregroundStyle(hue)
                Spacer()
                Text("Aim for \(l.f.spoken(aim))").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
            }
            ForEach(habits, id: \.self) { habit in
                HStack(alignment: .top, spacing: 9) {
                    Circle().fill(hue).frame(width: 5, height: 5).padding(.top, 7)
                    Text(habit).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let next {
                Text(next == 1 ? "A new habit joins next week" : "A new habit joins in \(next) weeks")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
            } else if !onPace {
                Text("Behind pace: keep these habits going. The next one waits until you catch up.")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).fill(NoopHTMLColor.border))
    }

    /// Folded: one line per target, its icon, name, a short bar in its colour and how far along it is.
    private func compact(_ l: Line) -> some View {
        let hue = l.f.hue
        return Button { open(l.t.key) } label: {
            HStack(spacing: 10) {
                Image(systemName: l.f.symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(hue)
                    .frame(width: 24, height: 24).background(Circle().fill(hue.opacity(0.16)))
                Text(l.f.name).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1).frame(width: 118, alignment: .leading)
                bar(l, hue: hue)
                if Self.moved(l) != nil {
                    Image(systemName: l.toward ? "arrow.up.right" : "arrow.down.right").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(l.toward ? NoopHTMLColor.green : NoopHTMLColor.warm)
                }
                Text(l.reached ? "Done" : "\(Int((l.progress * 100).rounded()))%")
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(l.reached ? NoopHTMLColor.green : NoopHTMLColor.inkSoft)
                    .frame(width: 40, alignment: .trailing)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    /// Progress in the factor's colour, with a tick where a steady pace would have it by now.
    private func bar(_ l: Line, hue: Color) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.07))
                Capsule().fill(LinearGradient(colors: [hue.opacity(0.55), hue], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(8, g.size.width * l.progress))
                    .shadow(color: hue.opacity(0.5), radius: 4)
                if !l.reached, l.weeksIn >= 1 {
                    Capsule().fill(Color.white.opacity(0.75)).frame(width: 2, height: 14)
                        .offset(x: max(0, g.size.width * l.expected - 1))
                }
            }
        }
        .frame(height: 8)
        .animation(reduceMotion ? nil : .spring(duration: 0.7, bounce: 0), value: l.progress)
    }
}

/// How fast each factor can realistically move, and what moves it. Paces are per week in the factor's own
/// units, set at or below what studies report (research note: body-age-change-rates, 19 Nov 2026), so a
/// timeframe is a fair expectation rather than a best case. People respond differently; the copy says so.
enum AgesPace {
    struct Lever: Hashable { let text: String; let evidenced: Bool }

    /// Change per week toward better, as a positive number in the factor's units, at value `now`.
    static func perWeek(_ key: String, now: Double) -> Double? {
        switch key {
        case "rhr": 0.25                 // bpm: ~3–6 over 12–20 weeks of endurance training
        case "vo2max": now * 0.007       // ~8–13% over 12 weeks untrained
        case "hrv": now * 0.01           // medium effect over months of aerobic training
        case "steps": 0.15               // thousand a day: +645 at 12 weeks in adult trials, more with a counter
        case "consistency": 1.25         // points: no pooled figure; programmes run 6–12 weeks
        case "sleep": 0.125              // hours: 7.5 minutes a week
        case "waist": 0.0014             // ~1 cm a month at 178 cm
        case "bodyfat": 0.18             // points
        case "exercise": 15              // minutes a week: build by about 10% a week; no pooled figure
        case "strength": 10              // minutes a week: one short session added at a time; no pooled figure
        case "alcohol": 14               // grams a week: one drink fewer each week; no pooled figure
        case "nutrition": 2              // score points: one better swap a week; no pooled figure
        default: nil
        }
    }

    /// Whole weeks to go from `from` to `to` at the planning pace; nil when it cannot be said.
    static func weeks(_ key: String, from: Double, to: Double) -> Int? {
        guard let rate = perWeek(key, now: from), rate > 0 else { return nil }
        return max(1, Int((abs(to - from) / rate).rounded(.up)))
    }

    /// Where `start` should be after `weeks` at the planning pace, toward `target`.
    static func expected(_ key: String, start: Double, target: Double, weeks: Double) -> Double {
        guard let rate = perWeek(key, now: start) else { return target }
        let step = min(abs(target - start), rate * weeks)
        return start + (target >= start ? step : -step)
    }

    /// Whether the pace is backed by pooled studies, or is Aura's own estimate.
    static func isEstimate(_ key: String) -> Bool { ["consistency", "sleep", "waist", "bodyfat"].contains(key) }

    static func levers(_ key: String) -> [Lever] {
        switch key {
        case "hrv": [
            .init(text: String(localized: "Keep alcohol away from the evening. Even a drink or two lowers overnight HRV, more with each one."), evidenced: true),
            .init(text: String(localized: "Three or more easy aerobic sessions a week. HRV rises over months, not days."), evidenced: true),
            .init(text: String(localized: "Keep hard training and late meals out of the last hours before bed."), evidenced: false),
        ]
        case "rhr": [
            .init(text: String(localized: "Easy endurance work, 30 to 45 minutes, three to five times a week."), evidenced: true),
            .init(text: String(localized: "Skip alcohol on nights you want a low reading; it raises overnight heart rate."), evidenced: true),
            .init(text: String(localized: "Sleep enough: short nights push resting heart rate up the next day."), evidenced: false),
        ]
        case "vo2max": [
            .init(text: String(localized: "Two interval sessions a week, such as four hard four-minute efforts with easy recovery between."), evidenced: true),
            .init(text: String(localized: "Keep some easy volume around them; most gains come in the first 8 to 12 weeks."), evidenced: true),
            .init(text: String(localized: "Some people respond slowly. Keep going for 12 weeks before judging it."), evidenced: true),
        ]
        case "steps": [
            .init(text: String(localized: "Set a daily step target a little above your average and check it; counting alone raises steps."), evidenced: true),
            .init(text: String(localized: "A 10-minute walk after each meal adds about 3,000 steps a day."), evidenced: false),
            .init(text: String(localized: "Raise it in small steps; big jumps tend to fade after a few weeks."), evidenced: true),
        ]
        case "consistency": [
            .init(text: String(localized: "Wake at the same time every day, weekends included, within half an hour."), evidenced: false),
            .init(text: String(localized: "Get daylight soon after waking; it anchors the body clock."), evidenced: false),
            .init(text: String(localized: "Go to bed around the same time instead of catching up at weekends."), evidenced: false),
        ]
        case "sleep": [
            .init(text: String(localized: "Move lights-out 15 minutes earlier, then hold it for a week before the next 15."), evidenced: false),
            .init(text: String(localized: "No caffeine in the 8 hours before bed."), evidenced: false),
            .init(text: String(localized: "Keep the same wake time, so the extra sleep lands at night."), evidenced: false),
        ]
        case "exercise": [
            .init(text: String(localized: "Add one 30-minute session a week at a pace where talking is hard but possible."), evidenced: false),
            .init(text: String(localized: "Hard minutes count double: two 10-minute hard efforts equal 40 easy ones."), evidenced: true),
            .init(text: String(localized: "Record your workouts, so they count here."), evidenced: false),
        ]
        case "strength": [
            .init(text: String(localized: "Two short sessions a week of the big lifts or bodyweight moves are enough."), evidenced: true),
            .init(text: String(localized: "The benefit peaks around 30 to 60 minutes a week; more adds little."), evidenced: true),
            .init(text: String(localized: "Record them as strength workouts, so they count here."), evidenced: false),
        ]
        case "nutrition": [
            .init(text: String(localized: "Add a portion of vegetables or legumes to one meal a day."), evidenced: true),
            .init(text: String(localized: "Swap processed meat for fish, beans or nuts a few times a week."), evidenced: true),
            .init(text: String(localized: "Log your meals on most days, so the score reads your diet."), evidenced: false),
        ]
        case "alcohol": [
            .init(text: String(localized: "Keep it to 7 drinks a week or fewer; below that, body age counts nothing."), evidenced: true),
            .init(text: String(localized: "Choose drink-free days rather than smaller drinks every day."), evidenced: false),
            .init(text: String(localized: "Log each drink, so this stays accurate."), evidenced: false),
        ]
        case "waist", "bodyfat": [
            .init(text: String(localized: "A steady, small calorie deficit with enough protein; slow changes last."), evidenced: false),
            .init(text: String(localized: "Daily walking plus two strength sessions a week."), evidenced: false),
            .init(text: String(localized: "Measure the same way each time (morning, same spot), and judge by the monthly trend."), evidenced: false),
        ]
        default: []
        }
    }
}

/// Each factor's own colour and symbol on the Get younger sheet (19 Nov 2026), as the Trends cards wear them.
private extension AgesFactor {
    var hue: Color { AgesLook.hue(key) }
    var symbol: String { AgesLook.symbol(key) }
}

/// A factor's colour and symbol by key, for views outside this page (Today's plan card).
enum AgesLook {
    static func hue(_ key: String) -> Color {
        switch key {
        case "vo2max": NoopHTMLColor.green
        case "steps": NoopHTMLColor.volt
        case "consistency": NoopHTMLColor.night
        case "sleep": Color(hex: 0x6F7FE8)
        case "waist": NoopHTMLColor.blue
        case "bodyfat": NoopHTMLColor.warm
        case "rhr": NoopHTMLColor.blush
        case "hrv": NoopHTMLColor.aqua
        case "exercise": NoopHTMLColor.amber
        case "strength": NoopHTMLColor.blue
        case "alcohol": NoopHTMLColor.red
        case "nutrition": NoopHTMLColor.green
        default: NoopHTMLColor.green
        }
    }
    static func symbol(_ key: String) -> String {
        switch key {
        case "vo2max": "lungs.fill"
        case "steps": "figure.walk"
        case "consistency": "clock.arrow.circlepath"
        case "sleep": "moon.fill"
        case "waist": "ruler"
        case "bodyfat": "percent"
        case "rhr": "heart.fill"
        case "hrv": "waveform.path.ecg"
        case "exercise": "figure.run"
        case "strength": "dumbbell.fill"
        case "alcohol": "wineglass.fill"
        case "nutrition": "fork.knife"
        default: "sparkles"
        }
    }
}

/// "Get younger" for someone who does not want to pick a factor. Every change that would take years off at
/// the realistic pace (`AgesPace`) is a candidate, ranked by its years; Easy picks the best two for 8 weeks,
/// Steady three for 12, Hard all of them for 16, and My age goal the fewest weeks that reach a chosen body
/// age. The wearer can add or drop any candidate. The engine runs on the picked changes together.
enum AgesPlan: String, CaseIterable, Identifiable {
    case easy, steady, hard, goal
    var id: String { rawValue }
    var title: String {
        switch self { case .easy: "Easy"; case .steady: "Steady"; case .hard: "Hard"; case .goal: "My age goal" }
    }
    var spec: (factors: Int, weeks: Int)? {
        switch self { case .easy: (2, 8); case .steady: (3, 12); case .hard: (8, 16); case .goal: nil }
    }
    /// Each plan's own colour: calm to hard, then the goal apart.
    var hue: Color {
        switch self {
        case .easy: NoopHTMLColor.aqua
        case .steady: NoopHTMLColor.green
        case .hard: NoopHTMLColor.amber
        case .goal: Color(hex: 0x9A86FF)
        }
    }
    var symbol: String {
        switch self { case .easy: "leaf.fill"; case .steady: "figure.walk"; case .hard: "flame.fill"; case .goal: "target" }
    }

    struct Move: Identifiable, Equatable { let factor: AgesFactor; let from: Double; let to: Double; let years: Double; var id: String { factor.key } }

    /// Where a factor would be after `weeks` at the realistic pace, never past the end of its scale and
    /// never past the point where it stops paying (sleep is only moved into its 7 to 8 hour band), nor past the
    /// wearer's own best four weeks once there is enough history to know them.
    static func moved(_ f: AgesFactor, from v: Double, weeks: Int) -> Double {
        let better: Double = f.key == "sleep" ? (v < 7 || v > 8 ? 7.5 : v) : (f.higherBetter ? f.high : f.low)
        return AgesPace.expected(f.key, start: v, target: AgeLevers.capped(better, from: v, best: f.best), weeks: Double(weeks))
    }

    /// Every change worth at least 0.05 years after `weeks`, best first. `base` is the body age of
    /// `inputs` when the caller already has it, so a search over weeks computes it once.
    static func candidates(_ factors: [AgesFactor], inputs: VitalityEngine.Inputs, weeks: Int, base known: Double? = nil) -> [Move] {
        guard let base = known ?? VitalityEngine.compute(inputs)?.bodyAge else { return [] }
        return factors.compactMap { f in
            guard let v = AgesWhatIfControl.value(f.key, in: inputs) else { return nil }
            let to = moved(f, from: v, weeks: weeks)
            guard abs(to - v) > 1e-9,
                  let age = VitalityEngine.compute(AgesWhatIfControl.setting(f.key, to: to, in: inputs))?.bodyAge,
                  base - age > 0.05 else { return nil }
            return Move(factor: f, from: v, to: to, years: base - age)
        }
        .sorted { AgeLevers.outranks(($0.years, $0.factor.key), ($1.years, $1.factor.key)) }
    }

    /// Body age with these changes made together.
    static func age(_ moves: [Move], inputs: VitalityEngine.Inputs) -> Double? {
        var all = inputs
        for m in moves { all = AgesWhatIfControl.setting(m.factor.key, to: m.to, in: all) }
        return VitalityEngine.compute(all)?.bodyAge
    }

    /// The fewest weeks (up to a year) with every candidate that reaches `goal`; nil reached when none does.
    /// `moves` are the candidates at those weeks, as `candidates(_:inputs:weeks:)` gives them.
    static func weeks(toward goal: Double, _ factors: [AgesFactor], inputs: VitalityEngine.Inputs) -> (weeks: Int, reached: Bool, moves: [Move]) {
        guard let base = VitalityEngine.compute(inputs)?.bodyAge else { return (52, false, []) }
        var moves: [Move] = []
        for w in stride(from: 2, through: 52, by: 2) {
            moves = candidates(factors, inputs: inputs, weeks: w, base: base)
            if let a = age(moves, inputs: inputs), a <= goal + 0.05 { return (w, true, moves) }
        }
        return (52, false, moves)
    }

    /// The week-by-week step in plain words: "add about 150 steps a day each week".
    static func weekly(_ f: AgesFactor, _ perWeek: Double) -> String {
        switch f.key {
        case "steps": String(localized: "add about \(f.show(perWeek)) steps a day each week")
        case "consistency": String(localized: "about \(AgesFormat.plain(perWeek)) points more regular each week")
        case "sleep": String(localized: "about \(Int((perWeek * 60).rounded())) more minutes a night each week")
        case "waist": String(localized: "about \(AgesFormat.plain(perWeek * 178)) cm of waist a week")
        case "exercise", "strength": String(localized: "about \(Int(perWeek.rounded())) more minutes a week, each week")
        case "alcohol": String(localized: "one drink fewer a week, each week")
        case "nutrition": String(localized: "about \(Int(perWeek.rounded())) food score points more each week")
        // Too small to read per week (a quarter of a beat): say it per four weeks.
        default: f.show(perWeek) == "0" ? String(localized: "about \(f.spoken(perWeek * 4)) every 4 weeks")
            : String(localized: "about \(f.spoken(perWeek)) a week")
        }
    }
}

/// The change worth the most this month, in one line on the page itself; a tap opens that factor.
private struct AgesLeverLine: View {
    let move: AgesPlan.Move
    let open: () -> Void

    var body: some View {
        let f = move.factor
        Button(action: open) {
            HStack(spacing: 14) {
                Image(systemName: f.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(f.hue)
                    .frame(width: 40, height: 40).background(Circle().fill(f.hue.opacity(0.16)))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your biggest lever this month").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("\(f.name): from \(f.parts(move.from).0) to \(f.spoken(move.to)) could take about \(AgesFormat.plain(move.years)) years off. An estimate.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

/// The page's way in before any plan is set: one line with what the recommended plan would do.
private struct AgesPlanEntry: View {
    let factors: [AgesFactor]
    let inputs: VitalityEngine.Inputs
    let open: () -> Void

    var body: some View {
        let moves = Array(AgesPlan.candidates(factors, inputs: inputs, weeks: 12).prefix(3))
        let base = VitalityEngine.compute(inputs)?.bodyAge
        let after = AgesPlan.age(moves, inputs: inputs)
        Button(action: open) {
            HStack(spacing: 14) {
                Image(systemName: "flag.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(NoopHTMLColor.green)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(LinearGradient(colors: [NoopHTMLColor.green.opacity(0.30), NoopHTMLColor.aqua.opacity(0.14)],
                                                             startPoint: .topLeading, endPoint: .bottomTrailing)))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Get younger").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Group {
                        if let base, let after, !moves.isEmpty {
                            Text("A plan could take about \(AgesFormat.plain(base - after)) years off in 12 weeks")
                        } else {
                            Text("Choose a plan, or build your own")
                        }
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(NoopThemeFade([NoopHTMLColor.green.opacity(0.14)], from: .topLeading, to: .bottomTrailing)))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(NoopHTMLColor.green.opacity(0.25), lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

/// Choosing the plan: a preset picked for you, every candidate change listed with a tick you can take
/// off or put on, and the body age the picked set gives. Starting it replaces the current targets.
private struct AgesPlanSheet: View {
    let factors: [AgesFactor]
    let inputs: VitalityEngine.Inputs
    /// Exact years (`NoopAgesRecord.exactChronoAge`).
    let chronoAge: Double
    let close: () -> Void
    @AppStorage("noop.ages.plan.choice") private var choiceRaw = AgesPlan.steady.rawValue
    @State private var goal: Double = 0
    /// Keys the wearer added or dropped by hand, on top of the preset.
    @State private var added: Set<String> = []
    @State private var dropped: Set<String> = []
    /// Set once the plan starts: the sheet turns to its first week before it closes.
    @State private var started: [AgesPlan.Move]?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var memo = AgesPlanMemo()

    private var choice: AgesPlan { AgesPlan(rawValue: choiceRaw) ?? .steady }
    private var base: Double { plan().base }

    /// The engine's part of the sheet, worked out again only when the plan, the goal or the inputs
    /// change: ticking a row redraws the sheet, and the goal's week search alone runs the engine
    /// a few hundred times.
    private func plan() -> AgesPlanMemo {
        let key = AgesPlanMemo.Key(choice: choiceRaw, goal: choice == .goal ? goal : 0, factors: factors, inputs: inputs)
        guard memo.key != key else { return memo }
        let base = VitalityEngine.compute(inputs)?.bodyAge
        if let spec = choice.spec {
            memo.weeks = spec.weeks
            memo.reached = true
            memo.candidates = AgesPlan.candidates(factors, inputs: inputs, weeks: spec.weeks, base: base)
        } else {
            let found = AgesPlan.weeks(toward: goal, factors, inputs: inputs)
            memo.weeks = found.weeks
            memo.reached = found.reached
            memo.candidates = found.moves
        }
        memo.base = base ?? 0
        memo.key = key
        return memo
    }

    var body: some View {
        let made = plan()
        let (weeks, reached, candidates) = (made.weeks, made.reached, made.candidates)
        let preset = Set(candidates.prefix(choice.spec?.factors ?? candidates.count).map(\.id))
        let picked = candidates.filter { (preset.contains($0.id) || added.contains($0.id)) && !dropped.contains($0.id) }
        let after = AgesPlan.age(picked, inputs: inputs)

        ScrollView {
            if let started {
                firstWeek(started)
            } else {
            VStack(alignment: .leading, spacing: 18) {
                Text("Pick how hard to push. Aura picks the changes worth the most to you, at a pace people really manage. Tick or untick any of them.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(AgesPlan.allCases) { p in planTile(p) }
                }
                if choice == .goal {
                    HStack {
                        Text("Body age I want").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                        Spacer()
                        Stepper(value: $goal, in: max(20, base - 10)...max(20, base - 0.5), step: 0.5) {
                            Text(AgesFormat.plain(goal)).font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).monospacedDigit()
                                .contentTransition(.numericText(value: goal))
                        }
                        .fixedSize()
                    }
                }

                if candidates.isEmpty {
                    Text("Nothing to suggest right now: every factor is at your own best of the last year, or already where it adds nothing.")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                } else {
                    resultCard(after: picked.isEmpty ? nil : after, weeks: weeks, reached: reached)

                    Text("YOUR CHANGES").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.2)
                        .foregroundStyle(NoopHTMLColor.copy).padding(.top, 4)
                    VStack(spacing: 8) {
                            ForEach(Array(candidates.enumerated()), id: \.element.id) { i, m in
                                let on = picked.contains { $0.id == m.id }
                                Button {
                                    NoopHaptics.play(.tick)
                                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
                                        if on {
                                            added.remove(m.id); if preset.contains(m.id) { dropped.insert(m.id) }
                                        } else {
                                            dropped.remove(m.id); if !preset.contains(m.id) { added.insert(m.id) }
                                        }
                                    }
                                } label: {
                                    changeRow(m, on: on, weeks: weeks)
                                }
                                .buttonStyle(NoopHTMLPressStyle())
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                    }
                    Text("Changes overlap, so the plan's total is less than the rows added up. Paces are typical; people differ.")
                        .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                    NoopActionButton(title: "Start this plan", systemImage: "flag.fill", enabled: !picked.isEmpty) {
                        for t in AgesTargets.shared.all { AgesTargets.shared.remove(t.key) }
                        for m in picked {
                            AgesTargets.shared.set(AgesTarget(key: m.factor.key, target: m.to, start: m.from, setOn: Date()))
                        }
                        NoopHaptics.play(.save)
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { started = picked }
                    }
                    .environment(\.noopAccent, NoopAccent(fill: choice.hue))
                    if !AgesTargets.shared.all.isEmpty {
                        NoopActionButton(title: "Clear my plan", variant: .plain) {
                            for t in AgesTargets.shared.all { AgesTargets.shared.remove(t.key) }
                            close()
                        }
                    }
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
            }
        }
        .noopSheetHeader { NoopSheetHeader(title: "Get younger", close: close) }
        .onAppear { if goal == 0 { goal = max(20, (base - 2).rounded()) } }
    }

    /// Right after Start: what to do in the first week, one habit and one aim for each change.
    private func firstWeek(_ moves: [AgesPlan.Move]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your first week").font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).foregroundStyle(NoopHTMLColor.ink)
            Text("One habit for each change. A new one joins every four weeks while you keep pace. Your plan card here and on Today shows it each week.")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(moves) { m in
                let hue = m.factor.hue
                let aim = AgesPace.expected(m.factor.key, start: m.from, target: m.to, weeks: 1)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: m.factor.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(hue)
                            .frame(width: 30, height: 30).background(Circle().fill(hue.opacity(0.16)))
                        Text(m.factor.name).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        Spacer()
                        Text("Aim for \(m.factor.spoken(aim))").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(hue).monospacedDigit()
                    }
                    if let habit = AgesCoach.habits(m.factor.key).first {
                        Text(habit).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(hue.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(hue.opacity(0.2), lineWidth: 0.5))
            }
            NoopActionButton(title: "Got it", systemImage: "checkmark", action: close)
                .environment(\.noopAccent, NoopAccent(fill: choice.hue))
                .padding(.top, 4)
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.top, NoopSpace.s)
        .padding(.bottom, NoopSpace.xxl)
        .transition(.opacity)
    }

    /// A plan as a tile in its own colour: its name, then its weeks and how many changes.
    private func planTile(_ p: AgesPlan) -> some View {
        let on = choice == p
        let detail: String = p.spec.map { String(localized: "\($0.weeks) weeks \u{00B7} \($0.factors >= 8 ? String(localized: "every change") : String(localized: "\($0.factors) changes"))") }
            ?? String(localized: "Pick a body age")
        return Button {
            NoopHaptics.play(.tick)
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.3)) {
                choiceRaw = p.rawValue; added = []; dropped = []
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: p.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? NoopHTMLColor.canvas : p.hue)
                    .frame(width: 30, height: 30).background(Circle().fill(on ? p.hue : p.hue.opacity(0.16)))
                Text(p.title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text(detail).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(on ? NoopHTMLColor.inkSoft : NoopHTMLColor.copy)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(on ? AnyShapeStyle(LinearGradient(colors: [p.hue.opacity(0.32), p.hue.opacity(0.10)], startPoint: .topLeading, endPoint: .bottomTrailing))
                         : AnyShapeStyle(NoopThemeFill())))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(on ? p.hue.opacity(0.6) : NoopHTMLColor.border, lineWidth: on ? 1 : 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .sensoryFeedback(.selection, trigger: on)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Body age now and after the plan, large, in the plan's colour.
    @ViewBuilder
    private func resultCard(after: Double?, weeks: Int, reached: Bool) -> some View {
        let tone = reached ? choice.hue : NoopHTMLColor.warm
        VStack(alignment: .leading, spacing: 10) {
            if let after {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(AgesFormat.plain(base)).font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.copy)
                    Image(systemName: "arrow.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(tone)
                    Text(AgesFormat.plain(after)).font(NoopHTMLFont.outfit(NoopType.title2, weight: .light)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink)
                        .contentTransition(.numericText(value: after))
                    Text("body age").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
                Text(reached ? String(localized: "In \(weeks) weeks: \(AgesFormat.plain(base - after)) years younger than now\(chronoAge > 0 ? String(localized: ", \(AgesFormat.plain(chronoAge - after)) under your age") : "").")
                             : String(localized: "Not within a year at a realistic pace, staying within your own best. This is the closest."))
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(reached ? NoopHTMLColor.inkSoft : NoopHTMLColor.warm)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Tick at least one change.").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(NoopThemeFade([tone.opacity(0.22)], from: .topLeading, to: .bottomTrailing)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(tone.opacity(0.3), lineWidth: 0.5))
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: choiceRaw)
    }

    /// One change in its factor's colour: icon, name, from and to, the weekly step, and its years.
    private func changeRow(_ m: AgesPlan.Move, on: Bool, weeks: Int) -> some View {
        let hue = m.factor.hue
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: m.factor.symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on ? AnyShapeStyle(hue) : AnyShapeStyle(NoopQuietInk()))
                .frame(width: 32, height: 32).background(Circle().fill((on ? hue : NoopHTMLColor.faint).opacity(0.16)))
            VStack(alignment: .leading, spacing: 4) {
                Text(m.factor.name).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(on ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                // The unit once, at the end: "46.5 → 49.1 ml/kg/min" stays on one line.
                Text("\(m.factor.parts(m.from).0) \u{2192} \(m.factor.spoken(m.to))")
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).monospacedDigit()
                    .foregroundStyle(on ? AnyShapeStyle(hue) : AnyShapeStyle(NoopQuietInk()))
                Text(AgesPlan.weekly(m.factor, abs(m.to - m.from) / Double(weeks)))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 8) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20)).foregroundStyle(on ? hue : NoopHTMLColor.chevronDim)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
                Text("\u{2212}\(AgesFormat.plain(m.years)) yr").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(on ? AnyShapeStyle(hue) : AnyShapeStyle(NoopQuietInk()))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill((on ? hue : NoopHTMLColor.faint).opacity(0.14)))
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(on ? AnyShapeStyle(NoopThemeFade([hue.opacity(0.12)], from: .leading, to: .trailing))
                     : AnyShapeStyle(NoopThemeFill().opacity(0.6))))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(on ? hue.opacity(0.25) : NoopHTMLColor.border, lineWidth: 0.5))
        .contentShape(Rectangle())
    }
}

/// The plan sheet's last engine result and what it was worked out from. A plain class, so filling it
/// while the sheet draws does not redraw the sheet.
private final class AgesPlanMemo {
    struct Key: Equatable {
        let choice: String
        let goal: Double
        let factors: [AgesFactor]
        let inputs: VitalityEngine.Inputs
    }
    var key: Key?
    var weeks = 0
    var reached = true
    var candidates: [AgesPlan.Move] = []
    var base = 0.0
}

/// A factor's what-if: the body age the engine gives with that one input moved. Nil when nothing moves.
@Observable private final class AgesWhatIf {
    var age: Double?
    var key: String?
}

/// The opened row's advice for this week, from the engine with your own inputs: where the factor stops
/// adding years for you (your expected VO₂ max and HRV norm, not a population number), what reaching it
/// is worth, and one realistic step with its exact effect.
private enum AgesAdvice {
    static func text(for f: AgesFactor, inputs: VitalityEngine.Inputs) -> String? {
        guard let now = AgesWhatIfControl.value(f.key, in: inputs),
              let base = VitalityEngine.compute(inputs)?.bodyAge else { return nil }
        func gain(at v: Double) -> Double? {
            VitalityEngine.compute(AgesWhatIfControl.setting(f.key, to: v, in: inputs)).map { base - $0.bodyAge }
        }
        func yr(_ y: Double) -> String {
            let n = AgesFormat.plain(abs(y))
            return abs(y) >= 0.95 && abs(y) < 1.05 ? String(localized: "\(n) year", comment: "Body age years, 1.0")
                : String(localized: "\(n) years", comment: "Body age years with one decimal, e.g. 1.4 years")
        }

        // Where it adds nothing, for you.
        let zero: Double? = switch f.key {
        case "rhr": inputs.restingHRNorm
        case "consistency": 75
        case "steps": 7
        case "sleep": now < 7 ? 7 : (now > 8 ? 8 : nil)
        case "vo2max": inputs.expectedVO2max
        case "hrv": inputs.rmssdNorm
        case "waist": 0.5
        case "bodyfat": inputs.bodyFatReference
        case "exercise": 150
        case "alcohol": 100
        case "nutrition": 50
        default: nil
        }
        var parts: [String] = []
        if f.key == "sleep" && zero == nil {
            parts.append(String(localized: "You sleep between 7 and 8 hours, where sleep length adds nothing."))
        } else if let zero {
            let past = f.higherBetter ? now > zero : now < zero
            if past, let g = gain(at: zero), g < -0.05 {
                parts.append(f.higherBetter
                    ? String(localized: "At \(f.spoken(zero)) it adds nothing; you are above that, so it is taking \(yr(g)) off.")
                    : String(localized: "At \(f.spoken(zero)) it adds nothing; you are below that, so it is taking \(yr(g)) off."))
            } else if let g = gain(at: zero), g > 0.05 {
                parts.append(String(localized: "Reaching \(f.spoken(zero)), where it adds nothing, takes \(yr(g)) off."))
            }
        }
        // One realistic step toward better, with its exact effect.
        let step: (Double, String)? = switch f.key {
        case "rhr": (now - 3, String(localized: "3 bpm lower"))
        case "steps": now < 11 ? (now + 1, String(localized: "1,000 more steps a day")) : nil
        case "consistency": now < 100 ? (min(100, now + 5), String(localized: "5 points more regular")) : nil
        case "sleep": now < 7.5 ? (now + 0.5, String(localized: "30 more minutes a night")) : (now > 8 ? (now - 0.5, String(localized: "30 minutes less a night")) : nil)
        case "vo2max": (now + 2, String(localized: "2 ml/kg/min more"))
        case "hrv": (now + 5, String(localized: "5 ms more"))
        case "waist": now > 0.5 ? (now - 0.03, String(localized: "about 5 cm off your waist")) : nil
        case "bodyfat": (inputs.bodyFatReference ?? 0) < now ? (now - 2, String(localized: "2 points less body fat")) : nil
        case "exercise": now < 450 ? (now + 30, String(localized: "30 more minutes a week")) : nil
        case "strength": now < 30 ? (30, String(localized: "30 minutes of strength a week")) : nil
        case "alcohol": now > 100 ? (max(100, now - 28), String(localized: "2 fewer drinks a week")) : nil
        case "nutrition": now < 90 ? (min(90, now + 10), String(localized: "10 points more on your food score")) : nil
        default: nil
        }
        // A step that already reaches the zero point would repeat the sentence before it.
        let zeroGain = zero.flatMap { gain(at: $0) }
        if let (target, words) = step, let g = gain(at: target), g > 0.05,
           zeroGain.map({ abs($0 - g) >= 0.05 }) ?? true {
            parts.append(String(localized: "One step: \(words) takes \(yr(g)) off."))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// "What if" for one factor: drag its value and the engine runs again with only that input changed,
/// overlap adjustment and limits included, so the age shown is the one the app would report. The orb
/// previews it live; closing the row or going back to now clears it.
private struct AgesWhatIfControl: View {
    let factor: AgesFactor
    let inputs: VitalityEngine.Inputs
    let whatIf: AgesWhatIf
    var targets = AgesTargets.shared
    @State private var value: Double = 0
    @State private var ready = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The factor's input in the units its bar is drawn in.
    static func value(_ key: String, in i: VitalityEngine.Inputs) -> Double? {
        switch key {
        case "rhr": i.restingHR
        case "vo2max": i.expectedVO2max == nil ? nil : i.vo2max
        case "consistency": i.sleepConsistency.map { $0 * 100 }
        case "steps": i.steps.map { $0 / 1000 }
        case "hrv": i.rmssdNorm == nil ? nil : i.rmssd
        case "sleep": i.sleepHours
        case "waist": i.waistToHeight
        case "bodyfat": i.bodyFatPercent
        case "exercise": i.exerciseMinutesPerWeek
        case "strength": i.strengthMinutesPerWeek
        case "alcohol": i.alcoholGramsPerWeek
        case "nutrition": i.foodScore
        default: nil
        }
    }

    static func setting(_ key: String, to v: Double, in i: VitalityEngine.Inputs) -> VitalityEngine.Inputs {
        var o = i
        switch key {
        case "rhr": o.restingHR = v
        case "vo2max": o.vo2max = v
        case "consistency": o.sleepConsistency = v / 100
        case "steps": o.steps = v * 1000
        case "hrv": o.rmssd = v
        case "sleep": o.sleepHours = v
        case "waist": o.waistToHeight = v
        case "bodyfat": o.bodyFatPercent = v
        case "exercise": o.exerciseMinutesPerWeek = v
        case "strength": o.strengthMinutesPerWeek = v
        case "alcohol": o.alcoholGramsPerWeek = v
        case "nutrition": o.foodScore = v
        default: break
        }
        return o
    }

    private var step: Double {
        switch factor.key {
        case "steps", "sleep": 0.25
        case "vo2max": 0.5
        case "waist": 0.01
        case "bodyfat": 0.5
        case "exercise": 10
        case "strength": 5
        case "alcohol": 14
        default: 1
        }
    }

    var body: some View {
        let now = Self.value(factor.key, in: inputs) ?? factor.low
        let range = min(factor.low, now)...max(factor.high, now)
        let base = VitalityEngine.compute(inputs)?.bodyAge
        let preview = VitalityEngine.compute(Self.setting(factor.key, to: value, in: inputs))?.bodyAge
        let delta = (preview ?? 0) - (base ?? 0)
        let moved = abs(value - now) >= step / 2
        let tone = delta <= 0 ? NoopHTMLColor.green : NoopHTMLColor.warm

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("WHAT IF").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.4)
                    .foregroundStyle(NoopHTMLColor.copy)
                Spacer()
                if moved {
                    Button("Back to now") { set(now) }
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .buttonStyle(NoopHTMLPressStyle())
                        .transition(.opacity)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(factor.spoken(value))
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: value))
                Text(moved ? "instead of \(factor.spoken(now))" : "this week")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
            }
            Slider(value: Binding(get: { value }, set: { set($0) }), in: range, step: step)
                .tint(tone)
                .accessibilityLabel("What if \(factor.name)")
                .accessibilityValue(factor.spoken(value))
            Group {
                if let preview, moved {
                    if abs(delta) < 0.05 {
                        Text("No change to your body age.")
                    } else {
                        Text("Body age \(AgesFormat.plain(preview)), \(AgesFormat.plain(abs(delta))) years \(delta < 0 ? String(localized: "younger") : String(localized: "older")) than now.")
                            .foregroundStyle(tone)
                    }
                } else {
                    Text("Drag to see what a different \(Self.inSentence(factor.name)) would do to your body age.")
                }
            }
            .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
            .foregroundStyle(NoopHTMLColor.copy)
            .contentTransition(.numericText())
            // How long that takes at a realistic pace, and, for a long way off, a first step within 8 weeks.
            if moved, delta < -0.05, let weeks = AgesPace.weeks(factor.key, from: now, to: value) {
                let first = AgesPace.expected(factor.key, start: now, target: value, weeks: 8)
                VStack(alignment: .leading, spacing: 6) {
                    Text(weeks > 12
                         ? String(localized: "About \(weeks) weeks at a steady pace. That is a long way: start with a step you can reach in 8 weeks.")
                         : AgesPace.isEstimate(factor.key) ? String(localized: "About \(weeks) weeks at a steady pace (Aura’s estimate).")
                         : String(localized: "About \(weeks) weeks at a steady pace."))
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(weeks <= 12 ? NoopHTMLColor.copy : NoopHTMLColor.warm)
                        .fixedSize(horizontal: false, vertical: true)
                    if weeks > 12 {
                        Button("Use \(factor.spoken(firstStep(first, from: now))) as the first step") { set(firstStep(first, from: now)) }
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.inkSoft)
                            .buttonStyle(NoopHTMLPressStyle())
                            .frame(minHeight: 44)
                    }
                }
                .transition(.opacity)
            }
            let existing = targets.target(for: factor.key)
            if moved, delta < -0.05, existing?.target != value {
                NoopActionButton(title: existing == nil ? "Set as my target" : "Change the target",
                                 systemImage: "scope", variant: .secondary, size: .medium) {
                    targets.set(AgesTarget(key: factor.key, target: value, start: now, setOn: Date()))
                    NoopHaptics.play(.tick)
                }
                .transition(.opacity.combined(with: .offset(y: 4)))
            } else if let existing {
                HStack {
                    Label("Target: \(factor.spoken(existing.target))", systemImage: "scope")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.green)
                    Spacer()
                    Button("Remove") { withAnimation(.smooth(duration: 0.3)) { targets.remove(factor.key) } }
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .buttonStyle(NoopHTMLPressStyle())
                        .frame(minHeight: 44)
                }
                .transition(.opacity)
            }
        }
        .sensoryFeedback(.success, trigger: targets.all.count)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.04)))
        .sensoryFeedback(.selection, trigger: value)
        .onAppear { if !ready { value = now; ready = true } }
        .onDisappear { if whatIf.key == factor.key { whatIf.age = nil; whatIf.key = nil } }
    }

    /// The 8-week step on the slider's grid, rounded back toward now so it stays within 8 weeks.
    private func firstStep(_ value: Double, from now: Double) -> Double {
        ((value / step).rounded(value >= now ? .down : .up)) * step
    }

    /// A name mid-sentence: the first letter lowered unless the word is an acronym ("HRV for your age").
    /// German keeps it: its nouns are capitalised mid-sentence too.
    static func inSentence(_ name: String) -> String {
        guard !(Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("de") else { return name }
        let first = name.split(separator: " ").first.map(String.init) ?? name
        guard first.count > 1, first.dropFirst().first?.isUppercase != true else { return name }
        return name.prefix(1).lowercased() + name.dropFirst()
    }

    private func set(_ v: Double) {
        let now = Self.value(factor.key, in: inputs) ?? factor.low
        let moved = abs(v - now) >= step / 2
        let age = moved ? VitalityEngine.compute(Self.setting(factor.key, to: v, in: inputs))?.bodyAge : nil
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
            value = v
            whatIf.key = moved ? factor.key : nil
            whatIf.age = age
        }
    }
}

/// The week the page shows; nil is the latest.
@Observable private final class AgesWeek {
    var index: Int?
}

/// The scroll position, read only by the hero.
@Observable private final class AgesScroll {
    struct Reading: Equatable { var pushed: CGFloat; var inset: CGFloat }
    var pushed: CGFloat = 0
    var inset: CGFloat = 0
}

/// WHOOP's hero, rebuilt: the orb is part of the page. As the page scrolls it rises more slowly than the
/// page and shrinks as one piece (orb and words together, a scale, never a relayout), until it pins
/// under the header with its two side stats sliding out from behind it. Nothing blurs. The week stepper
/// above it scrolls away under the orb.
private struct AgesHero: View {
    let record: NoopAgesRecord
    let scroll: AgesScroll
    /// The week on show, shared with the rows below so the whole page tells that week's story.
    let selection: AgesWeek
    /// A factor's what-if, previewed in the orb while its slider moves.
    let whatIf: AgesWhatIf
    /// False on the spread, where the hero stands beside the rows: no stage, no dock band, no title in the
    /// sheet's header row.
    var docks = true
    @Environment(\.noopAccent) private var accent
    @Environment(\.noopRecipe) private var recipe

    /// Weeks you can step through, oldest → newest; the last one is now.
    private var weeks: [NoopAgesRecord.AgeWeek] {
        record.history.isEmpty ? [NoopAgesRecord.AgeWeek(end: Date(), age: record.bodyAge ?? 0)] : record.history
    }
    private var week: Int? { selection.index }
    /// While the orb recolours for a new week, its number steps aside for the change.
    @State private var changing = false
    /// Counts week changes, so the orb plays its change every time.
    @State private var changeCount = 0
    @State private var shownAge: Double?
    @State private var task: Task<Void, Never>?

    private static let orb: CGFloat = 264
    private static let stepper: CGFloat = 34
    /// The orb's centre in the hero at rest, and where it pins (from the scroll view's top edge).
    private static let restY: CGFloat = stepper + 18 + orb / 2
    /// The dock line, from the sheet's top edge: level with the close button, where the title was (WHOOP).
    private static let dockY: CGFloat = 56
    /// How far the page scrolls while the orb travels and shrinks.
    private static let travel: CGFloat = 210
    private static let dockScale: CGFloat = 0.34
    /// The pace block under the orb, part of the hero so it scrolls away under the docked orb.
    private static let paceBlock: CGFloat = 122

    private var index: Int { week ?? weeks.count - 1 }
    private var age: Double { weeks[index].age }
    private var diff: Double { record.exactChronoAge - (whatIf.age ?? age) }
    /// Nil until the pace is defensible, as on Trends: then "—" and the weeks it still needs.
    private var pace: Double? { record.pace.flatMap { $0.isDefensible ? $0.pace : nil } }
    private var paceText: String { pace.map { $0.formatted(.number.precision(.fractionLength(1))) + "\u{00D7}" } ?? "\u{2014}" }
    private var tone: Color { recipe.map { Color(hex: diff >= 0 ? $0.scores.high : $0.scores.medium) } ?? (diff >= 0 ? NoopHTMLColor.green : NoopHTMLColor.warm) }

    var body: some View {
        let pushed = max(0, scroll.pushed)
        let p = min(pushed / Self.travel, 1)
        // Rest centre in scroll space is inset + restY − pushed; this lifts it to the dock line.
        // The dock line is fixed on screen; in the hero's own space it sits `inset` higher.
        let lift = pushed - (Self.restY - (Self.dockY - scroll.inset)) * p
        let scale = 1 - (1 - Self.dockScale) * p
        // The stats come in only near the end, once the orb is close to its docked size.
        let side = ramp(p, from: 0.72, to: 1)

        ZStack(alignment: .top) {
            if docks {
                // WHOOP's stage: black behind the orb, from above the sheet's top edge to a soft horizon under
                // it. It is page content, so it scrolls away and leaves the sheet's own colour behind.
                // In a theme with a page of its own the stage is that page's foot.
                (recipe.map { Color(hex: $0.page.foot) } ?? .black)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.86),
                                                 .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    .frame(height: 400 + scroll.inset + Self.restY + Self.orb * 0.36)
                    .padding(.horizontal, -16)
                    .offset(y: -400 - scroll.inset)
                    .allowsHitTesting(false)
                    .zIndex(1.5)

                // The dock's band, pinned to the sheet's top edge down to just under the side stats. It is the
                // sheet's own colour and sits UNDER the stage, so it is invisible until cards scroll up under the
                // docked header, which it then hides with a clean edge. The stage slides over it and away in one
                // piece: no seam, no second green. The orb hangs out below it over the page (WHOOP).
                band
                    .frame(height: Self.dockY + 30)
                    .offset(y: pushed - scroll.inset)
                    .zIndex(1)

                // The page's name in the close button's row; the orb rides up over it and takes its place.
                Text("YOUR AGES")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.6)
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .frame(height: 20)
                    .offset(y: 40 - 10 - scroll.inset)
                    .opacity(1 - ramp(p, from: 0, to: 0.3))
                    .zIndex(1.6)
            }

            stepperRow
                .frame(height: Self.stepper)
                .opacity(1 - ramp(p, from: 0, to: 0.35))
                .zIndex(1.6)

            // Each stat sits off the orb's edge as it is right now, so they ride it in and never sit under
            // it. Offsets, not a row: a row as wide as the full orb would widen the whole page.
            let reach = Self.orb * scale / 2 + 7 + 42
            ZStack {
                sideStat(AgesFormat.plain(abs(diff)), diff >= 0 ? String(localized: "years younger") : String(localized: "years older"), tone)
                    .offset(x: -reach)
                sideStat(paceText, String(localized: "pace of aging"), NoopHTMLColor.ink)
                    .offset(x: reach)
            }
            .opacity(side)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .offset(y: Self.restY - 22 + lift)
            .zIndex(2)

            // Fades as its lower edge reaches the docked header, so no part of it peeks out below the band.
            let paceBottom = scroll.inset + Self.restY + Self.orb / 2 + 14 + Self.paceBlock - pushed
            paceBlock
                .offset(y: Self.restY + Self.orb / 2 + 14)
                .opacity(min(max((paceBottom - Self.dockY - 30) / 70, 0), 1))

            orb
                .scaleEffect(scale)
                .offset(y: Self.restY - Self.orb / 2 + lift)
                .zIndex(2)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.restY + Self.orb / 2 + 14 + Self.paceBlock, alignment: .top)
        .onAppear { shownAge = age }
        // An answer on this page (smoking) reloads the record while it is open: the orb follows it.
        .onChange(of: age) { _, new in if !changing { shownAge = new } }
    }

    private var orb: some View {
        let p = min(max(0, scroll.pushed) / Self.travel, 1)
        return ZStack {
            // WHOOP's dark rim: a soft black glow just outside the outline, so the orb sits in shadow on
            // any background and stays crisp while it shrinks. Our coloured halo is left out here.
            Circle()
                .fill(RadialGradient(stops: [.init(color: .black.opacity(0.85), location: 0.62),
                                             .init(color: .black.opacity(0.45), location: 0.78),
                                             .init(color: .clear, location: 1)],
                                     center: .center, startRadius: 0, endRadius: Self.orb * 0.66))
                .frame(width: Self.orb * 1.32, height: Self.orb * 1.32)
            // As on Trends: a faster pace makes the outline lumpier; without one, a calm shape.
            NoopAuraOrb(shapeScore: pace.map { min(max(($0 - 0.4) / 2, 0), 1) } ?? 0.2,
                        colorScore: NoopAuraOrbModel.colorScore(yearsDifference: -diff),
                        haloOpacity: 0,
                        recolourFrom: NoopAuraOrbModel.neutralScore,
                        changeToken: changeCount)
            ZStack {
                Text((whatIf.age ?? shownAge ?? age).formatted(.number.precision(.fractionLength(1))))
                    .font(NoopHTMLFont.outfit(66, weight: .regular))
                    .tracking(-2)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: whatIf.age ?? shownAge ?? age))
                    .opacity(changing ? 0.12 : 1)
                    // WHOOP scales the age value down while it changes (`whoopAgeValueScale`).
                    .scaleEffect(changing ? 0.86 : 1)
                    .offset(y: -10)
                Text(whatIf.age == nil ? "BODY AGE" : "WHAT IF").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).tracking(2)
                    .foregroundStyle(whatIf.age == nil ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                    .contentTransition(.opacity)
                    .opacity(changing ? 0 : 1)
                    .offset(y: 32)
                // During a week change the years line moves into the number's place, white and larger,
                // while the number dims behind it; then it goes back and the new number counts in (WHOOP).
                Text(diff >= 0 ? "\(AgesFormat.plain(abs(diff))) years younger" : "\(AgesFormat.plain(abs(diff))) years older")
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(changing ? NoopHTMLColor.ink : tone)
                    .contentTransition(.numericText())
                    .scaleEffect(changing ? 1.12 : 1)
                    .offset(y: changing ? -10 : 56)
                    .opacity(changing ? 1 : 1 - ramp(p, from: 0.55, to: 0.9))
            }
            .shadow(color: .black.opacity(0.7), radius: 10, y: 2)
        }
        .frame(width: Self.orb, height: Self.orb)
    }

    /// Pace of aging under the orb: always in view before scrolling.
    private var paceBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PACE OF AGING").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.4)
                .foregroundStyle(NoopHTMLColor.inkSoft)
            ZStack {
                HStack {
                    Label("Slow", systemImage: "circle.fill").foregroundStyle(NoopQuietInk())
                    Spacer()
                    Label(String(localized: "speed.fast", defaultValue: "Fast"), systemImage: "circle.dotted").labelStyle(AgesTrailingIcon()).foregroundStyle(NoopQuietInk())
                }
                .font(NoopHTMLFont.sans(NoopType.eyebrow))
                VStack(spacing: 1) {
                    Text(paceText).font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).monospacedDigit()
                    if pace == nil {
                        Text("\(min(record.paceWeeks, AgingPace.minPoints)) of \(AgingPace.minPoints) weeks")
                            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                    }
                }
            }
            NoopAuraPaceRuler(pace: pace)
        }
        .frame(height: Self.paceBlock, alignment: .top)
    }

    /// The sheet's background over the band's height (canvas, then the section colour at 0.20 at the top
    /// fading toward 0.07 at the bottom of the sheet), so the band matches what is behind it.
    private var band: some View {
        NoopSheetBand {
            ZStack {
                NoopHTMLColor.canvas
                LinearGradient(colors: [accent.fill.opacity(0.20), accent.fill.opacity(0.186)], startPoint: .top, endPoint: .bottom)
            }
        }
        .padding(.horizontal, -16)
        .allowsHitTesting(false)
    }

    private var stepperRow: some View {
        let fmt = NoopDateFormatters.template("d MMM")
        let end = weeks[index].end
        let start = Calendar.current.date(byAdding: .day, value: -6, to: end) ?? end
        return HStack(spacing: 0) {
            stepButton("chevron.left", enabled: index > 0) { go(index - 1) }
            Text("\(fmt.string(from: start)) \u{2013} \(fmt.string(from: end))".noopCaps)
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.2)
                .foregroundStyle(NoopHTMLColor.ink)
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: week.map { $0 < lastIndex } ?? false))
                .fixedSize()
            stepButton("chevron.right", enabled: index < weeks.count - 1) { go(index + 1) }
        }
    }

    private func stepButton(_ symbol: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold))
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .foregroundStyle(enabled ? NoopHTMLColor.ink : NoopHTMLColor.chevronDim)
        .disabled(!enabled)
    }

    /// A new week: the orb runs its own recolour (pulled in, then the burst) over two seconds; the number
    /// dims and the years line steps forward, then the new number counts in as the specks burst.
    @State private var lastIndex = 0

    private func go(_ next: Int) {
        NoopHaptics.play(.tick)
        task?.cancel()
        lastIndex = index
        whatIf.age = nil
        whatIf.key = nil
        changeCount += 1
        withAnimation(.smooth(duration: 0.3)) { changing = true }
        // The rows move to the new week on their own spring: markers glide, years count.
        withAnimation(.spring(duration: 0.6, bounce: 0.1)) { selection.index = next }
        task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(NoopAuraOrbModel.recolourSeconds))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(duration: 0.55, bounce: 0.15)) {
                changing = false
                shownAge = weeks[next].age
            }
        }
    }

    private func sideStat(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).font(NoopHTMLFont.outfit(NoopType.body, weight: .light)).foregroundStyle(color).monospacedDigit()
                .contentTransition(.numericText())
            Text(label.noopCaps).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(0.6).foregroundStyle(NoopQuietInk())
                .lineLimit(2).multilineTextAlignment(.center)
        }
        // Hugging the orb, so the left one stays clear of the close button.
        .frame(width: 84)
    }

    /// 0 below `from`, 1 above `to`, smooth between.
    private func ramp(_ x: CGFloat, from: CGFloat, to: CGFloat) -> CGFloat {
        let t = min(max((x - from) / (to - from), 0), 1)
        return t * t * (3 - 2 * t)
    }
}

/// Feeds the hero the scroll position (iOS 18+), and takes away the soft edge the pinned sheet header
/// draws (iOS 26+): WHOOP's dock has no blur, the hero's own flat band covers what passes under it.
/// Below iOS 18 the hero simply scrolls with the page.
private struct AgesDockTracking: ViewModifier {
    let scroll: AgesScroll

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            track(content).scrollEdgeEffectHidden(true, for: .top)
        } else if #available(iOS 18.0, *) {
            track(content)
        } else {
            content
        }
    }

    @available(iOS 18.0, *)
    private func track(_ content: Content) -> some View {
        content.onScrollGeometryChange(for: AgesScroll.Reading.self) { geo in
            .init(pushed: geo.contentOffset.y + geo.contentInsets.top, inset: geo.contentInsets.top)
        } action: { _, new in
            // Only the hero reads these, so the page itself never redraws while scrolling.
            scroll.pushed = new.pushed
            scroll.inset = new.inset
        }
    }
}

/// The factor groups on Your ages, each one row with a ring of its measures; Blood follows them.
private enum AgesGroups {
    static let all: [(title: String, symbol: String, keys: [String])] = [
        ("Sleep", "moon.fill", ["consistency", "sleep"]), ("Movement", "figure.run", ["steps", "vo2max", "exercise", "strength"]),
        ("Heart", "heart.fill", ["rhr", "hrv"]), ("Body", "figure.stand", ["waist", "bodyfat"]),
        ("Lifestyle", "leaf.fill", ["nutrition", "alcohol", "smoking"])
    ]
}

/// Twenty years ahead: your real age, and body age carried forward at your pace of
/// aging (its 95% range shaded). Without a clear pace it runs at real time and says so. A what-if moves the
/// start, so the line shows where the change would take you.
private struct AgesProjection: View {
    let bodyAge: Double
    let whatIfAge: Double?
    let chronoAge: Double
    let pace: AgingPace.Result?

    private static let years = 20.0
    private var rate: Double { pace?.isDefensible == true ? pace!.pace : 1 }
    private var spread: Double { pace?.isDefensible == true ? pace!.halfWidth : 0 }
    private var start: Double { whatIfAge ?? bodyAge }

    struct Point: Identifiable { let year: Double; let real: Double; let body: Double; let low: Double; let high: Double; var id: Double { year } }
    private var points: [Point] {
        stride(from: 0.0, through: Self.years, by: 1).map { y in
            Point(year: y, real: chronoAge + y, body: start + rate * y,
                  low: start + max(0, rate - spread) * y, high: start + (rate + spread) * y)
        }
    }

    var body: some View {
        let end = start + rate * Self.years
        let gap = end - (chronoAge + Self.years)
        VStack(alignment: .leading, spacing: 8) {
            NoopSectionLabel("In 20 years")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(AgesFormat.plain(end)).font(NoopHTMLFont.outfit(NoopType.title1, weight: .light)).monospacedDigit()
                    .foregroundStyle(gap <= 0 ? NoopHTMLColor.green : NoopHTMLColor.warm)
                    .contentTransition(.numericText(value: end))
                Text("body age at \(Int(chronoAge + Self.years))").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            Text(abs(gap) < 0.05 ? String(localized: "Level with your age, at this pace.")
                 : String(localized: "\(AgesFormat.plain(abs(gap))) years \(gap < 0 ? String(localized: "younger") : String(localized: "older")) than your age then, if nothing changes."))
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Chart(points) { p in
                AreaMark(x: .value("Year", p.year), yStart: .value("Low", p.low), yEnd: .value("High", p.high))
                    .foregroundStyle((gap <= 0 ? NoopHTMLColor.green : NoopHTMLColor.warm).opacity(0.14))
                LineMark(x: .value("Year", p.year), y: .value("Your age", p.real), series: .value("Line", "real"))
                    .foregroundStyle(NoopQuietInk())
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                LineMark(x: .value("Year", p.year), y: .value("Body age", p.body), series: .value("Line", "body"))
                    .foregroundStyle(gap <= 0 ? NoopHTMLColor.green : NoopHTMLColor.warm)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
            .chartXAxis {
                AxisMarks(values: [0, 10, 20]) { v in
                    let year = v.as(Double.self) ?? 0
                    // The end labels sit inside the plot, or Charts drops the one at the edge.
                    AxisValueLabel(anchor: year == 0 ? .topLeading : year == Self.years ? .topTrailing : .top) {
                        Text(year == 0 ? String(localized: "Now") : String(localized: "+\(Int(year)) yr"))
                    }
                }
            }
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
            // Fitted to the lines, so a few years' gap reads as a gap rather than a flat line from zero.
            .chartYScale(domain: (min(start, chronoAge) - 2)...(max(points.last?.high ?? end, chronoAge + Self.years) + 2))
            .frame(height: 160)
            .animation(.smooth(duration: 0.35), value: start)
            .noopChartVoice(String(localized: "Body age, the next 20 years")) {
                var voice = NoopChartVoice(title: String(localized: "Body age, the next 20 years"), points: points.map { (x: $0.year, y: $0.body) },
                                           usual: String(localized: "Your age then is \(Int(chronoAge + Self.years))"), value: AgesFormat.plain) { x in
                    x < 0.5 ? String(localized: "Now") : String(localized: "+\(Int(x.rounded())) yr")
                }
                voice.saysLatest = false
                voice.saysTrend = false
                voice.notes = [String(localized: "Body age then \(AgesFormat.plain(end))")]
                return voice
            }
            Text(pace?.isDefensible == true
                 ? String(localized: "At your pace of \(rate.formatted(.number.precision(.fractionLength(1))))× real time; the shading is its likely range. Move a what-if above to see the line move.")
                 : String(localized: "At real time until your pace of aging is clear. Move a what-if above to see the line move."))
                .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A group's ring: one arc per measure, green when it takes years off, amber when it adds them,
/// grey when there is no reading, around the group's symbol. The arcs draw in when the page first shows.
private struct AgesGroupRing: View {
    let symbol: String
    let segments: [Color]
    let tone: Color
    let shown: Bool

    static func tone(_ years: Double) -> Color {
        abs(years) < 0.05 ? NoopHTMLColor.copy : years < 0 ? NoopHTMLColor.green : NoopHTMLColor.warm
    }

    var body: some View {
        let n = max(segments.count, 1)
        let gap = segments.count > 1 ? 0.035 : 0
        ZStack {
            ForEach(Array(segments.enumerated()), id: \.offset) { i, color in
                Circle()
                    .trim(from: Double(i) / Double(n) + gap, to: shown ? Double(i + 1) / Double(n) - gap : Double(i) / Double(n) + gap)
                    .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    // A soft glow of each arc's own colour, so the ring reads lit, not drawn.
                    .shadow(color: color.opacity(0.55), radius: 5)
            }
            Circle().fill(tone.opacity(0.14)).padding(9)
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(tone)
        }
        .accessibilityHidden(true)
    }
}

/// A faint wash of a group's tone behind its ring, fading across the card: colour where the eye starts.
private struct AgesGroupWash: View {
    let tone: Color
    var body: some View {
        RadialGradient(colors: [tone.opacity(0.16), tone.opacity(0)], center: UnitPoint(x: 0.12, y: 0.5),
                       startRadius: 0, endRadius: 220)
            .allowsHitTesting(false)
    }
}

enum AgesFormat {
    static func plain(_ y: Double) -> String { y.formatted(.number.precision(.fractionLength(1))) }
    static func years(_ y: Double) -> String {
        // Under a twentieth rounds to 0.0, which reads without a sign rather than as "−0.0".
        guard abs(y) >= 0.05 else { return "0.0" }
        return (y < 0 ? "\u{2212}" : "+") + abs(y).formatted(.number.precision(.fractionLength(1)))
    }
}

// MARK: - Bars

/// Ten segments from worse to better, the six-month average marked above and the last 30 days below.
/// Opened, it grows: the bright dash line stays on top and a dim cell drops out of each
/// dash, so the bar becomes a block with the end values inside it; both averages gain their names.
private struct AgesRangeBar: View {
    let factor: AgesFactor
    let shown: Bool
    let delay: Double
    let expanded: Bool

    private var top: CGFloat { expanded ? 40 : 24 }
    private var line: CGFloat { top + 7 }
    private var block: CGFloat { expanded ? 30 : 0 }
    private var height: CGFloat { line + 3 + block + (expanded ? 44 : 22) }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let six = factor.sixMonth.map { factor.at($0) * w }
            let thirty = factor.thirtyDay.map { factor.at($0) * w }
            ZStack(alignment: .topLeading) {
                HStack(spacing: 2) {
                    ForEach(0..<10, id: \.self) { i in
                        let c = Self.segment(factor.higherBetter ? Double(i) / 9 : 1 - Double(i) / 9)
                        VStack(spacing: 0) {
                            Rectangle().fill(c).frame(height: 5)
                            Rectangle().fill(c.opacity(0.16)).frame(height: block)
                        }
                    }
                }
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 2.5, bottomLeadingRadius: expanded ? 6 : 2.5,
                                                  bottomTrailingRadius: expanded ? 6 : 2.5, topTrailingRadius: 2.5,
                                                  style: .continuous))
                .frame(width: w)
                .offset(y: line - 2.5)

                if let zero = factor.zero {
                    Rectangle().fill(NoopHTMLColor.ink.opacity(0.55)).frame(width: 1, height: 11 + block)
                        .position(x: factor.at(zero) * w, y: line + block / 2)
                }

                // End values: under the line while closed, inside the block when open.
                HStack {
                    end(factor.low, at: factor.higherBetter ? 0 : 1)
                    Spacer()
                    end(factor.high, at: factor.higherBetter ? 1 : 0)
                }
                .padding(.horizontal, expanded ? 9 : 0)
                .frame(width: w)
                .offset(y: expanded ? line + 4 + block / 2 - 7 : line + 8)

                if let six, let v = factor.sixMonth {
                    VStack(spacing: 2) {
                        if expanded {
                            Text("6-month avg").font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
                                .transition(.opacity)
                        }
                        valueLabel(v)
                        AgesTriangle(down: true).fill(NoopHTMLColor.ink).frame(width: 11, height: 7)
                    }
                    .fixedSize()
                    .position(x: shown ? six : 0, y: line - 2.5 - (expanded ? 21 : 13))
                    .animation(.spring(duration: 0.7, bounce: 0).delay(delay), value: shown)
                }
                if let thirty, let v = factor.thirtyDay {
                    VStack(spacing: 2) {
                        AgesTriangle(down: false).fill(NoopHTMLColor.inkSoft).frame(width: 9, height: 6)
                        if expanded {
                            valueLabel(v, size: NoopType.eyebrow).opacity(0.85)
                            Text("Last 30 days").font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
                        }
                    }
                    .fixedSize()
                    .position(x: shown ? thirty : 0, y: line + 2.5 + block + 6 + (expanded ? 16 : 0))
                    .animation(.spring(duration: 0.7, bounce: 0).delay(delay + 0.06), value: shown)
                }
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("\(factor.name): six-month average \(factor.sixMonth.map(factor.spoken) ?? String(localized: "none")), last 30 days \(factor.thirtyDay.map(factor.spoken) ?? String(localized: "none"))")
    }

    /// "6:45 h", "5,700 steps", "60%": the number bold, its unit small and grey (WHOOP).
    private func valueLabel(_ v: Double, size: CGFloat = NoopType.caption) -> some View {
        let (number, unit) = factor.parts(v)
        return HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(number).font(NoopHTMLFont.sans(size, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            if !unit.isEmpty { Text(unit).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk()) }
        }
        .monospacedDigit()
    }

    private func end(_ v: Double, at t: Double) -> some View {
        Text(factor.endLabel(v)).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).foregroundStyle(Self.segment(t))
    }

    /// Worse → better: bright amber, dimming to bronze, through a deep teal, rising to bright mint.
    static func segment(_ t: Double) -> Color {
        let stops: [(Double, (Double, Double, Double))] = [
            (0.00, (0.976, 0.651, 0.243)), (0.40, (0.937, 0.616, 0.239)), (0.55, (0.490, 0.392, 0.216)),
            (0.66, (0.192, 0.345, 0.290)), (0.80, (0.333, 0.659, 0.502)), (1.00, (0.451, 0.925, 0.663))]
        let i = stops.lastIndex { $0.0 <= t } ?? 0
        guard i < stops.count - 1 else { let c = stops[i].1; return Color(red: c.0, green: c.1, blue: c.2) }
        let (t0, a) = stops[i], (t1, b) = stops[i + 1]
        let f = (t - t0) / (t1 - t0)
        return Color(red: a.0 + (b.0 - a.0) * f, green: a.1 + (b.1 - a.1) * f, blue: a.2 + (b.2 - a.2) * f)
    }
}

/// Pace of aging over the last 12 weeks: how many years the body ages per calendar year, each week
/// fitted only from the estimates that existed by then, with the fit's own uncertainty shaded around it
/// and real time (1.0×) as the line to beat. Before there are enough estimates it shows how close it is.
private struct AgesPaceTrend: View {
    @AppStorage(NoopTrendStyle.key) private var trendStyle = ""
    let history: [NoopAgesRecord.PaceWeek]
    let weeks: Int
    let shown: Bool
    @State private var reveal: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Point: Identifiable {
        let date: Date, pace: Double, low: Double, high: Double
        let direction: AgingPace.Direction
        var id: Date { date }
    }

    var body: some View {
        let points = history.compactMap { h in
            h.pace.flatMap { $0.isDefensible ? Point(date: h.end, pace: $0.pace, low: $0.pace - $0.halfWidth,
                                                       high: $0.pace + $0.halfWidth, direction: $0.direction) : nil }
        }
        VStack(alignment: .leading, spacing: 14) {
            NoopSectionLabel("Pace of aging")
            if let last = points.last, points.count > 1 {
                // Coloured only when the whole uncertainty band is on one side of real time, as on Trends.
                let tone = last.direction == .slower ? NoopHTMLColor.green
                    : last.direction == .faster ? NoopHTMLColor.warm : NoopHTMLColor.ink
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(AgesFormat.plain(last.pace))\u{00D7} real time")
                        .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).foregroundStyle(tone)
                    Text(sentence(last)).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                chart(points, tone: tone)
            } else {
                building
            }
        }
        .onChange(of: shown, initial: true) { _, now in
            guard now else { return }
            if reduceMotion { reveal = 1 } else { withAnimation(.easeOut(duration: 1.1).delay(0.3)) { reveal = 1 } }
        }
    }

    private func sentence(_ p: Point) -> String {
        let days = Int((abs(1 - p.pace) * 365.25).rounded())
        switch p.direction {
        case .slower: return String(localized: "For every year that passes, your body ages about \(days) days less.")
        case .faster: return String(localized: "For every year that passes, your body ages about \(days) days more.")
        case .inStep:
            return String(localized: "In step with real time: the shading still reaches 1.0\u{00D7}, so the gap is not yet clear. More weeks narrow it.")
        }
    }

    private func chart(_ points: [Point], tone: Color) -> some View {
        let lo = min(points.map(\.low).min() ?? 0, 0.6) - 0.1
        let hi = max(points.map(\.high).max() ?? 1.4, 1.4) + 0.1
        // Labels only well inside the plot, so none is cut at its top edge.
        let scale = NoopChartAxis.yValues((lo + 0.1)...(hi - 0.1), count: 3)
        let width = NoopTrendStyle.barWidth(points.map(\.date))
        return NoopChartZoomReader { zoom in Chart {
            ForEach(points) { p in
                AreaMark(x: .value("Week", p.date), yStart: .value("Low", p.low), yEnd: .value("High", p.high))
                    .foregroundStyle(tone.opacity(0.12))
                    .interpolationMethod(.monotone)
                if trendStyle == NoopTrendStyle.bars {
                    // From real time up or down, which is what the pace is read against.
                    BarMark(x: .value("Week", p.date), yStart: .value("Real time", 1.0), yEnd: .value("Pace", p.pace),
                            width: .fixed(width))
                        .foregroundStyle(tone)
                        .cornerRadius(min(3, width / 2))
                } else {
                    LineMark(x: .value("Week", p.date), y: .value("Pace", p.pace))
                        .foregroundStyle(tone)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                }
            }
            RuleMark(y: .value("Real time", 1.0))
                .foregroundStyle(NoopQuietInk())
                .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 4]))
                .annotation(position: .top, alignment: .leading, spacing: 3) {
                    Text("real time 1.0\u{00D7}").font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                }
        }
        .chartYScale(domain: lo...hi)
        .chartXScale(range: .plotDimension(startPadding: 2, endPadding: 24))
        .chartYAxis {
            AxisMarks(position: .trailing, values: scale) { v in
                AxisGridLine().foregroundStyle(Color.white.opacity(0.05))
                AxisValueLabel { if let d = v.as(Double.self) { Text("\(AgesFormat.plain(d))\u{00D7}") } }
                    .font(NoopHTMLFont.sans(NoopType.eyebrow))
                    .foregroundStyle(zoom > 1.001 ? AnyShapeStyle(Color.clear) : AnyShapeStyle(NoopQuietInk()))
            }
        }
        .chartOverlay { NoopPinnedYAxisLabels(proxy: $0, values: scale) { "\(AgesFormat.plain($0))\u{00D7}" } }
        .chartXAxis {
            AxisMarks(values: [0, 1, 2, 3].map { points[min(points.count - 1, $0 * (points.count - 1) / 3)].date }) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated), centered: true)
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
            }
        }
        .frame(height: 150)
        .mask(alignment: .leading) { GeometryReader { g in Rectangle().frame(width: g.size.width * reveal) } }
        .noopChart(x: Date.self, snap: points.map(\.date), zoom: false) { date in
            guard let p = points.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }) else { return nil }
            return NoopChartReadout(value: "\(AgesFormat.plain(p.pace))\u{00D7}",
                                    detail: String(localized: "Week to \(p.date.formatted(.dateTime.day().month(.abbreviated))) \u{00B7} \(AgesFormat.plain(p.low))\u{2013}\(AgesFormat.plain(p.high))\u{00D7}"),
                                    y: p.pace, tint: p.pace <= 1 ? NoopHTMLColor.green : NoopHTMLColor.warm)
        }
        }
        .noopChartZoom()
        .noopChartVoice(String(localized: "Pace of aging")) {
            NoopChartVoice(title: String(localized: "Pace of aging"), dated: points.map { ($0.date, $0.pace) },
                           usual: String(localized: "Real time is 1")) { String(localized: "\(AgesFormat.plain($0)) times real time") }
        }
    }

    /// Fewer than 8 weekly estimates, or still too uncertain: how far along it is.
    private var building: some View {
        let need = AgingPace.minPoints
        let have = min(weeks, need)
        return VStack(alignment: .leading, spacing: 10) {
            Text(have < need ? "\(have) of \(need) weeks" : "Settling")
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light))
            HStack(spacing: 6) {
                ForEach(0..<need, id: \.self) { i in
                    Capsule().fill(i < have ? NoopHTMLColor.green : Color.white.opacity(0.08)).frame(height: 6)
                }
            }
            Text(have < need
                 ? "Pace needs \(need) weekly body ages to tell a trend from noise. Each week you wear it adds one."
                 : "There are enough weeks, but they still disagree too much to give a pace you can trust.")
                .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Body age over time, read at a glance: the answer as a sentence on top, your real age as its own line
/// (it rises as the weeks pass), the gap between them shaded in the colour of the answer, both ends
/// labelled, and a finger on it reads any week.
private struct AgesTrend: View {
    let history: [NoopAgesRecord.AgeWeek]
    /// Exact years (`NoopAgesRecord.exactChronoAge`).
    let chronoAge: Double
    let shown: Bool
    @State private var reveal: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Week: Identifiable {
        let date: Date, age: Double, real: Double
        var id: Date { date }
        var gap: Double { real - age }
    }

    private var weeks: [Week] {
        let now = history.last?.end ?? Date()
        return history.map { h in
            // Your age on that day, not today's: it climbs about a week per week.
            Week(date: h.end, age: h.age, real: chronoAge - now.timeIntervalSince(h.end) / (365.25 * 86_400))
        }
    }

    var body: some View {
        let w = weeks
        let first = w.first!, last = w.last!
        let change = last.age - first.age
        let younger = last.gap >= 0
        let tone = younger ? NoopHTMLColor.green : NoopHTMLColor.warm
        let lo = (w.map { min($0.age, $0.real) }.min() ?? 0) - 0.8
        let hi = (w.map { max($0.age, $0.real) }.max() ?? 1) + 0.8

        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                NoopSectionLabel(String(localized: "Body age, last \(w.count) weeks"))
                Text(abs(change) < 0.05 ? "Holding steady" : change < 0 ? "Down \(AgesFormat.plain(abs(change))) years"
                                                               : "Up \(AgesFormat.plain(abs(change))) years")
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light))
                    .foregroundStyle(change <= 0 ? NoopHTMLColor.green : NoopHTMLColor.warm)
                Text(younger ? "Now \(AgesFormat.plain(last.gap)) years younger than your age."
                             : "Now \(AgesFormat.plain(-last.gap)) years older than your age.")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
            }

            Chart {
                ForEach(w) { week in
                    // The gap: from your real age to your body age.
                    AreaMark(x: .value("Week", week.date), yStart: .value("Real", week.real), yEnd: .value("Body", week.age))
                        .foregroundStyle(LinearGradient(colors: [tone.opacity(0.05), tone.opacity(0.22)],
                                                        startPoint: younger ? .top : .bottom, endPoint: younger ? .bottom : .top))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Week", week.date), y: .value("Age", week.real), series: .value("Line", "Your age"))
                        .foregroundStyle(NoopQuietInk())
                        .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 4]))
                    LineMark(x: .value("Week", week.date), y: .value("Age", week.age), series: .value("Line", "Body age"))
                        .foregroundStyle(tone)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                }
                PointMark(x: .value("Week", last.date), y: .value("Age", last.age))
                    .symbolSize(70).foregroundStyle(tone)
                    .annotation(position: .trailing, alignment: .center, spacing: 8) {
                        endLabel(AgesFormat.plain(last.age), String(localized: "body age"), tone)
                    }
                PointMark(x: .value("Week", last.date), y: .value("Age", last.real))
                    .symbolSize(28).foregroundStyle(NoopHTMLColor.inkSoft)
                    .annotation(position: .trailing, alignment: .center, spacing: 8) {
                        endLabel(AgesFormat.plain(last.real), String(localized: "your age"), NoopHTMLColor.inkSoft)
                    }
            }
            .chartYScale(domain: lo...hi)
            // Room on the right for the two end labels, which replace a value axis.
            .chartXScale(range: .plotDimension(startPadding: 2, endPadding: 58))
            .chartYAxis {
                AxisMarks(values: NoopChartAxis.yValues(lo...hi, count: 3)) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.05))
                }
            }
            .chartXAxis {
                // Only weeks that exist: the padding on the right is for the labels, not for dates.
                AxisMarks(values: [0, 3, 6, 9].map { w[min(w.count - 1, $0 * (w.count - 1) / 9)].date }) { _ in
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated), centered: false, anchor: .top)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                }
            }
            .frame(height: 170)
            // Drawn in from the left the first time it shows.
            .mask(alignment: .leading) {
                GeometryReader { g in Rectangle().frame(width: g.size.width * reveal) }
            }
            .noopChart(x: Date.self, snap: w.map(\.date)) { date in
                guard let week = w.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }) else { return nil }
                let fmt = week.date.formatted(.dateTime.day().month(.abbreviated))
                let gap = week.gap >= 0 ? String(localized: "\(AgesFormat.plain(week.gap)) yr younger") : String(localized: "\(AgesFormat.plain(-week.gap)) yr older")
                return NoopChartReadout(value: AgesFormat.plain(week.age), detail: String(localized: "Week to \(fmt) \u{00B7} \(gap)"),
                                        y: week.age, tint: week.gap >= 0 ? NoopHTMLColor.green : NoopHTMLColor.warm)
            }
            .noopChartVoice(String(localized: "Body age")) {
                NoopChartVoice(title: String(localized: "Body age"), dated: w.map { ($0.date, $0.age) },
                               usual: String(localized: "Your age is \(AgesFormat.plain(last.real))")) { AgesFormat.plain($0) }
            }

            HStack(spacing: 14) {
                legend(tone, dashed: false, String(localized: "Body age"))
                legend(NoopHTMLColor.faint, dashed: true, String(localized: "Your age"))
                Spacer()
            }
        }
        .onChange(of: shown, initial: true) { _, now in
            guard now else { return }
            if reduceMotion { reveal = 1 } else { withAnimation(.easeOut(duration: 1.1).delay(0.25)) { reveal = 1 } }
        }
    }

    private func endLabel(_ value: String, _ name: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(color).monospacedDigit()
            Text(name).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
        }
    }

    private func legend(_ color: Color, dashed: Bool, _ text: String) -> some View {
        HStack(spacing: 6) {
            Path { p in p.move(to: .init(x: 0, y: 1)); p.addLine(to: .init(x: 16, y: 1)) }
                .stroke(color, style: StrokeStyle(lineWidth: dashed ? 1.2 : 2.5, lineCap: .round, dash: dashed ? [3, 3] : []))
                .frame(width: 16, height: 2)
            Text(text).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
        }
    }
}

/// Real age, body age and blood age on one line, younger to the left. A mark without a value is left out, and with
/// one mark alone there is nothing to compare, so there is no card. Its own view: the page's what-if slider does
/// not work blood age out again.
private struct AgesRulerCard: View {
    /// Exact years; 0 without a date of birth.
    let realAge: Double
    let bodyAge: Double?
    let book: NoopLabBook
    let dateOfBirth: Date?

    private struct Mark {
        let name: String, age: Double, color: Color
    }

    var body: some View {
        let states = Dictionary(book.markers.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let blood: (years: Double, tested: Date)? = {
            guard case let .ready(years, _, tested) = NoopBloodAge.compute(states: states, dateOfBirth: dateOfBirth) else { return nil }
            return (years, tested)
        }()
        let candidates: [Mark?] = [
            realAge > 0 ? Mark(name: String(localized: "Real age"), age: realAge, color: NoopHTMLColor.inkSoft) : nil,
            bodyAge.map { Mark(name: String(localized: "Body age"), age: $0, color: $0 <= realAge ? NoopHTMLColor.green : NoopHTMLColor.warm) },
            blood.map { Mark(name: String(localized: "Blood age"), age: $0.years, color: NoopHTMLColor.blush) }
        ]
        let marks = candidates.compactMap { $0 }
        if marks.count > 1, let range = RulerLabels.range(marks.map(\.age), minSpan: 8) {
            NoopHTMLCard(radius: NoopRadius.panel, padding: NoopSpace.cardPadding) {
                VStack(alignment: .leading, spacing: NoopSpace.s) {
                    NoopSectionLabel("Your ages")
                    ruler(marks, range)
                    if let blood {
                        Text("Blood age is from your test of \(blood.tested.formatted(.dateTime.day().month(.wide).year())).")
                            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private static let line: CGFloat = 8
    private static let labelTop: CGFloat = 32

    private func ruler(_ marks: [Mark], _ range: ClosedRange<Double>) -> some View {
        GeometryReader { geo in
            let length = geo.size.width
            let gap = NoopSpace.xs
            let width = max(0, min(104, (length - gap * CGFloat(marks.count - 1)) / CGFloat(marks.count)))
            let xs = marks.map { CGFloat(($0.age - range.lowerBound) / (range.upperBound - range.lowerBound)) * length }
            let centres = RulerLabels.centres(marks: xs.map(Double.init), width: Double(width), gap: Double(gap), length: Double(length))
            ZStack(alignment: .topLeading) {
                Capsule().fill(NoopHTMLColor.border).frame(width: length, height: 2).offset(y: Self.line - 1)
                ForEach(marks.indices, id: \.self) { i in
                    // From the mark to its label, which stands aside when two ages lie close together.
                    Path { p in
                        p.move(to: CGPoint(x: xs[i], y: Self.line))
                        p.addLine(to: CGPoint(x: CGFloat(centres[i]), y: Self.labelTop - 3))
                    }
                    .stroke(marks[i].color.opacity(0.5), lineWidth: 1)
                    Circle().fill(marks[i].color).frame(width: 10, height: 10)
                        .position(x: xs[i], y: Self.line)
                    VStack(spacing: 0) {
                        Text(AgesFormat.plain(marks[i].age))
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(marks[i].color).monospacedDigit()
                        Text(marks[i].name)
                            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(width: width)
                    .offset(x: CGFloat(centres[i]) - width / 2, y: Self.labelTop)
                }
            }
        }
        .frame(height: 72)
        .accessibilityElement()
        .accessibilityLabel(marks.map { "\($0.name) \(AgesFormat.plain($0.age))" }.formatted(.list(type: .and, width: .narrow)))
    }
}

private struct AgesTriangle: Shape {
    let down: Bool
    func path(in r: CGRect) -> Path {
        Path { p in
            if down { p.move(to: .init(x: r.minX, y: r.minY)); p.addLine(to: .init(x: r.maxX, y: r.minY)); p.addLine(to: .init(x: r.midX, y: r.maxY)) }
            else { p.move(to: .init(x: r.minX, y: r.maxY)); p.addLine(to: .init(x: r.maxX, y: r.maxY)); p.addLine(to: .init(x: r.midX, y: r.minY)) }
            p.closeSubpath()
        }
    }
}

private struct AgesTrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.title; configuration.icon }
    }
}

private struct AgesLegendStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon; configuration.title }
    }
}
#endif
