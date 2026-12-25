#if os(iOS)
import CoreBluetooth
import SwiftUI
import ScaleProtocol
import StrandDesign

// Measure now: one weigh-in on a smart scale, from stepping on to every value in its place.
//
// The scale only hands over its reading when it finishes, about 30 s after stepping on. Until then
// nothing on this sheet is a number: the stages run on the timing of the scale's own display, and the
// first digits shown are the real weight landing.

/// Whether the owner has opted in to a smart scale. Nothing about scales appears until this is on.
enum NoopScaleSettings {
    static let enabledKey = "noop.scale.s400.enabled"
    static let formulaKey = "noop.scale.s400.formula"
    static let xiaomi = "xiaomi"
    static let published = "published"
    static let modelKey = "noop.scale.model"
    static let s400 = "xiaomi-s400"
    static let qn = "qn"

    /// A scale's name as Settings shows it: brand and model, or the S400, which has its own reader. Looked up one
    /// by one: some are descriptions ("Any other scale", "Older models"), and the two together are no text of ours.
    static func name(of id: String) -> String {
        ScaleCatalog.entry(id: id).map { "\($0.brand.noopLocalized) \($0.model.noopLocalized)" } ?? "Xiaomi S400"
    }
}

/// The chosen scale's card on Settings › Devices › Smart scale once it is on: the scale, what it asks for, its key,
/// and which formula the body composition uses. Change scale opens the picker.
struct NoopScaleToggle: View {
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @AppStorage(NoopScaleSettings.enabledKey) private var isOn = false
    @AppStorage(NoopScaleSettings.formulaKey) private var formula = NoopScaleSettings.xiaomi
    @State private var keySaved = NoopScaleKey.isSaved
    @State private var keyText = ""
    @State private var keyProblem = false
    @AppStorage(NoopScaleSettings.modelKey) private var model = NoopScaleSettings.s400
    @State private var choosing = false
    @State private var showingGuide = false

