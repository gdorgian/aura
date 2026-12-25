#if os(iOS)
import SwiftUI
import UIKit
import StrandAnalytics

// MARK: - Words

enum NoopFitnessTestText {
    static func title(_ test: FitnessTest) -> String {
        switch test {
        case .grip: String(localized: "Grip")
        case .deadHang: String(localized: "Dead hang")
        case .chairStand: String(localized: "Five chair stands")
        case .balance: String(localized: "Balance on one leg")
        }
    }

    static func symbol(_ test: FitnessTest) -> String {
        switch test {
        case .grip: "hand.raised.fill"
        case .deadHang: "figure.climbing"
        case .chairStand: "chair.fill"
        case .balance: "figure.stand"
        }
    }

    /// How the study did it, so the number compares.
    static func how(_ test: FitnessTest) -> String {
        switch test {
        case .grip: String(localized: "Squeeze a hand dynamometer as hard as you can. Three tries with each hand, and keep the best.")
        case .deadHang: String(localized: "Hang from a bar with straight arms and both feet off the floor. Stop when you let go.")
        case .chairStand: String(localized: "Arms folded across your chest. Stand up fully and sit down five times, as fast as you can. Stop at the fifth stand.")
        case .balance: String(localized: "In shoes beside a wall, hands on your waist, eyes on one point. Lift a foot, and stop when you lose your balance. Best of two, 60 seconds at most.")
        }
    }

    static func source(_ test: FitnessTest) -> (name: String, url: URL)? {
        let found: (String, String)? = switch test {
        case .grip: ("Dodds et al., PLoS ONE 2014 (CC BY)", "https://doi.org/10.1371/journal.pone.0113637")
        case .chairStand: ("Grgic et al., GeroScience 2026 (CC BY 4.0)", "https://doi.org/10.1007/s11357-025-01863-8")
        case .balance: ("Seino et al., PLoS ONE 2014 (CC BY)", "https://doi.org/10.1371/journal.pone.0099487")
        case .deadHang: nil
        }
        return found.flatMap { name, link in URL(string: link).map { (name, $0) } }
    }

    /// "51 kg", "9.2 s", "1:05".
    static func value(_ v: Double, _ test: FitnessTest, _ units: UnitSystem) -> String {
        test.isTimed ? time(v) : NoopExerciseFormat.kg(v, units)
    }

    static func time(_ s: Double) -> String {
        if s >= 60 { return String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
        return String(localized: "\(number(s)) s")
    }

    private static func number(_ v: Double) -> String { String(format: "%.1f", locale: AppLanguage.activeLocale, v) }

    /// The table in one sentence.
    static func table(_ r: FitnessTest.Reference, _ test: FitnessTest, _ units: UnitSystem) -> String {
        let ages = r.ages.lowerBound == r.ages.upperBound ? "\(r.ages.lowerBound)" : "\(r.ages.lowerBound)–\(r.ages.upperBound)"
        let low = r.usual.lowerBound, high = r.usual.upperBound
        let range = test.isTimed ? "\(Int(low))–\(Int(high))"
            : "\(shown(low, units))–\(shown(high, units)) \(LiftFormat.weightUnit(units))"
        switch test {
        case .grip:
            return r.male ? String(localized: "Half of men aged about \(ages) squeeze \(range).")
                : String(localized: "Half of women aged about \(ages) squeeze \(range).")
        case .chairStand:
            return r.male ? String(localized: "Six in ten men aged \(ages) take \(range) seconds.")
                : String(localized: "Six in ten women aged \(ages) take \(range) seconds.")
        case .balance where high < test.plausible.upperBound:
            return r.male ? String(localized: "Six in ten men aged \(ages) last \(range) seconds.")
                : String(localized: "Six in ten women aged \(ages) last \(range) seconds.")
        case .balance:
            // The study's limit is the top of the range, so the range says less than its lower end.
            return r.male ? String(localized: "Eight in ten men aged \(ages) last \(Int(low)) seconds or longer.")
                : String(localized: "Eight in ten women aged \(ages) last \(Int(low)) seconds or longer.")
        case .deadHang: return ""
        }
    }

    private static func shown(_ kg: Double, _ units: UnitSystem) -> String {
        "\(Int(LiftFormat.display(fromKilograms: kg, system: units).rounded()))"
    }

    static func standing(_ s: FitnessTest.Standing, _ test: FitnessTest) -> String {
        switch s {
        case .usual: String(localized: "In the usual range")
        case .better: test.lowerIsBetter ? String(localized: "Faster than the usual range") : String(localized: "Above the usual range")
        case .worse: test.lowerIsBetter ? String(localized: "Slower than the usual range") : String(localized: "Below the usual range")
        }
    }
}

// MARK: - Section

/// Four tests to repeat every few weeks, each with your best. A row opens its sheet.
struct NoopFitnessTestsSection: View {
    @Environment(Repository.self) private var repo
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @State private var results: [FitnessTest: [FitnessTestResult]] = [:]
    @State private var loaded = false
    @State private var open: FitnessTest?

