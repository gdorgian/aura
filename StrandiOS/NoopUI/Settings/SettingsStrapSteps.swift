import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: Steps and placement

extension NoopAct5Screens {
    /// Settings › Strap › Steps and placement: where the strap is worn and how its steps are corrected.
    var strapStepsScreen: some View {
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: NoopSpace.cardGap) {
                act5BackHeader("Strap") { navigation.back(or: .settingsStrap) }
                    .padding(.bottom, NoopSpace.xs)
                // A split window (the iPhone Duo open): Settings' pages before the fold, this page after it.
                settingsSidebar()
            } content: {
                NoopStrapStepsPage()
            }
        }
    }
}

extension StrapPlacement {
    var title: String {
        switch self {
        case .wrist: "Wrist"
        case .arm: "Upper arm"
        case .torso: "Torso"
        case .waist: "Waist"
        case .leg: "Lower leg"
        }
    }

    /// What the choice changes, in one line.
    var effect: String {
        switch self {
        case .wrist: String(localized: "Aura counts steps that belong to a walk, so moving your hands adds fewer steps.")
        default: String(localized: "Aura takes the strap's own count and corrects it if your iPhone shows it runs low here.")
        }
    }
}

/// The five places, drawn. Shared by the strap's page and pairing.
struct NoopPlacementPicker: View {
    let selected: StrapPlacement?
    let pick: (StrapPlacement) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: NoopSpace.xs)], spacing: NoopSpace.xs) {
            ForEach(StrapPlacement.allCases, id: \.self) { tile($0) }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func tile(_ place: StrapPlacement) -> some View {
        let on = place == selected
        return Button { noopWithAnimation(NoopMotion.swap) { pick(place) } } label: {
            VStack(spacing: NoopSpace.xs) {
                ZStack {
                    NoopBodyFigure().fill(on ? Color.white.opacity(0.42) : NoopSettingsColor.chevron)
                    NoopStrapBand(place: place).fill(NoopSettingsColor.tileBlue)
                }
                .frame(width: 50, height: 90)
                .accessibilityHidden(true)
                Text(place.title.noopLocalized)
                    .font(.subheadline.weight(on ? .semibold : .regular))
                    .foregroundStyle(on ? .white : NoopSettingsColor.secondary)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12).padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(NoopSettingsColor.track))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(on ? Color.white.opacity(0.85) : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(place.title.noopLocalized)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A standing figure on a 100 × 180 grid.
private struct NoopBodyFigure: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path(ellipseIn: CGRect(x: 37, y: 2, width: 26, height: 28))
        path.addRoundedRect(in: CGRect(x: 32, y: 35, width: 36, height: 64), cornerSize: CGSize(width: 12, height: 12))
        for (from, to, width) in [(CGPoint(x: 25, y: 43), CGPoint(x: 16, y: 99), 11.0), (CGPoint(x: 75, y: 43), CGPoint(x: 84, y: 99), 11.0),
                                  (CGPoint(x: 41, y: 98), CGPoint(x: 39, y: 170), 15.0), (CGPoint(x: 59, y: 98), CGPoint(x: 61, y: 170), 15.0)] {
            path.addPath(Path { $0.move(to: from); $0.addLine(to: to) }
                .strokedPath(StrokeStyle(lineWidth: width, lineCap: .round)))
        }
        return path.applying(CGAffineTransform(scaleX: rect.width / 100, y: rect.height / 180))
    }
}

/// The strap on that figure.
private struct NoopStrapBand: Shape {
    let place: StrapPlacement

    func path(in rect: CGRect) -> Path {
        let (from, to): (CGPoint, CGPoint) = switch place {
        case .wrist: (CGPoint(x: 78, y: 91), CGPoint(x: 88, y: 89))
        case .arm: (CGPoint(x: 72, y: 60), CGPoint(x: 84, y: 58))
        case .torso: (CGPoint(x: 34, y: 58), CGPoint(x: 66, y: 58))
        case .waist: (CGPoint(x: 34, y: 92), CGPoint(x: 66, y: 92))
        case .leg: (CGPoint(x: 53, y: 142), CGPoint(x: 68, y: 142))
        }
        return Path { $0.move(to: from); $0.addLine(to: to) }
            .strokedPath(StrokeStyle(lineWidth: 9, lineCap: .round))
            .applying(CGAffineTransform(scaleX: rect.width / 100, y: rect.height / 180))
    }
}

struct NoopStrapStepsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @Environment(HealthKitBridge.self) private var health
    @State private var strap: String?
    @State private var checked = false
    @State private var settings = StrapStepSettings()
    /// Past days that hold a step count.
    @State private var pastDays = 0
    @State private var recounting: Task<Void, Never>?
    @State private var recountStep: (at: Int, of: Int) = (0, 0)
    @State private var recounted: Int?
    @State private var walk = Walk.idle
    @State private var reading: Task<Void, Never>?

    private enum Walk: Equatable {
        case idle, walking(Int), reading, done(Int), failed(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.cardGap) {
            if strap != nil {
                if ownPercent != 0 { ownCard }
                placementSection
                correctionSection
                walkSection
                if pastDays > 0 { recountSection }
                note("Placement does not change heart rate, sleep or recovery. With a still arm, as when you push a pram, the strap feels little of each step and still counts low.")
            } else if checked {
                note("Pair a WHOOP 5.0 or MG to set where you wear it.")
            }
        }
        .task {
            await load()
            guard strap != nil else { return }
            await health.calibrateStrapSteps(repo: repo, now: true)
            if let strap { settings = StrapSteps.choose(strap, manual: profile.stepTicksPerStep) }
        }
        // Leaving stops both: a recount keeps the days it finished.
        .onDisappear {
            recounting?.cancel()
            reading?.cancel()
            if walk == .reading { walk = .idle }
        }
    }

    // MARK: Where

    private var placementSection: some View {
        NoopLabeledSection(title: "Where you wear it", topGap: 0) {
            NoopHTMLCard(padding: NoopSpace.cardPadding) {
                VStack(alignment: .leading, spacing: NoopSpace.m) {
                    NoopPlacementPicker(selected: settings.placement) { place in
                        change { $0.place(place, now: Int(Date().timeIntervalSince1970)) }
                        guard let strap else { return }
                        Task {
                            await health.calibrateStrapSteps(repo: repo, now: true)
                            settings = StrapSteps.choose(strap, manual: profile.stepTicksPerStep)
                        }
                    }
                    if settings.placement == nil {
                        line("Until you choose, Aura keeps the strap's own count, and moves to the wrist count only if your iPhone shows it fits.")
                    } else {
                        line((settings.placement ?? .wrist).effect)
                    }
                }
            }
            note("A change counts from tomorrow. Today and past days keep their numbers.")
        }
    }

    // MARK: Correction

    /// First on the page while the wearer's own correction is on: what it does to their number, and one tap off.
    private var ownCard: some View {
        NoopHTMLCard(padding: NoopSpace.cardPadding) {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                NoopRowTitle(text: StrapSteps.ownCorrection(profile.stepTicksPerStep) ?? "")
                line("Aura's own correction waits while it is on.")
                NoopActionButton(title: "Turn it off", variant: .secondary, size: .medium) { setOwn(0) }
            }
        }
    }

    private var correctionSection: some View {
        NoopLabeledSection(title: "Correction", topGap: NoopSpace.sectionGap - NoopSpace.cardGap) {
            NoopHTMLCard(padding: NoopSpace.cardPadding) {
                VStack(alignment: .leading, spacing: NoopSpace.m) {
                    HStack(spacing: NoopSpace.s) {
                        NoopRowTitle(text: "Correct a low count")
                        Spacer(minLength: NoopSpace.xs)
                        NoopSwitch(isOn: settings.corrects, label: "Correct a low count") { change { $0.corrects.toggle() } }
                    }
                    line(finding)
                    Divider().overlay(NoopHTMLColor.border)
                    HStack(spacing: NoopSpace.xs) {
                        HStack(spacing: 2) {
                            NoopRowTitle(text: "Your own correction")
                            NoopRowInfo(title: "Your own correction", text: "Adds or removes a fixed share of every count, on every strap. While it is on, Aura's own correction waits.")
                        }
                        Spacer(minLength: NoopSpace.xxs)
                        Text(ownPercent == 0 ? String(localized: "Off") : Self.signed(ownPercent))
                            .font(NoopHTMLFont.outfit(NoopType.body)).monospacedDigit()
                        HStack(spacing: 4) {
                            Button { setOwn(ownPercent - 5) } label: { Image(systemName: "minus") }
                                .accessibilityLabel("Fewer steps")
                            Button { setOwn(ownPercent + 5) } label: { Image(systemName: "plus") }
                                .accessibilityLabel("More steps")
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .buttonStyle(NoopA5StepButtonStyle())
                    }
                }
            }
        }
    }

    /// What the measurement found, and what Aura does about it.
    private var finding: String {
        let found = settings.found
        if let used = settings.correction {
            // The figure in use: it moves only when the measurement moves by more than 5 %.
            let counts = Int((used * 100).rounded())
            if ownPercent != 0 { return String(localized: "Your strap counts \(counts) of every 100 steps. Your own correction is used instead.") }
            if settings.placement == nil { return String(localized: "Your strap counts \(counts) of every 100 steps. Choose where you wear it and Aura corrects for it.") }
            return settings.corrects
                ? String(localized: "Your strap counts \(counts) of every 100 steps. Aura corrects for it.")
                : String(localized: "Your strap counts \(counts) of every 100 steps. The correction is off.")
        }
        guard let ratio = settings.ratio else {
            if let found, found.enough {
                return String(localized: "Next to your iPhone, some hours read high and others low, so there is no steady correction to make.")
            }
            return String(localized: "Aura compares the strap with your iPhone's steps in Apple Health, in hours when you carried both. It has \(found?.hours ?? 0) of the \(StepCalibration.minHours) hours it needs, on \(found?.days ?? 0) of \(StepCalibration.minDays) days.")
        }
        let of100 = Int((ratio * 100).rounded())
        if of100 > 110 {
            return String(localized: "Your strap counts \(of100) steps for every 100 on your iPhone. Aura leaves that alone: a phone you put down for part of an hour looks the same.")
        }
        return String(localized: "Your strap counts \(of100) of every 100 steps, close enough to leave alone.")
    }

    private var ownPercent: Int { StrapSteps.ownPercent(profile.stepTicksPerStep) }

    private func setOwn(_ percent: Int) {
        let next = min(max(Int((Double(percent) / 5).rounded()) * 5, -65), 100)
        profile.stepTicksPerStep = next == 0 ? 1 : 1 / (1 + Double(next) / 100)
        NoopHaptics.play(.tick)
        change { _ in }
    }

    private static func signed(_ percent: Int) -> String {
        (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)).sign(strategy: .always()).locale(AppLanguage.activeLocale))
    }

    // MARK: Walk 100 steps

    private var walkSection: some View {
        NoopLabeledSection(title: "Check it on a walk", topGap: NoopSpace.sectionGap - NoopSpace.cardGap) {
            NoopHTMLCard(padding: NoopSpace.cardPadding) {
                VStack(alignment: .leading, spacing: NoopSpace.m) {
                    line(walkLine)
                    switch walk {
                    case .walking(let start):
                        NoopActionButton(title: "I walked 100 steps", variant: .primary, size: .medium, fullWidth: true) { finishWalk(from: start) }
                        NoopActionButton(title: "Cancel", variant: .plain, size: .medium, fullWidth: true) { walk = .idle }
                    case .reading:
                        ProgressView().frame(maxWidth: .infinity, minHeight: 44)
                    default:
                        NoopActionButton(title: walk == .idle ? "Walk 100 steps" : "Walk again", variant: .secondary, size: .medium, fullWidth: true) { startWalk() }
                    }
                }
            }
        }
    }

    private var walkLine: String {
        switch walk {
        case .idle:
            String(localized: "Count 100 steps yourself and see how many the strap counts. Three walks that agree are enough for a correction when your iPhone has too few hours.")
        case .walking: String(localized: "Stand still for a moment, then walk 100 steps the way you usually do and count them. Stop, then tap the button.")
        case .reading: String(localized: "Stand still. Aura is reading the strap, which takes up to a minute or two.")
        case .done(let steps): String(localized: "Your strap counted \(steps) of 100 steps.")
        case .failed(let why): why
        }
    }

    private func startWalk() {
        guard model.ble.state.connected, model.ble.state.bonded else {
            walk = .failed(String(localized: "The strap is not connected. Bring it close to your iPhone and try again."))
            return
        }
        NoopHaptics.play(.tick)
        walk = .walking(Int(Date().timeIntervalSince1970))
    }

    private func finishWalk(from start: Int) {
        guard let strap else { return }
        let end = Int(Date().timeIntervalSince1970)
        walk = .reading
        reading = Task {
            var counted: Int?
            if let store = await repo.storeHandle() {
                // The strap closes a walk a few seconds after the last step, so the first sync waits for it.
                for turn in 0 ..< 36 where counted == nil {
                    try? await Task.sleep(for: .seconds(turn == 0 ? 6 : 3))
                    guard !Task.isCancelled else { return }
                    if turn % 7 == 0 { model.ble.syncNow() }
                    counted = await StrapSteps.counted(strap: strap, from: start, to: end, store: store)
                }
            }
            guard !Task.isCancelled else { return }
            guard let counted else {
                walk = .failed(String(localized: "The strap has not sent that walk yet. Keep it close to your iPhone and try again."))
                return
            }
            // A handful of steps is a strap off the body or a walk not taken, and says nothing about its count.
            guard counted >= 10 else {
                walk = .failed(String(localized: "The strap counted almost nothing. Wear it, walk 100 steps without a pause and try again."))
                return
            }
            walk = .done(counted)
            NoopHaptics.play(.save)
            change { $0.add(walk: counted) }
        }
    }

    // MARK: Past days

    private var recountSection: some View {
        NoopLabeledSection(title: "Past days", topGap: NoopSpace.sectionGap - NoopSpace.cardGap) {
            NoopHTMLCard(padding: NoopSpace.cardPadding) {
                VStack(alignment: .leading, spacing: NoopSpace.m) {
                    if recounting != nil {
                        line(String(localized: "Counting day \(min(recountStep.at + 1, max(recountStep.of, 1))) of \(max(recountStep.of, 1)). Days already counted are kept if you stop."))
                        ProgressView(value: Double(recountStep.at), total: Double(max(recountStep.of, 1))).tint(NoopSettingsColor.tileBlue)
                        NoopActionButton(title: "Stop", variant: .secondary, size: .medium, fullWidth: true) { recounting?.cancel() }
                    } else {
                        line(recounted.map { String(localized: "\($0) of \(pastDays) days counted again. Any others keep their numbers.") }
                             ?? String(localized: "Count past days again the way Aura counts from tomorrow. Only step counts change, and only on days whose recordings are still complete."))
                        NoopActionButton(title: "Recount past days", variant: .secondary, size: .medium, fullWidth: true) { startRecount() }
                    }
                }
            }
        }
    }

    private func startRecount() {
        guard let strap, recounting == nil else { return }
        recountStep = (0, pastDays)
        recounting = Task {
            var done = 0
            if let store = await repo.storeHandle() {
                let noFootfall = WorkoutCatalog.stepExclusionSpans(await repo.workoutRows())
                done = await StrapSteps.recount(strap: strap, manual: profile.stepTicksPerStep, store: store,
                                                noFootfall: noFootfall) { recountStep = ($0, $1) }
            }
            settings = StrapSteps.settings(strap)
            recounted = done
            recounting = nil
            guard done > 0 else { return }
            NoopHaptics.play(.save)
            // In a task of its own: a stopped recount still brings what it changed to every page.
            Task { await model.intelligence.analyzeRecent(); await repo.refresh() }
        }
    }

    // MARK: Shared

    private func load() async {
        let store = await repo.storeHandle()
        strap = await StrapSteps.activeStrap(model.deviceRegistry, store: store)
        checked = true
        guard let strap, let store else { return }
        settings = StrapSteps.settings(strap)
        pastDays = await StrapSteps.pastDays(store: store).count
    }

    private func change(_ edit: (inout StrapStepSettings) -> Void) {
        guard let strap else { return }
        settings = StrapSteps.choose(strap, manual: profile.stepTicksPerStep, edit)
    }

    private func line(_ text: String) -> some View {
        Text(text.noopLocalized)
            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopSettingsColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ text: String) -> some View {
        Text(text.noopLocalized)
            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopSettingsColor.note)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }
}