    private var entry: ScaleCatalogEntry? { ScaleCatalog.entry(id: model) }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            if isOn {
                HStack(spacing: NoopSpace.s) {
                    Image(systemName: entry == nil ? "checkmark.seal.fill" : "scalemass.fill")
                        .font(.system(size: NoopType.title3, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.aqua)
                        .frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(NoopScaleSettings.name(of: model))
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text(entry == nil ? "Checked on a real scale" : "Experimental. Not tested on this scale yet.")
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                        if let entry { needs(entry) }
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                NoopActionButton(title: "Change scale", variant: .secondary, size: .medium) { choosing = true }
                    .sheet(isPresented: $choosing) { NoopScalePicker(selection: $model).noopSheet() }
                    // `--noop-auto-shots` only: the walk opens the picker by name; with the switch off there is no button.
                    .onReceive(NoopAutoScroll.shotSheets) { choosing = $0 == "scale-picker" }
            }
            if isOn, let entry {
                NoopScaleDriverSetup(entry: entry).id(entry.id)
            }
            if isOn, entry == nil {
                keyRow
                VStack(alignment: .leading, spacing: NoopSpace.xs) {
                    Text("Body composition formula")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.ink)
                    if S400XiaomiFit.isInstalled {
                        NoopTabs(options: [("Xiaomi", NoopScaleSettings.xiaomi), ("Published", NoopScaleSettings.published)],
                                 selection: $formula)
                            .onChange(of: formula) { _, next in
                                Task {
                                    let person = NoopScaleData.Person(age: profile.age, male: profile.sex.lowercased().hasPrefix("m"),
                                                                      heightCm: profile.heightCm)
                                    await NoopScaleData.recalculate(repo: repo, person: person, formula: next)
                                }
                            }
                    }
                    Text(S400XiaomiFit.isInstalled && formula == NoopScaleSettings.xiaomi
                         ? "Close to Xiaomi's own numbers. Not checked against a body scan."
                         : "Equations from published studies. Body fat reads about 6 points lower than Xiaomi's on average, and sometimes much lower.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// What the scale gives, and what it asks of its owner before it can be read; the picker's tiles show neither.
    private func needs(_ entry: ScaleCatalogEntry) -> some View {
        var parts = [entry.composition ? String(localized: "Weight and body composition") : String(localized: "Weight only")]
        switch entry.setup {
        case .ownerKey: parts.append(String(localized: "Needs a key"))
        case .ownerAddress: parts.append(String(localized: "Needs its address"))
        case .none: break
        }
        if entry.writes == .userProfile { parts.append(String(localized: "Stores a profile")) }
        return Text(parts.joined(separator: " · "))
            .font(NoopHTMLFont.sans(NoopType.caption))
            .foregroundStyle(entry.setup == .none ? NoopHTMLColor.copy : NoopHTMLColor.amber)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var keyRow: some View {
        if keySaved {
            HStack {
                Label("Scale key saved on this phone", systemImage: "checkmark.circle")
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.ink)
                Spacer(minLength: NoopSpace.s)
                NoopActionButton(title: "Remove", variant: .destructive, size: .small, fullWidth: false) {
                    NoopScaleKey.remove()
                    keySaved = false
                }
            }
        } else {
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                SecureField("Paste your 32-character scale key", text: $keyText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .padding(NoopSpace.s)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                    .onSubmit(saveKey)
                if keyProblem {
                    Text("That doesn't look like a scale key. It should be 32 letters and numbers.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopPageInk(NoopHTMLColor.red))
                }
                NoopActionButton(title: "Save key", size: .medium, enabled: !keyText.isEmpty) { saveKey() }
                NoopActionButton(title: "What is this key, and how do I get it?", variant: .plain, size: .small) { showingGuide = true }
                    .sheet(isPresented: $showingGuide) { NoopScaleKeyGuide(kind: .xiaomi).noopSheet() }
            }
        }
    }

    private func saveKey() {
        keyProblem = !NoopScaleKey.save(hex: keyText)
        if !keyProblem {
            keyText = ""
            keySaved = true
        }
    }
}

// MARK: - What the scale says

enum NoopScaleEvent: Equatable, Sendable {
    /// The scale's short frames surged: someone stepped on. Carries no reading.
    case steppedOn
    case reading(XiaomiS400Session.Reading)
    /// A finished weigh-in from any other scale, with the values its own driver worked out.
    case measured(ScaleMeasurement)
    /// The scale found here gets a profile written to it, and its owner has not been asked yet.
    case needsProfileAnswer
    case bluetoothUnavailable
}

/// A recorded weigh-in, played at the real pace: 31 s from stepping on to the reading. The values are
/// made up, nothing it produces is saved, and the sheet says so on screen. Only for testing the sheet.
enum NoopScaleSample {
    case full, socks, someoneElse, silent

    /// `--scale-sample` runs the sheet on a sample; `--scale-sample=socks` picks another state.
    static var chosen: NoopScaleSample? {
        guard let arg = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--scale-sample") }) else { return nil }
        switch arg.split(separator: "=").dropFirst().first {
        case "socks": return .socks
        case "someoneElse": return .someoneElse
        case "silent": return .silent
        default: return .full
        }
    }

    func events(near lastKg: Double?) -> AsyncStream<NoopScaleEvent> {
        AsyncStream { continuation in
            let task = Task {
                try? await Task.sleep(for: .seconds(2.5))
                guard !Task.isCancelled else { return }
                continuation.yield(.steppedOn)
                guard self != .silent else { return }
                try? await Task.sleep(for: .seconds(31))
                guard !Task.isCancelled else { return }
                let base = ((lastKg ?? 80) * 10 + 3).rounded() / 10
                let reading: XiaomiS400Session.Reading
                switch self {
                case .socks: reading = .init(weightKg: base, lowOhm: nil, highOhm: nil, heartRate: nil)
                case .someoneElse: reading = .init(weightKg: base - 16, lowOhm: 610, highOhm: 562, heartRate: 88)
                default: reading = .init(weightKg: base, lowOhm: 452.6, highOhm: 411.3, heartRate: 72)
                }
                continuation.yield(.reading(reading))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// One weigh-in to keep. Only the weight, body fat and raw readings are stored: the other markers are
/// worked out from them, so an improved formula also improves old weigh-ins.
struct NoopScaleWeighIn {
    let reading: XiaomiS400Session.Reading
    let bodyFatPercent: Double?
    let formula: String
    let person: NoopScaleData.Person
    let at: Date
    /// Set for scales other than the S400, whose values come from their own drivers.
    var measurement: ScaleMeasurement? = nil
    var model: String = NoopScaleSettings.s400

    /// Kept in the weight row's note, so no new table or migration is needed.
    var note: String {
        var fields: [String: Any] = ["source": model, "formula": formula]
        if let measurement { fields.merge(NoopScaleData.noteFields(measurement)) { _, new in new } }
        if let v = reading.lowOhm { fields["lowOhm"] = v }
        if let v = reading.highOhm { fields["highOhm"] = v }
        if let v = reading.heartRate { fields["heartRate"] = v }
        let data = (try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - The sheet

struct NoopMeasureNowSheet: View {
    /// The newest weight on record, to spot a weigh-in that may be someone else's.
    let previousWeightKg: Double?
    /// Typing the weight instead, where the sheet's opener has a field for it.
    var onType: (() -> Void)? = nil
    /// Called once a weigh-in counts as the owner's. Never called for a sample.
    let onSave: (NoopScaleWeighIn) -> Void

    enum Stage: CaseIterable {
        case ready, weighing, composition, heart, landing, results, weightOnly, confirm, guest, silent, noKey, askProfile, bluetooth, denied

        /// A reading is awaited, so the phone must not lock. Not in `silent`: a reading that still comes counts, but
        /// with nobody on the scale the phone may sleep.
        var waitsForScale: Bool {
            switch self {
            case .ready, .weighing, .composition, .heart: true
            case .landing, .results, .weightOnly, .confirm, .guest, .silent, .noKey, .askProfile, .bluetooth, .denied: false
            }
        }
    }

    /// Seconds from stepping on, measured from the scale's own display. Heart holds until the reading.
    private static let compositionAt: Double = 6
    private static let heartAt: Double = 17
    /// With no reading by now the scale has finished without anything reaching this phone.
    private static let silentAt: Double = 60
    /// Nobody seen stepping on for this long after opening: say what to try. The listening goes on.
    private static let waitAt: Double = 60

    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.noopAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var stage: Stage = .ready
    @State private var run = 0
    @State private var reading: XiaomiS400Session.Reading?
    @State private var measurement: ScaleMeasurement?
    @State private var shownWeight: Double = 0
    @State private var revealed = 0
    /// Somebody else is on the scale: their weight is shown and nothing is stored.
    @State private var guest = false
    /// Why the sheet asks whose weigh-in it is.
    @State private var doubt = ScaleGuest.Reason.weight

    @AppStorage(NoopScaleSettings.formulaKey) private var formula = NoopScaleSettings.xiaomi

    private let sample = NoopScaleSample.chosen

    var body: some View {
        ZStack {
            NoopScaleAtmosphere(stage: atmosphere, color: accent.fill)
            switch stage {
            case .results:
                results.transition(.opacity)
            default:
                measuring.transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            NoopSheetHeader(title: "Measure now", subtitle: sample == nil ? nil : "Sample weigh-in, not saved") { dismiss() }
                .padding(.horizontal, NoopSpace.l)
                .padding(.top, NoopSpace.l)
        }
        .background(NoopCanvasFill())
        .task(id: run) { await listen() }
        .onChange(of: stage.waitsForScale && scenePhase != .background, initial: true) { _, on in ScreenIdle.hold(.scale, on) }
        .onDisappear { ScreenIdle.hold(.scale, false) }
    }

    private var atmosphere: Double {
        switch stage {
        case .ready, .silent, .noKey, .askProfile, .bluetooth, .denied: 0.05
        case .weighing: 0.14
        case .composition, .heart: 0.2
        case .landing, .confirm: 0.32
        case .results, .weightOnly, .guest: 0.12
        }
    }

    // MARK: Measuring

    private var measuring: some View {
        VStack(spacing: 0) {
            NoopScaleDrawing(display: display, energy: energy, contact: contact,
                             pulsing: stage == .heart, color: accent.fill)
                .frame(maxWidth: 300)
                .padding(.horizontal, NoopSpace.xxl)
                .frame(maxHeight: .infinity)
                .accessibilityHidden(true)
            VStack(spacing: NoopSpace.xs) {
                if showsWeight {
                    NoopRacingWeight(value: shownWeight)
                        .transition(.opacity)
                } else {
                    Text(headline.noopLocalized)
                        .font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium))
                        .tracking(-0.5)
                        .foregroundStyle(NoopHTMLColor.ink)
                        .multilineTextAlignment(.center)
                        .id(headline)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)),
                                                removal: .opacity.combined(with: .offset(y: -8))))
                }
                Text(detail.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(detail)
                    .transition(.opacity)
            }
            .padding(.horizontal, NoopSpace.xl)
            .frame(height: 164, alignment: .top)
            .accessibilityElement(children: .combine)
            // A fixed height, so nothing above moves when the buttons arrive.
            actions
                .padding(.horizontal, NoopSpace.l)
                .frame(height: 124, alignment: .bottom)
                .padding(.bottom, NoopSpace.l)
        }
    }

    private var showsWeight: Bool {
        (stage == .landing || stage == .weightOnly || stage == .confirm || stage == .guest) && reading != nil
    }

    private var headline: String {
        switch stage {
        case .ready: guest ? "Guest weigh-in" : "Step on barefoot"
        case .weighing: "Weighing"
        case .composition: "Reading your body"
        case .heart: "Reading your heart"
        case .silent: "Nothing reached this phone"
        case .noKey: otherScale == nil ? "Your scale key is missing" : "Your scale needs setting up"
        case .askProfile: otherScale?.profileQuestion.title ?? ""
        case .bluetooth: "Bluetooth is off"
        case .denied: "Aura may not use Bluetooth"
        default: ""
        }
    }

    private var detail: String {
        switch stage {
        case .ready where guest: "Nothing from this weigh-in is saved."
        case .ready: "Clean, dry feet with your legs apart, and a foot on each pair of electrodes."
        case .weighing: "Stand on both feet and let it settle."
        case .composition: "Stay still, with your feet flat on the electrodes."
        case .heart: "Almost there. Keep your feet where they are."
        case .weightOnly where otherScale?.composition == false: "This scale gives your weight only."
        case .weightOnly: "Got your weight. Couldn't read your body composition, usually socks or dry feet."
        case .confirm:
            switch doubt {
            case .first: "Aura has no earlier weigh-in of yours to compare this with. Is it you?"
            case .weight: "This is quite different from your last weigh-in. Is it you, with nobody in your arms?"
            case .resistance: "The weight fits, but the body reading is quite different from last time. Is it you?"
            }
        case .guest:
            guest ? "A guest's weigh-in. It isn't saved." : "Too light to be your weight, so it isn't saved."
        case .silent: otherScale == nil ? "Close the scale page in Xiaomi Home, on any phone nearby, then try again."
            : "Close the maker's app on any phone nearby, then try again."
        case .noKey: otherScale == nil ? "Add it under Settings, Devices, Smart scale. It lets Aura read your scale, and it stays on this phone."
            : "Finish it under Settings, Devices, Smart scale."
        case .askProfile: otherScale?.profileQuestion.detail ?? ""
        case .bluetooth: "Turn it on, then try again."
        case .denied: "Allow Bluetooth for Aura in iPhone Settings, then try again."
        default: " "
        }
    }

    @ViewBuilder private var actions: some View {
        switch stage {
        case .weightOnly:
            VStack(spacing: NoopSpace.xs) {
                NoopActionButton(title: "Save weight") { save(); dismiss() }
                NoopActionButton(title: "Try again", variant: .plain) { restart() }
            }
        case .confirm:
            VStack(spacing: NoopSpace.xs) {
                NoopActionButton(title: "Yes, it's me") { accepted() }
                NoopActionButton(title: "Not me", variant: .plain) {
                    guest = true
                    move(to: .guest)
                }
            }
        case .guest:
            VStack(spacing: NoopSpace.xs) {
                NoopActionButton(title: "Done") { dismiss() }
                NoopActionButton(title: "Weigh me now", variant: .plain) {
                    guest = false
                    restart()
                }
            }
        case .silent, .bluetooth:
            VStack(spacing: NoopSpace.xs) {
                NoopActionButton(title: "Try again") { restart() }
                typeInstead
            }
        case .denied:
            VStack(spacing: NoopSpace.xs) {
                NoopActionButton(title: "Open iPhone Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                typeInstead
            }
        case .noKey:
            VStack(spacing: NoopSpace.xs) {
                NoopActionButton(title: "Close") { dismiss() }
                typeInstead
            }
        case .askProfile:
            VStack(spacing: NoopSpace.xs) {
                NoopActionButton(title: "Allow it") { allowProfile() }
                typeInstead
            }
        case .ready:
            VStack(spacing: NoopSpace.xs) {
                guestChoice
                typeInstead
            }
        case .weighing, .composition, .heart:
            guestChoice
        default:
            EmptyView()
        }
    }

    private var guestChoice: some View {
        NoopActionButton(title: guest ? "It's me after all" : "Someone else is weighing in", variant: .plain) { guest.toggle() }
    }

    @ViewBuilder private var typeInstead: some View {
        if let onType { NoopActionButton(title: "Type your weight", variant: .plain, action: onType) }
    }

    private var display: NoopScaleDrawing.Display {
        switch stage {
        case .ready, .silent, .noKey, .askProfile, .bluetooth, .denied: .asleep
        case .weighing: .chase
        case .composition: .fill
        case .heart: .heart
        case .landing, .results, .weightOnly, .confirm, .guest: .weight(reading?.weightKg ?? 0)
        }
    }

    private var energy: Double {
        switch stage {
        case .ready, .silent, .noKey, .askProfile, .bluetooth, .denied: 0
        case .weighing: 0.38
        case .composition: 0.72
        case .heart: 0.94
        default: 1
        }
    }

    private var contact: Bool {
        switch stage {
        case .composition, .heart, .landing: true
        default: false
        }
    }

    // MARK: Results

    /// The chosen scale, when it isn't the S400.
    private var otherScale: ScaleCatalogEntry? {
        ScaleCatalog.entry(id: UserDefaults.standard.string(forKey: NoopScaleSettings.modelKey) ?? NoopScaleSettings.s400)
    }

    private var composition: S400Composition? {
        if let measurement { return NoopScaleData.composition(measurement, scale: model) }
        guard let reading else { return nil }
        return NoopScaleData.composition(reading, person: person, formula: formula)
    }

    /// What the scale itself read, without a scan's correction: the value that is stored.
    private var measuredFat: Double? {
        if let measurement { return NoopScaleData.measured(measurement)?.bodyFatPercent }
        return reading.flatMap { NoopScaleData.measured($0, person: person, formula: formula) }?.bodyFatPercent
    }

    private var model: String { otherScale?.id ?? NoopScaleSettings.s400 }

    private var person: NoopScaleData.Person {
        NoopScaleData.Person(age: profile.age, male: profile.sex.lowercased().hasPrefix("m"), heightCm: profile.heightCm)
    }

    private var results: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.xl) {
                VStack(spacing: NoopSpace.xxs) {
                    NoopRacingWeight(value: reading?.weightKg ?? 0)
                    if let change { Text(change.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy) }
                }
                .frame(maxWidth: .infinity)
                if let c = composition {
                    // The column adds up to the whole body, so it needs all four parts.
                    if c.waterKg != nil, c.fatMassKg != nil, c.proteinKg != nil, c.boneKg != nil {
                        NoopBodySorted(composition: c, weightKg: reading?.weightKg ?? 1, revealed: revealed, color: accent.fill)
                    }
                    NoopScaleTiles(tiles: tiles(c), revealed: revealed, startAt: NoopBodySorted.parts)
                } else {
                    Text("Your height, age or reading is outside what the scale's formulas cover, so this is your weight only.")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.l)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            NoopActionButton(title: "Done") { dismiss() }
                .padding(.horizontal, NoopSpace.l)
                .padding(.top, NoopSpace.xxl)
                .padding(.bottom, NoopSpace.s)
                .background(LinearGradient(colors: [.clear, NoopHTMLColor.canvas, NoopHTMLColor.canvas],
                                           startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false))
                .opacity(revealed > 0 ? 1 : 0)
        }
    }

    private var change: String? {
        guard let previousWeightKg, let reading else { return nil }
        let delta = reading.weightKg - previousWeightKg
        if abs(delta) < 0.05 { return "The same as last time" }
        return String(format: (UnitPrefs.massSystem == .imperial ? "%@%.1f lb since last time" : "%@%.1f kg since last time").noopLocalized,
                      locale: AppLanguage.activeLocale, delta > 0 ? "+" : "−", abs(NoopScaleUnit.shown(delta)))
    }

    private func tiles(_ c: S400Composition) -> [NoopScaleTiles.Tile] {
        var out: [NoopScaleTiles.Tile] = []
        func add(_ title: String, _ value: Double?, _ format: String, _ unit: String) {
            guard let value else { return }
            out.append(.init(title: title, value: String(format: format, value), unit: unit))
        }
        add("Score", c.score, "%.0f", "of 100")
        add("Body fat", c.bodyFatPercent, "%.1f", "%")
        add("Skeletal muscle", c.skeletalMuscleKg.map(NoopScaleUnit.shown), "%.1f", NoopScaleUnit.label)
        add("Metabolism", c.basalMetabolismKcal, "%.0f", "kcal")
        add("Fat-free mass", c.fatFreeMassKg.map(NoopScaleUnit.shown), "%.1f", NoopScaleUnit.label)
        add(String(localized: "Visceral fat"), c.visceralFatLevel, "%.0f", "level")
        if let reading, let hr = reading.heartRate { add("Heart rate", Double(hr), "%.0f", "bpm") }
        add("Body age", c.bodyAge, "%.0f", "years")
        return out
    }

    // MARK: The run

    private func listen() async {
        var stepClock: Task<Void, Never>?
        defer { stepClock?.cancel() }
        let events: AsyncStream<NoopScaleEvent>
        if let sample {
            events = sample.events(near: previousWeightKg)
        } else if let otherScale {
            let saved = NoopScaleDriverStore.load(otherScale.id)
            // Some QN scales need no profile, which only the connected scale tells: the runner says when to ask.
            guard otherScale.isReady(saved: saved) || otherScale.id == NoopScaleSettings.qn else {
                move(to: otherScale.isReady(saved: saved.merging([ScaleCatalogEntry.allowProfileKey: "true"]) { $1 }) ? .askProfile : .noKey)
                return
            }
            events = NoopScaleRunner.events(entry: otherScale, user: ScaleUser(age: person.age, male: person.male, heightCm: person.heightCm),
                                            onLate: { late in Task { await keepLate(late, scale: otherScale.id) } }) { line in
                AppModel.shared?.live.append(log: AppModel.stamped(line))
            }
        } else if let key = NoopScaleKey.load() {
            events = NoopScaleListener.events(key: key)
        } else {
            move(to: .noKey)
            return
        }
        stepClock = Task {
            try? await Task.sleep(for: .seconds(Self.waitAt))
            guard !Task.isCancelled else { return }
            move(to: .silent)
        }
        for await event in events {
            guard !Task.isCancelled else { return }
            switch event {
            case .steppedOn:
                stepClock?.cancel()
                move(to: .weighing)
                NoopHaptics.play(.anticipate)
                stepClock = Task { await runStages() }
            case .reading(let value):
                stepClock?.cancel()
                reading = value
                await land(value)
            case .measured(let value):
                stepClock?.cancel()
                measurement = value
                let shown = XiaomiS400Session.Reading(weightKg: value.weightKg, lowOhm: value.resistanceOhm, highOhm: nil, heartRate: value.heartRate)
                reading = shown
                await land(shown)
            case .needsProfileAnswer:
                stepClock?.cancel()
                move(to: .askProfile)
            case .bluetoothUnavailable:
                stepClock?.cancel()
                move(to: CBCentralManager.authorization == .denied || CBCentralManager.authorization == .restricted ? .denied : .bluetooth)
            }
        }
    }

    private func runStages() async {
        let stages: [(Double, Stage)] = [(Self.compositionAt, .composition), (Self.heartAt, .heart), (Self.silentAt, .silent)]
        var elapsed: Double = 0
        for (at, next) in stages {
            try? await Task.sleep(for: .seconds(at - elapsed))
            guard !Task.isCancelled else { return }
            elapsed = at
            move(to: next)
            NoopHaptics.play(next == .silent ? .cancel : .tick)
        }
    }

    private func land(_ value: XiaomiS400Session.Reading) async {
        shownWeight = 0
        let next = await route(value)
        move(to: next)
        // The take-off: racing up hard, then easing into the real number.
        noopWithAnimation(.timingCurve(0.12, 0.8, 0.16, 1, duration: 1.25)) { shownWeight = value.weightKg }
        try? await Task.sleep(for: .seconds(reduceMotion ? 0.1 : 1.05))
        NoopHaptics.play(.land)
        guard next == .landing else { return }
        save()
        try? await Task.sleep(for: .seconds(0.75))
        await showResults()
    }

    /// Where a reading goes: straight to the wearer's results only when nothing about it speaks for somebody else.
    private func route(_ value: XiaomiS400Session.Reading) async -> Stage {
        let earlier = await lastWeighIn()
        if guest { return .guest }
        switch ScaleGuest.check(weightKg: value.weightKg, ohm: otherScale == nil ? value.lowOhm : nil, earlier: earlier) {
        case .tooLight: return .guest
        case .ask(let reason):
            doubt = reason
            return .confirm
        case .wearer: return hasBodyValues ? .landing : .weightOnly
        }
    }

    /// The newest weigh-in on record, from anywhere, with the newest resistance this scale read.
    private func lastWeighIn() async -> ScaleGuest.Earlier? {
        let typed = previousWeightKg.map { ScaleGuest.Earlier(weightKg: $0) }
        guard let store = await repo.storeHandle() else { return typed }
        let logged = (try? await store.bodyMeasurements(deviceId: repo.deviceId)) ?? []
        let rows = await NoopFitnessBodyScreen.mergingHealth(logged, store: store)
        guard let newest = NoopProfileWeight.newest(rows) else { return typed }
        let ohm = rows.sorted { $0.ts > $1.ts }.lazy.compactMap { NoopScaleData.reading(fromWeightRow: $0)?.lowOhm }.first
        return .init(weightKg: newest.value, ohm: ohm)
    }

    private func accepted() {
        guard hasBodyValues else { move(to: .weightOnly); return }
        save()
        Task { await showResults() }
    }

    /// Whether this weigh-in has more to show than the weight.
    private var hasBodyValues: Bool {
        if let measurement { return measurement.bodyFatPercent != nil }
        return reading?.lowOhm != nil
    }

    private func showResults() async {
        move(to: .results)
        try? await Task.sleep(for: .seconds(reduceMotion ? 0 : 0.3))
        let total = NoopBodySorted.parts + 8
        for step in 1...total {
            guard !Task.isCancelled else { return }
            noopWithAnimation(.spring(duration: 0.42, bounce: 0.14)) { revealed = step }
            if step <= NoopBodySorted.parts { NoopHaptics.play(.tick) }
            try? await Task.sleep(for: .seconds(reduceMotion ? 0 : step <= NoopBodySorted.parts ? 0.2 : 0.05))
        }
        NoopHaptics.play(.save)
    }

    private func save() {
        guard sample == nil, let reading else { return }
        if let measurement { NoopScaleRunner.lastSaved = (measurement, Date()) }
        onSave(NoopScaleWeighIn(reading: reading, bodyFatPercent: measuredFat,
                                formula: formula, person: person, at: Date(), measurement: measurement,
                                model: model))
    }

    /// A weigh-in the scale's driver still held when this sheet closed or started again. Nobody can be asked about it
    /// any more, so it is kept only when it is clearly the wearer's.
    private func keepLate(_ late: ScaleMeasurement, scale: String) async {
        let earlier = await lastWeighIn()
        guard !guest, case .wearer = ScaleGuest.check(weightKg: late.weightKg, ohm: nil, earlier: earlier) else { return }
        NoopScaleRunner.lastSaved = (late, Date())
        onSave(NoopScaleWeighIn(reading: .init(weightKg: late.weightKg, lowOhm: late.resistanceOhm, highOhm: nil, heartRate: late.heartRate),
                                bodyFatPercent: NoopScaleData.measured(late)?.bodyFatPercent,
                                formula: formula, person: person, at: Date(), measurement: late, model: scale))
        NoopToastCenter.shared.show(String(localized: "Your weigh-in is saved."), symbol: "scalemass.fill")
    }

    private func allowProfile() {
        guard let id = otherScale?.id else { return }
        NoopScaleDriverStore.save(NoopScaleDriverStore.load(id).merging([ScaleCatalogEntry.allowProfileKey: "true"]) { $1 }, id: id)
        restart()
    }

    private func restart() {
        reading = nil
        measurement = nil
        shownWeight = 0
        revealed = 0
        move(to: .ready)
        run += 1
    }

    private func move(to next: Stage) {
        noopWithAnimation(.smooth(duration: 0.38)) { stage = next }
    }
}

// MARK: - The number

/// A scale figure stored in kilograms, in the wearer's unit.
enum NoopScaleUnit {
    static func shown(_ kg: Double) -> Double { UnitPrefs.massSystem == .imperial ? UnitFormatter.kgToPounds(kg) : kg }
    static var label: String { UnitFormatter.massUnit(UnitPrefs.massSystem) }
}

/// The weight, racing up through its digits and landing. Every frame shows one tenth-of-a-kilogram step.
private struct NoopRacingWeight: View, Animatable {
    var value: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(String(format: "%.1f", locale: AppLanguage.activeLocale, NoopScaleUnit.shown(value)))
                .font(NoopHTMLFont.outfit200(NoopType.display))
                .tracking(-2.5)
                .monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(NoopScaleUnit.label)
                .font(NoopHTMLFont.sans(NoopType.body, weight: .medium))
                .foregroundStyle(NoopHTMLColor.copy)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: (UnitPrefs.massSystem == .imperial ? "%.1f pounds" : "%.1f kilograms").noopLocalized,
                                   locale: AppLanguage.activeLocale, NoopScaleUnit.shown(value)))
    }
}

// MARK: - The scale

/// The scale, drawn from above and tilted a little: a dark glass plate with four electrodes, two feet,
/// and the same small display as the real one, which shows the same stage at the same moment.
struct NoopScaleDrawing: View {
    enum Display: Equatable {
        case asleep, chase, fill, heart
        case weight(Double)
    }

    let display: Display
    /// 0...1, the line of light climbing the plate's edge.
    let energy: Double
    /// The electrodes under the feet are lit and passing a current.
    let contact: Bool
    let pulsing: Bool
    let color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared

    private let shape = RoundedRectangle(cornerRadius: 44, style: .continuous)

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                plate(side)
                electrodes(side)
                ForEach([-1.0, 1.0], id: \.self) { sideSign in
                    NoopScaleFoot(mirrored: sideSign < 0)
                        .fill(NoopHTMLColor.ink.opacity(footOpacity))
                        .frame(width: side * Foot.width, height: side * Foot.height)
                        .offset(x: side * Foot.x * sideSign, y: side * Foot.y)
                        .scaleEffect(footOn ? 1 : 1.05)
                        .noopAnimation(.spring(duration: 0.5, bounce: 0.12), value: footOn)
                }
                if pulsing && !reduceMotion { NoopScaleHeartRings(color: color).frame(width: side, height: side) }
                NoopScaleDisplay(display: display, color: color)
                    .frame(width: side * 0.38, height: side * 0.14)
                    .offset(y: -side * 0.32)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .rotation3DEffect(.degrees(reduceMotion ? 0 : 18), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
        // A slow breath while the scale sleeps; still whenever the motion gate says so.
        .noopEndless(display == .asleep && !motion.poseStill(reduceMotion)) { t in
            let size = 1 + 0.012 * NoopSwing.at(t, up: 2.8)
            return NoopPose(scale: CGSize(width: size, height: size))
        }
    }

    /// Where a foot sits on the plate, as fractions of its side. The electrodes are placed from this,
    /// so the ball and heel of each foot land on a pad.
    private enum Foot {
        static let width: CGFloat = 0.25, height: CGFloat = 0.54
        static let x: CGFloat = 0.2, y: CGFloat = 0.09
    }

    private var footOn: Bool { display != .asleep }
    private var footOpacity: Double { display == .asleep ? 0.1 : 0.42 }

    private func plate(_ side: CGFloat) -> some View {
        shape
            .fill(LinearGradient(colors: [Color.white.opacity(0.1), Color.white.opacity(0.03)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            .overlay {
                // The climb: from the bottom centre up both sides at once, faster than the eye expects
                // and easing as it nears the top.
                NoopScaleEdge(energy: energy)
                    .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .shadow(color: color.opacity(0.55), radius: 10)
                .noopAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 1.4), value: energy)
            }
    }

    private func electrodes(_ side: CGFloat) -> some View {
        let d = side * Foot.width * 0.86
        let ballY = side * (Foot.y - Foot.height * 0.17), heelY = side * (Foot.y + Foot.height * 0.33)
        return ZStack {
            ForEach(0..<4, id: \.self) { i in
                Circle()
                    .fill(contact ? color.opacity(0.34) : Color.white.opacity(0.07))
                    .overlay(Circle().strokeBorder(contact ? color : Color.white.opacity(0.1), lineWidth: contact ? 1.5 : 0.5))
                    .shadow(color: contact ? color.opacity(0.5) : .clear, radius: 14)
                    .frame(width: d, height: d)
                    .offset(x: side * Foot.x * (i % 2 == 0 ? -1 : 1), y: i < 2 ? ballY : heelY)
                    .noopAnimation(.smooth(duration: 0.4).delay(Double(i) * 0.06), value: contact)
            }
        }
    }
}

/// The line that climbs the plate's edge, drawn from the bottom centre up both sides.
private struct NoopScaleEdge: Shape {
    var energy: Double
    var animatableData: Double {
        get { energy }
        set { energy = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let inset = rect.insetBy(dx: 1, dy: 1)
        let r: CGFloat = 43
        var right = Path()
        right.move(to: CGPoint(x: inset.midX, y: inset.maxY))
        right.addLine(to: CGPoint(x: inset.maxX - r, y: inset.maxY))
        right.addArc(center: CGPoint(x: inset.maxX - r, y: inset.maxY - r), radius: r,
                     startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true)
        right.addLine(to: CGPoint(x: inset.maxX, y: inset.minY + r))
        right.addArc(center: CGPoint(x: inset.maxX - r, y: inset.minY + r), radius: r,
                     startAngle: .degrees(0), endAngle: .degrees(-90), clockwise: true)
        right.addLine(to: CGPoint(x: inset.midX, y: inset.minY))
        var out = right.trimmedPath(from: 0, to: energy)
        out.addPath(out.applying(CGAffineTransform(translationX: rect.width, y: 0).scaledBy(x: -1, y: 1)))
        return out
    }
}

/// A bare foot from above, drawn as the right foot: the big toe and the arch on the inside, facing the
/// other foot. `mirrored` makes it the left.
private struct NoopScaleFoot: Shape {
    let mirrored: Bool

    func path(in r: CGRect) -> Path {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: r.minX + (mirrored ? 1 - x : x) * r.width, y: r.minY + y * r.height)
        }
        var p = Path()
        p.move(to: at(0.5, 1))
        p.addCurve(to: at(0.86, 0.26), control1: at(0.86, 1), control2: at(0.72, 0.5))
        p.addCurve(to: at(0.34, 0.17), control1: at(0.96, 0.17), control2: at(0.56, 0.13))
        p.addCurve(to: at(0.12, 0.36), control1: at(0.2, 0.19), control2: at(0.08, 0.26))
        p.addCurve(to: at(0.5, 1), control1: at(0.18, 0.56), control2: at(0.12, 1))
        p.closeSubpath()
        let toes: [(x: CGFloat, y: CGFloat, w: CGFloat)] = [
            (0.22, 0.075, 0.27), (0.46, 0.055, 0.17), (0.63, 0.08, 0.15), (0.78, 0.115, 0.13), (0.91, 0.165, 0.11)
        ]
        for toe in toes {
            let c = at(toe.x, toe.y)
            let w = toe.w * r.width, h = w * 1.25
            p.addEllipse(in: CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h))
        }
        return p
    }
}

/// Soft rings leaving the plate at a resting heart's pace. Decoration: the beat isn't the reading.
private struct NoopScaleHeartRings: View {
    let color: Color

    var body: some View {
        NoopAnimatedTimeline { context in
            Canvas { g, size in
                let t = context.date.timeIntervalSinceReferenceDate
                let period = 0.95
                for i in 0..<3 {
                    let phase = (t / period + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    let radius = size.width * (0.14 + 0.5 * phase)
                    let rect = CGRect(x: size.width / 2 - radius, y: size.height * 0.5 - radius, width: radius * 2, height: radius * 2)
                    g.stroke(Path(ellipseIn: rect), with: .color(color.opacity(0.28 * (1 - phase))), lineWidth: 1.5)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - The small display

/// The scale's own seven-segment window, mirrored: dashes while it works, a heart while it reads the
/// pulse, the real weight when it lands.
private struct NoopScaleDisplay: View {
    let display: NoopScaleDrawing.Display
    let color: Color

    var body: some View {
        NoopAnimatedTimeline(minimumInterval: 1 / 30, paused: !animates) { context in
            Canvas { g, size in
                draw(&g, size, context.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private var animates: Bool {
        switch display {
        case .chase, .fill, .heart: true
        default: false
        }
    }

    private func draw(_ g: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let lit = GraphicsContext.Shading.color(NoopHTMLColor.ink)
        let w = size.width / 4.4, h = size.height
        func dash(_ i: Int, on: Bool) {
            guard on else { return }
            let r = CGRect(x: CGFloat(i) * w * 1.1 + w * 0.12, y: h / 2 - 2, width: w * 0.76, height: 4)
            g.fill(Path(roundedRect: r, cornerRadius: 2, style: .continuous), with: lit)
        }
        switch display {
        case .asleep: break
        case .chase:
            let lead = Int(t * 7).quotientAndRemainder(dividingBy: 4).remainder
            for i in 0..<4 { dash(i, on: i == lead) }
        case .fill:
            let count = Int(t * 1.4).quotientAndRemainder(dividingBy: 5).remainder
            for i in 0..<4 { dash(i, on: i < count) }
        case .heart:
            let lead = Int(t * 7).quotientAndRemainder(dividingBy: 3).remainder
            for i in 0..<3 { dash(i, on: i != lead) }
            var heart = g
            heart.opacity = 0.65 + 0.35 * sin(t * 6.6)
            heart.draw(Text(Image(systemName: "heart.fill")).font(.system(size: h * 0.62)).foregroundStyle(color),
                       at: CGPoint(x: size.width - w / 2, y: h / 2))
        case .weight(let kg):
            g.draw(Text(String(format: "%.1f", locale: AppLanguage.activeLocale, kg))
                .font(.system(size: h * 0.92, weight: .light, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink),
                   at: CGPoint(x: size.width / 2, y: h / 2))
        }
    }
}

// MARK: - Body

/// The sorting moment: water, fat, protein and bone leave the centre and take their place, each growing
/// to its real share of a column that is you, by weight. Each value sits level with its own segment.
private struct NoopBodySorted: View {
    static let parts = 4

    let composition: S400Composition
    let weightKg: Double
    let revealed: Int
    let color: Color

    private var rows: [(title: String, kg: Double, tint: Color)] {
        [("Water", composition.waterKg ?? 0, NoopHTMLColor.blue),
         ("Fat", composition.fatMassKg ?? 0, NoopHTMLColor.amber),
         ("Protein", composition.proteinKg ?? 0, color),
         ("Bone", composition.boneKg ?? 0, NoopHTMLColor.inkSoft)]
    }

    var body: some View {
        HStack(alignment: .top, spacing: NoopSpace.xl) {
            column
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    let on = revealed > index
                    HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xxs) {
                            Text(String(format: "%.1f", locale: AppLanguage.activeLocale, NoopScaleUnit.shown(row.kg)))
                                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(NoopHTMLColor.ink)
                            Text(NoopScaleUnit.label)
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopHTMLColor.copy)
                        }
                        HStack(spacing: NoopSpace.xs - 2) {
                            Circle().fill(row.tint).frame(width: 7, height: 7)
                            Text(row.title.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopHTMLColor.copy)
                        }
                    }
                    Spacer(minLength: NoopSpace.s)
                    Text(String(format: "%.0f%%", locale: AppLanguage.activeLocale, row.kg / weightKg * 100))
                        .font(NoopHTMLFont.outfit(NoopType.subhead))
                        .monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.copy)
                    }
                    // Each value leaves the weight above and flies down to its place.
                    .opacity(on ? 1 : 0)
                    .blur(radius: on ? 0 : 5)
                    .scaleEffect(on ? 1 : 0.62)
                    .offset(x: on ? 0 : 20, y: on ? 0 : -CGFloat(120 + index * 78))
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var column: some View {
        let total = max(rows.map(\.kg).reduce(0, +), 1)
        return GeometryReader { geo in
            let usable = geo.size.height - 3 * CGFloat(rows.count - 1)
            VStack(spacing: 3) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(row.tint)
                        .frame(height: revealed > index ? max(usable * row.kg / total, 5) : 0)
                        .opacity(revealed > index ? 1 : 0)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(width: 44, height: 268)
        .padding(NoopSpace.xxs)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }
}

private struct NoopScaleTiles: View {
    struct Tile: Identifiable {
        var id: String { title }
        let title: String
        let value: String
        let unit: String
    }

    let tiles: [Tile]
    let revealed: Int
    let startAt: Int

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: NoopSpace.s), GridItem(.flexible())], spacing: NoopSpace.s) {
            ForEach(Array(tiles.enumerated()), id: \.element.id) { index, tile in
                let on = revealed > startAt + index
                VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                    HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xxs) {
                        Text(tile.value.noopLocalized)
                            .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text(tile.unit.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                    }
                    Text(tile.title.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(NoopSpace.m)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                .opacity(on ? 1 : 0)
                .offset(y: on ? 0 : 10)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The sheet's only ambient: a low glow from below that rises with the measurement and stills with it.
private struct NoopScaleAtmosphere: View {
    let stage: Double
    let color: Color

    var body: some View {
        RadialGradient(colors: [color.opacity(stage), .clear], center: .bottom, startRadius: 0, endRadius: 520)
            .ignoresSafeArea()
            .noopAnimation(.smooth(duration: 1.2), value: stage)
            .allowsHitTesting(false)
    }
}
#endif