    private var units: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(FitnessTest.allCases) { test in
                Button { open = test } label: { row(test) }
                    .buttonStyle(NoopHTMLPressStyle())
                if test != FitnessTest.allCases.last {
                    Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5).padding(.leading, 71)
                }
            }
        }
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        .padding(.bottom, NoopSpace.sectionGap)
        .noopFrontTask(id: repo.refreshSeq) { await load() }
        .onReceive(NoopAutoScroll.shotSheets) { name in open = name == "fitness-test" ? .grip : nil }
        .sheet(item: $open) { test in
            NoopFitnessTestSheet(test: test, results: results[test] ?? [], units: units) { await load() }
                .noopSheet()
        }
    }

    private func load() async {
        results = await repo.fitnessTests()
        loaded = true
    }

    private func row(_ test: FitnessTest) -> some View {
        let mine = results[test] ?? []
        let best = test.best(mine.map(\.value))
        return HStack(spacing: 13) {
            Image(systemName: NoopFitnessTestText.symbol(test))
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(NoopHTMLColor.volt)
                .frame(width: 44, height: 44)
                .background(NoopHTMLColor.volt.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(NoopFitnessTestText.title(test))
                    .noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text(mine.last.map { String(localized: "Last \(NoopExerciseFormat.date($0.ts))") } ?? (loaded ? String(localized: "Not tried yet") : " "))
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            Spacer(minLength: 8)
            if let best {
                Text(NoopFitnessTestText.value(best, test, units))
                    .noopCardFont(.outfit(NoopType.title3)).monospacedDigit().foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Sheet

/// One test: your best against the published table, the test itself, and every result.
struct NoopFitnessTestSheet: View {
    let test: FitnessTest
    /// Oldest first.
    let results: [FitnessTestResult]
    let units: UnitSystem
    /// Reads the results again after one is added or deleted.
    let reload: @MainActor () async -> Void

    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @Environment(\.dismiss) private var dismiss
    @AppStorage("noop.energy.profileConfirmed") private var profileConfirmed = false
    @State private var grip = ""
    @State private var failed = false
    @FocusState private var typing: Bool

    private var best: FitnessTestResult? {
        test.best(results.map(\.value)).flatMap { b in results.last { $0.value == b } }
    }

    private var isMale: Bool? { profile.sex == "male" ? true : profile.sex == "female" ? false : nil }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: NoopSpace.l) {
                if let best { hero(best) }
                comparison
                VStack(alignment: .leading, spacing: NoopSpace.m) {
                    Text(NoopFitnessTestText.how(test))
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                    if test.isTimed {
                        NoopFitnessTestTimer(test: test) { value in Task { await save(value) } }
                    } else {
                        gripEntry
                    }
                }
                if results.count > 1 {
                    NoopTrendChartCard(points: results.map { NoopTrendPoint(id: $0.id, ts: $0.ts, value: shownNumber($0.value)) },
                                       label: { NoopFitnessTestText.value(test.isTimed ? $0 : LiftFormat.kilograms(fromDisplay: $0, system: units), test, units) },
                                       lowerIsBetter: test.lowerIsBetter)
                }
                if !results.isEmpty {
                    NoopSectionLabel("Every result")
                    ForEach(results.reversed()) { r in historyRow(r) }
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: NoopFitnessTestText.title(test)) { dismiss() } }
        .scrollDismissesKeyboard(.interactively)
        .background(NoopCanvasFill())
        .noopPageAccent(NoopAccent(fill: NoopHTMLColor.volt, ink: NoopHTMLColor.voltInk))
        .alert("The result could not be saved. Try again.", isPresented: $failed) { Button("OK", role: .cancel) {} }
    }

    private func shownNumber(_ v: Double) -> Double {
        test.isTimed ? v : LiftFormat.display(fromKilograms: v, system: units)
    }

    private func hero(_ best: FitnessTestResult) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(NoopFitnessTestText.value(best.value, test, units))
                .font(NoopHTMLFont.outfit200(56)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                .lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .noopAnimation(NoopMotion.swap, value: best.value)
            Text("Your best · \(NoopExerciseFormat.date(best.ts))")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Against the table

    private var comparison: some View {
        let found = test.comparison(age: profileConfirmed ? profile.age : nil, male: isMale)
        return NoopSessionCard {
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                switch found {
                case .table(let r):
                    if let best {
                        Text(NoopFitnessTestText.standing(test.standing(best.value, in: r), test))
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    }
                    line(NoopFitnessTestText.table(r, test, units))
                case .needsProfile:
                    line(profileConfirmed && isMale == nil
                         ? String(localized: "The published table is split into men and women only, so you see your own progress.")
                         : String(localized: "Confirm your age and sex in You to compare with a published table."))
                case .outsideAges(let ages):
                    line(String(localized: "The published table covers ages \(ages.lowerBound) to \(ages.upperBound), so you see your own progress."))
                case .noTable:
                    line(String(localized: "There is no good published table for this one, so you see your own progress."))
                }
                if let source = NoopFitnessTestText.source(test) {
                    Link(destination: source.url) {
                        Text("Source: \(source.name)")
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.blueLight)
                            .multilineTextAlignment(.leading)
                            .frame(minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                }
            }
        }
    }

    private func line(_ text: String) -> some View {
        Text(text).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Adding

    private var gripKg: Double? {
        LiftFormat.number(grip).map { LiftFormat.kilograms(fromDisplay: $0, system: units) }.flatMap { test.plausible.contains($0) ? $0 : nil }
    }

    private var gripEntry: some View {
        VStack(spacing: NoopSpace.m) {
            HStack {
                Text("Best squeeze").font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                TextField("—", text: $grip)
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing).focused($typing)
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.ink).frame(width: 90)
                    .accessibilityLabel(Text("Best squeeze"))
                Text(LiftFormat.weightUnit(units)).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            .frame(minHeight: 52).padding(.horizontal, 14)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
            NoopActionButton(title: "Save", systemImage: "checkmark", enabled: gripKg != nil) {
                guard let value = gripKg else { return }
                typing = false
                Task { if await save(value) { grip = "" } }
            }
        }
    }

    @discardableResult
    private func save(_ value: Double) async -> Bool {
        let before = best?.value
        guard await repo.saveFitnessTest(test, value: value, day: NoopCycleDay.today(repo)) else { failed = true; return false }
        let improved = before.map { test.lowerIsBetter ? value < $0 : value > $0 } ?? false
        NoopHaptics.play(improved ? .newBest : .save)
        if improved { NoopBiscuitStage.note(.best) }
        await reload()
        return true
    }

    private func historyRow(_ r: FitnessTestResult) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(NoopFitnessTestText.value(r.value, test, units))
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                Text(NoopExerciseFormat.date(r.ts)).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Menu {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    Task { await repo.deleteFitnessTest(r.id); await reload() }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(Text("More"))
        }
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 6)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
    }
}

// MARK: - Timer

/// Five seconds to get in place, then the clock. The time can be corrected before it is kept, because stopping it
/// takes a moment after the test ends.
struct NoopFitnessTestTimer: View {
    let test: FitnessTest
    let onSave: (Double) -> Void

    private enum Phase: Equatable { case idle, ready(Date), running(Date), done(Double) }
    private static let lead: TimeInterval = 5
    @State private var phase = Phase.idle

    var body: some View {
        VStack(spacing: NoopSpace.m) {
            clock
                .font(NoopHTMLFont.outfit200(64)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity)
            controls
        }
        .padding(NoopSpace.m)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        .task(id: phase) { await advance() }
        .onChange(of: isTiming) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var isTiming: Bool {
        switch phase {
        case .ready, .running: true
        case .idle, .done: false
        }
    }

    @ViewBuilder private var clock: some View {
        switch phase {
        case .idle: Text("—").accessibilityHidden(true)
        case .ready(let start):
            TimelineView(.periodic(from: .now, by: 0.2)) { t in
                Text("\(max(1, Int(start.timeIntervalSince(t.date).rounded(.up))))").foregroundStyle(NoopHTMLColor.copy)
            }
        case .running(let start):
            TimelineView(.periodic(from: .now, by: 0.1)) { t in
                Text(NoopFitnessTestText.time(max(0, min(t.date.timeIntervalSince(start), test.plausible.upperBound))))
            }
        case .done(let value):
            Text(NoopFitnessTestText.time(value)).contentTransition(.numericText())
        }
    }

    @ViewBuilder private var controls: some View {
        switch phase {
        case .idle:
            NoopActionButton(title: "Start", systemImage: "play.fill") {
                NoopHaptics.play(.tick)
                phase = .ready(Date().addingTimeInterval(Self.lead))
            }
        case .ready:
            NoopActionButton(title: "Cancel", variant: .secondary) { phase = .idle }
        case .running(let start):
            NoopActionButton(title: "Stop", systemImage: "stop.fill") { finish(Date().timeIntervalSince(start)) }
        case .done(let value):
            HStack(spacing: NoopSpace.s) {
                step("minus", by: -0.5, from: value)
                NoopActionButton(title: "Save", systemImage: "checkmark", enabled: test.plausible.contains(value)) {
                    onSave(value)
                    phase = .idle
                }
                step("plus", by: 0.5, from: value)
            }
            NoopActionButton(title: "Discard", variant: .plain, size: .medium) { phase = .idle }
        }
    }

    private func step(_ symbol: String, by delta: Double, from value: Double) -> some View {
        Button {
            let range = test.plausible
            noopWithAnimation(NoopMotion.snappyShort) { phase = .done(min(range.upperBound, max(range.lowerBound, value + delta))) }
        } label: {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                .frame(width: 48, height: 48).background(Color.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .buttonRepeatBehavior(.enabled)
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityLabel(delta < 0 ? Text("Less") : Text("More"))
    }

    private func finish(_ seconds: Double) {
        NoopHaptics.play(.setDone)
        phase = .done((min(seconds, test.plausible.upperBound) * 10).rounded() / 10)
    }

    /// Counts the lead down, starts the clock, and stops the balance test at its limit.
    private func advance() async {
        switch phase {
        case .ready(let start):
            while true {
                let left = start.timeIntervalSinceNow
                if left <= 0 { break }
                if left <= 3.05 { NoopHaptics.play(.countdown) }
                try? await Task.sleep(for: .seconds(left.truncatingRemainder(dividingBy: 1) > 0.05 ? left.truncatingRemainder(dividingBy: 1) : 1))
                if Task.isCancelled { return }
            }
            NoopHaptics.play(.restDone)
            phase = .running(start)
        case .running(let start):
            guard let limit = test.stopsAt else { return }
            try? await Task.sleep(for: .seconds(max(0, limit - Date().timeIntervalSince(start))))
            if Task.isCancelled { return }
            finish(limit)
        case .idle, .done: return
        }
    }
}
#endif
