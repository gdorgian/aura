#if os(iOS)
import Charts
import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - ECG (record on a WHOOP MG, measure every beat, compare with Apple Watch)
//
// The strap's result is the strap's: Aura names it in plain words and never classifies a rhythm itself.
// What Aura adds is measured: every beat, heart rate, HRV, and (Labs) the PR, QRS and QT timings, each shown
// with the accuracy `Tools/EcgCheck` measured on cardiologist-labelled public ECG (`EcgAccuracy`).

/// The strap's result in the wearer's words, its colour, and the shared keys.
enum NoopEcgResult {
    /// Labs › ECG timings.
    static let timingsKey = "aura.ecg.timings"
    /// The heart's colour across every ECG surface.
    static let accent = NoopHTMLColor.red

    static func title(_ category: String) -> String {
        switch category {
        case "sinusRhythm": return String(localized: "Sinus rhythm")
        case "lowHeartRate": return String(localized: "Low heart rate")
        case "possibleAfib": return String(localized: "Possible atrial fibrillation")
        case "afibHighHeartRate": return String(localized: "Possible atrial fibrillation, fast heart rate")
        case "highHeartRate": return String(localized: "Fast heart rate")
        case "highHeartRateNoAfib": return String(localized: "Fast heart rate, no sign of atrial fibrillation")
        case "inconclusive": return String(localized: "Inconclusive")
        default: return String(localized: "Unreadable")
        }
    }

    static func tint(_ category: String) -> Color {
        switch category {
        case "sinusRhythm": return NoopHTMLColor.green
        case "possibleAfib", "afibHighHeartRate": return NoopHTMLColor.red
        case "lowHeartRate", "highHeartRate", "highHeartRateNoAfib": return NoopHTMLColor.warm
        default: return NoopHTMLColor.faint
        }
    }

    /// The strap's unreadable reasons as advice.
    static func advice(_ reasons: [String]) -> [String] {
        var out: [String] = []
        if reasons.contains("low_amplitude") {
            out.append(String(localized: "The signal was weak. Wear the band snug, and press the clasp a little firmer."))
        }
        if reasons.contains("significant_noise") {
            out.append(String(localized: "There was too much movement. Rest both arms on a table or your lap."))
        }
        if reasons.contains("unstable_signal") {
            out.append(String(localized: "The signal kept shifting. Hold still and keep the same finger on the clasp."))
        }
        if reasons.contains("not_enough_data") {
            out.append(String(localized: "The reading ended too soon. Keep your finger on until it finishes."))
        }
        if out.isEmpty { out.append(String(localized: "Sit still, wear the band snug, and keep a finger on the clasp the whole time.")) }
        return out
    }

    static func failure(_ reason: String) -> (title: String, detail: String) {
        switch reason {
        case "timeout":
            return (String(localized: "No finger on the clasp"),
                    String(localized: "The strap waited two minutes. Start again when you are ready to hold the clasp."))
        case "disconnected":
            return (String(localized: "The strap disconnected"),
                    String(localized: "Aura stops the reading on the strap as soon as it reconnects."))
        case "interruptions":
            return (String(localized: "Contact kept breaking"),
                    String(localized: "The finger left the clasp three times. Rest your arms and hold it steady."))
        case "save":
            return (String(localized: "The reading could not be saved"),
                    String(localized: "The strap finished, but Aura could not write it. Try once more."))
        default:
            return (String(localized: "The strap did not start"),
                    String(localized: "It did not accept the reading. Wait a moment, then try again."))
        }
    }
}

// MARK: - Heart page card

/// Heart's ECG card: an invitation for an MG wearer with no readings, the newest three, and Record.
struct NoopEcgReadingsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(Repository.self) private var repo
    @State private var readings: [EcgReading] = []
    @State private var open: EcgReading?
    @State private var showingAll = false
    @State private var recording = false

    private static let shown = 3
    private var recorder: EcgRecorder { .shared }
    private var isMG: Bool { model.live.whoop5Variant == "MG" }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
            if !readings.isEmpty || isMG {
                HStack(alignment: .center) {
                    Text("ECG")
                        .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold))
                        .textCase(String.noopHasCaps ? .uppercase : nil).noopCapsTracking(0.8)
                        .foregroundStyle(.noopCardFaint)
                    Spacer(minLength: 0)
                    if isMG, !readings.isEmpty {
                        NoopActionButton(title: "Take a reading", systemImage: "waveform.path.ecg",
                                         variant: .secondary, size: .small, fullWidth: false) { recording = true }
                    }
                }
                if readings.isEmpty {
                    invitation
                } else {
                    NoopEcgList(readings: Array(readings.prefix(Self.shown)), glass: true) { open = $0 }
                    if readings.count > Self.shown {
                        Button(String(localized: "All \(readings.count) readings")) { showingAll = true }
                            .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .buttonStyle(NoopPlainHitStyle())
                            .padding(.top, NoopSpace.xxs)
                    }
                }
            }
        }
        .task(id: recordingDone) { await load() }
        .sheet(item: $open) { reading in
            NoopEcgReadingView(reading: reading) { Task { await load() } }
                .noopThemeCards(.noop, .neutral, neon: .day)
                .presentationDetents([.large])
                .presentationBackground(NoopHTMLColor.canvas)
                .noopSheetPane()
        }
        .sheet(isPresented: $showingAll) {
            NoopEcgAllReadings(readings: readings) { Task { await load() } }
                .noopThemeCards(.noop, .neutral, neon: .day)
                .presentationDetents([.large])
                .presentationBackground(NoopHTMLColor.canvas)
                .noopSheetPane()
        }
        .sheet(isPresented: $recording, onDismiss: { Task { await load() } }) {
            NoopEcgRecordSheet()
                .noopThemeCards(.noop, .neutral, neon: .day)
                .presentationDetents([.large])
                .presentationBackground(NoopHTMLColor.canvas)
                .noopSheetPane()
                .interactiveDismissDisabled(recorder.phase.isRunning)
        }
    }

    /// Changes when a reading is saved, so the list reloads under the sheet.
    private var recordingDone: String {
        if case .done(let id) = recorder.phase { return id }
        return ""
    }

    private func load() async {
        readings = (try? await repo.storeHandle()?.ecgReadings()) ?? []
    }

    private var invitation: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            HStack(spacing: NoopSpace.s) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(NoopEcgResult.accent)
                    .frame(width: 44, height: 44)
                    .background(NoopEcgResult.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Take an ECG")
                        .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("30 seconds, a finger on the clasp")
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(.noopCardFaint)
                }
            }
            Text("Your MG reads your heart's electrical rhythm. Aura draws it, measures every beat, and keeps it here.")
                .noopCardFont(.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            NoopActionButton(title: "Take a reading", systemImage: "waveform.path.ecg", size: .medium) {
                recording = true
            }
            .environment(\.noopAccent, NoopAccent(fill: NoopEcgResult.accent))
        }
        .padding(NoopSpace.cardPadding)
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
    }
}

struct NoopEcgList: View {
    let readings: [EcgReading]
    /// On the Heart sheet: one shared clear glass behind the whole list. Elsewhere the dark card.
    var glass = false
    let select: (EcgReading) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(readings.enumerated()), id: \.element.id) { index, reading in
                Button { select(reading) } label: { row(reading) }
                    .buttonStyle(NoopPlainHitStyle())
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Opens the reading")
                if index < readings.count - 1 {
                    Divider().overlay(NoopHTMLColor.border).padding(.leading, 66)
                }
            }
        }
        .background(glass ? .clear : NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .modifier(NoopStackSurface(on: glass, radius: NoopRadius.panel, inset: NoopSpace.s))
    }

    private func row(_ reading: EcgReading) -> some View {
        let tint = NoopEcgResult.tint(reading.category)
        return HStack(spacing: 14) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(NoopEcgResult.title(reading.category))
                    .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1)
                Text(NoopEcgReadingView.subtitle(reading))
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(.noopCardFaint)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.noopCardFaint)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

// MARK: - Recording

struct NoopEcgRecordSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(Repository.self) private var repo
    @State private var saved: EcgReading?
    @State private var wrist = EcgRecorder.shared.wrist

    private var recorder: EcgRecorder { .shared }

    var body: some View {
        ScrollView {
            VStack(spacing: NoopSpace.xl) {
                switch recorder.phase {
                case .idle, .notReady, .cancelled: setup
                case .preparing, .waiting, .recording, .contactLost, .saving, .stopping: live
                case .done: result
                case .unreadable(let reasons):
                    outcome(symbol: "waveform.slash", tint: NoopHTMLColor.warm,
                            title: String(localized: "The strap could not read it"), lines: NoopEcgResult.advice(reasons))
                case .inconclusiveRetry:
                    outcome(symbol: "arrow.clockwise", tint: NoopHTMLColor.warm, title: String(localized: "One more try"),
                            lines: [String(localized: "The strap could not settle on a result. A second reading usually does.")],
                            retry: true)
                case .failed(let reason):
                    let f = NoopEcgResult.failure(reason)
                    outcome(symbol: "exclamationmark.triangle", tint: NoopHTMLColor.amber, title: f.title, lines: [f.detail])
                }
            }
            .padding(.horizontal, NoopSpace.gutter)
            .padding(.bottom, NoopSpace.xxl)
            .animation(NoopMotion.enter, value: phaseKey)
        }
        .scrollIndicators(.hidden)
        .noopSheetHeader {
            NoopSheetHeader(title: "ECG", subtitle: subtitle) { close() }
        }
        .background(NoopHTMLColor.canvas)
        .environment(\.noopAccent, NoopAccent(fill: NoopEcgResult.accent))
        .sensoryFeedback(trigger: phaseKey) { _, new in
            switch new {
            case "recording": .impact(weight: .light)
            case "contactLost": .warning
            case "done": .success
            case "failed", "unreadable": .error
            default: nil
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, recorder.phase.isRunning { Task { await recorder.cancel() } }
        }
        .onChange(of: recorder.phase.isRunning, initial: true) { _, running in
            UIApplication.shared.isIdleTimerDisabled = running
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            if recorder.phase.isRunning {
                Task { await recorder.cancel(); recorder.dismiss() }
            } else {
                recorder.dismiss()
            }
        }
        .task(id: phaseKey) {
            if case .done(let id) = recorder.phase {
                saved = (try? await repo.storeHandle()?.ecgReadings())?.first { $0.id == id }
            }
        }
    }

    private var phaseKey: String {
        switch recorder.phase {
        case .idle: "idle"
        case .notReady: "notReady"
        case .preparing: "preparing"
        case .waiting: "waiting"
        case .recording: "recording"
        case .contactLost: "contactLost"
        case .saving: "saving"
        case .stopping: "stopping"
        case .done: "done"
        case .unreadable: "unreadable"
        case .inconclusiveRetry: "retry"
        case .cancelled: "cancelled"
        case .failed: "failed"
        }
    }

    private var subtitle: String? {
        switch recorder.phase {
        case .waiting, .recording, .contactLost:
            wrist == .left ? String(localized: "Left wrist") : String(localized: "Right wrist")
        default: nil
        }
    }

    private func close() {
        if recorder.phase.isRunning { Task { await recorder.cancel() } }
        dismiss()
    }

    // MARK: Before

    private var setup: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xl) {
            NoopEcgClaspIllustration(active: false)
                .frame(maxWidth: .infinity)
                .frame(height: 170)
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                Text("Which wrist is the band on?")
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.faint)
                NoopTabs(options: [(String(localized: "Left"), EcgRecorder.Wrist.left),
                                   (String(localized: "Right"), EcgRecorder.Wrist.right)],
                         selection: $wrist)
                    .onChange(of: wrist) { _, w in recorder.wrist = w }
            }
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                step(1, String(localized: "Sit down and rest both arms on a table or your lap."))
                step(2, String(localized: "Wear the band snug, sensor against the skin."))
                step(3, String(localized: "Touch the metal clasp with a finger of your other hand, and hold still for 30 seconds."))
            }
            VStack(spacing: NoopSpace.s) {
                NoopActionButton(title: "Start", enabled: recorder.canRecord) {
                    Task { await recorder.start() }
                }
                if !recorder.canRecord {
                    Text("Connect your MG to take a reading.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.faint)
                }
            }
            NoopEcgDisclaimer()
        }
        .padding(.top, NoopSpace.s)
        .transition(.opacity)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
            Text("\(n)")
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .bold))
                .foregroundStyle(NoopEcgResult.accent)
                .frame(width: 24, height: 24)
                .background(NoopEcgResult.accent.opacity(0.14), in: Circle())
            Text(text)
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: During

    private var live: some View {
        let phase = recorder.phase
        let lost = phase == .contactLost
        let ring = lost ? NoopHTMLColor.amber : NoopEcgResult.accent
        let secondsLeft = max(0, Int((Double(100 - recorder.progress) * 0.3).rounded(.up)))
        return VStack(spacing: NoopSpace.xl) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.06), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: CGFloat(recorder.progress) / 100)
                    .stroke(ring, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: ring.opacity(0.45), radius: 10)
                    .animation(.linear(duration: 1), value: recorder.progress)
                VStack(spacing: 4) {
                    switch phase {
                    case .recording, .contactLost:
                        Text("\(secondsLeft)")
                            .font(NoopHTMLFont.outfit200(NoopType.display))
                            .foregroundStyle(NoopHTMLColor.ink)
                            .monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                            .animation(NoopMotion.swap, value: secondsLeft)
                        Text(lost ? String(localized: "Hold the clasp") : String(localized: "seconds"))
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(lost ? NoopHTMLColor.amber : NoopHTMLColor.faint)
                    case .saving, .stopping:
                        ProgressView().controlSize(.large).tint(NoopHTMLColor.ink)
                        Text("Finishing")
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.faint)
                    default:
                        NoopEcgClaspIllustration(active: true).frame(width: 150, height: 110)
                        Text(phase == .preparing ? String(localized: "Getting the strap ready") : String(localized: "Touch the clasp"))
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                    }
                }
            }
            .frame(width: 250, height: 250)
            .padding(.top, NoopSpace.s)
            .accessibilityElement(children: .combine)
            .accessibilityValue(Text("\(recorder.progress) percent"))

            HStack(spacing: NoopSpace.s) {
                stat(symbol: "heart.fill", value: recorder.liveHeartRate.map { "\($0)" } ?? "—", unit: "bpm")
                stat(symbol: "hand.point.up.left.fill",
                     value: recorder.interruptions == 0 ? String(localized: "Steady") : "\(recorder.interruptions) of \(EcgRecorder.maxInterruptions)",
                     unit: recorder.interruptions == 0 ? "" : String(localized: "breaks"))
            }

            NoopEcgLiveStrip(samples: recorder.liveSamples)
                .frame(height: 120)

            Text(lost ? String(localized: "Contact broke. Put the same finger back on the clasp and the count picks up again.")
                      : String(localized: "Breathe normally and keep still. Talking or moving shows up in the trace."))
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.faint)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)

            NoopActionButton(title: "Stop", variant: .secondary, size: .medium) {
                Task { await recorder.cancel(); dismiss() }
            }
        }
        .transition(.opacity)
    }

    private func stat(symbol: String, value: String, unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(NoopEcgResult.accent)
            Text(value)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .monospacedDigit()
                .contentTransition(.numericText())
            if !unit.isEmpty {
                Text(unit)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.faint)
            }
        }
        .padding(.horizontal, NoopSpace.m)
        .frame(height: 40)
        .background(NoopHTMLColor.card, in: Capsule())
    }

    // MARK: After

    @ViewBuilder private var result: some View {
        if let saved {
            NoopEcgReadingContent(reading: saved, showsHeader: true)
                .transition(.opacity)
            NoopActionButton(title: "Done") { dismiss() }
        } else {
            ProgressView().tint(NoopHTMLColor.ink).padding(.top, 120)
        }
    }

    private func outcome(symbol: String, tint: Color, title: String, lines: [String], retry: Bool = false) -> some View {
        VStack(spacing: NoopSpace.l) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 76, height: 76)
                .background(tint.opacity(0.14), in: Circle())
                .padding(.top, NoopSpace.xxl)
            Text(title)
                .font(NoopHTMLFont.sheetTitle)
                .foregroundStyle(NoopHTMLColor.ink)
                .multilineTextAlignment(.center)
            VStack(spacing: NoopSpace.s) {
                ForEach(lines, id: \.self) { line in
                    Text(line)
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(spacing: NoopSpace.s) {
                NoopActionButton(title: "Try again", enabled: recorder.canRecord) {
                    Task {
                        if retry { await recorder.retry() } else { recorder.dismiss(); await recorder.start() }
                    }
                }
                NoopActionButton(title: "Close", variant: .plain, size: .medium) { dismiss() }
            }
            .padding(.top, NoopSpace.s)
        }
        .frame(maxWidth: .infinity)
        .transition(.opacity)
    }
}

/// The band and its clasp, with the clasp glowing while the strap waits for a finger.
struct NoopEcgClaspIllustration: View {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NoopAnimatedTimeline(paused: !active) { context in
            Canvas { ctx, size in
                let t = context.date.timeIntervalSinceReferenceDate
                let w = size.width, h = size.height
                let band = CGRect(x: w * 0.08, y: h * 0.4, width: w * 0.84, height: h * 0.2)
                ctx.fill(Path(roundedRect: band, cornerRadius: band.height / 2), with: .color(Color.white.opacity(0.07)))
                ctx.stroke(Path(roundedRect: band, cornerRadius: band.height / 2), with: .color(Color.white.opacity(0.12)), lineWidth: 1)
                let pod = CGRect(x: w * 0.34, y: h * 0.3, width: w * 0.3, height: h * 0.4)
                ctx.fill(Path(roundedRect: pod, cornerRadius: 10), with: .color(NoopHTMLColor.card))
                ctx.stroke(Path(roundedRect: pod, cornerRadius: 10), with: .color(Color.white.opacity(0.16)), lineWidth: 1)
                // The clasp, at the band's right end, ringed in the heart's colour.
                let clasp = CGPoint(x: band.maxX - band.height / 2, y: band.midY)
                let pulse = active && !reduceMotion ? (sin(t * 2.4) + 1) / 2 : 0.4
                for k in 0..<3 {
                    let r = band.height * (0.6 + Double(k) * 0.45 + pulse * 0.25)
                    ctx.stroke(Path(ellipseIn: CGRect(x: clasp.x - r, y: clasp.y - r, width: 2 * r, height: 2 * r)),
                               with: .color(NoopEcgResult.accent.opacity((0.5 - Double(k) * 0.15) * (active ? 1 : 0.6))),
                               lineWidth: 1.5)
                }
                let core = band.height * 0.42
                ctx.fill(Path(ellipseIn: CGRect(x: clasp.x - core, y: clasp.y - core, width: 2 * core, height: 2 * core)),
                         with: .color(NoopEcgResult.accent))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The last few seconds of the live stream on ECG paper.
struct NoopEcgLiveStrip: View {
    let samples: [Int16]

    var body: some View {
        Canvas { ctx, size in
            NoopEcgPaper.draw(ctx, size, seconds: Double(EcgRecorder.liveSeconds))
            let perStrip = EcgRecorder.liveSeconds * EcgReading.sampleRateHz
            NoopEcgStrips.drawTrace(ctx, size, samples.suffix(perStrip).map { Optional($0) }, perStrip: perStrip,
                                    tint: NoopHTMLColor.ink)
        }
        .clipShape(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        .accessibilityLabel(Text("Live ECG trace"))
    }
}

// MARK: - One reading

struct NoopEcgReadingView: View {
    let reading: EcgReading
    var onChange: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            NoopEcgReadingContent(reading: reading, showsHeader: false, onDelete: { onChange(); dismiss() })
                .padding(.horizontal, NoopSpace.gutter)
                .padding(.bottom, NoopSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .noopSheetHeader {
            NoopSheetHeader(title: NoopEcgResult.title(reading.category),
                            subtitle: reading.start.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())) {
                dismiss()
            } trailing: {
                NoopEcgShareButton(reading: reading)
            }
        }
        .background(NoopHTMLColor.canvas)
    }

    static func subtitle(_ reading: EcgReading) -> String {
        var parts = [reading.start.formatted(.dateTime.day().month(.abbreviated).year().hour().minute())]
        if let hr = reading.averageHr { parts.append("\(hr) bpm") }
        return parts.joined(separator: " · ")
    }
}

/// A reading's trace, Aura's measurements, the Apple Watch comparison and the notes. Used by the reading
/// sheet and by the recording sheet's result.
struct NoopEcgReadingContent: View {
    let reading: EcgReading
    let showsHeader: Bool
    var onDelete: (() -> Void)? = nil

    @Environment(Repository.self) private var repo
    @AppStorage(NoopEcgResult.timingsKey) private var timingsOn = false
    @State private var trace: [[Int16]]?
    @State private var measured: EcgMeasurements?
    @State private var confirmDelete = false
    /// Said under the button: the reading sheets draw no toast.
    @State private var deleteFailed = false
    @State private var showingMethod = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.l) {
            if showsHeader { header }
            strapResult
            traceCard
            if let measured {
                facts(measured)
                if measured.rrMs.count >= 4 { rhythm(measured) }
                if timingsOn { timings(measured) }
            }
            NoopEcgWatchCompare(reading: reading, trace: trace)
            method
            NoopEcgDisclaimer()
            if onDelete != nil {
                NoopActionButton(title: "Delete this reading", variant: .destructive, size: .medium) {
                    confirmDelete = true
                }
                .confirmationDialog(String(localized: "Delete this ECG reading?"), isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button(String(localized: "Delete"), role: .destructive) {
                        Task {
                            guard let store = await repo.storeHandle() else { deleteFailed = true; return }
                            do {
                                try await store.deleteEcgReading(id: reading.id)
                                onDelete?()
                            } catch { deleteFailed = true }
                        }
                    }
                } message: { Text("It cannot be brought back.") }
                if deleteFailed {
                    Text("The reading could not be deleted. Try again.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopPageInk(NoopHTMLColor.red))
                }
            }
        }
        .animation(NoopMotion.enter, value: measured == nil)
        .task {
            let segments = (try? await repo.storeHandle()?.ecgTrace(readingId: reading.id)) ?? []
            trace = segments
            measured = await Task.detached(priority: .userInitiated) { EcgMeasure.measure(segments: segments) }.value
        }
        .sheet(isPresented: $showingMethod) {
            NoopEcgMethodSheet()
                .presentationDetents([.large])
                .presentationBackground(NoopHTMLColor.canvas)
                .noopSheetPane()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(NoopEcgResult.title(reading.category))
                .font(NoopHTMLFont.outfit(NoopType.title2, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(reading.start.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.faint)
        }
        .padding(.top, NoopSpace.s)
    }

    private var strapResult: some View {
        let tint = NoopEcgResult.tint(reading.category)
        return HStack(spacing: 8) {
            Circle().fill(tint).frame(width: 8, height: 8).shadow(color: tint.opacity(0.6), radius: 4)
            Text(reading.status == "inconclusive" ? String(localized: "Your strap's result, after a second try")
                                                  : String(localized: "Your strap's result"))
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.copy)
            Spacer(minLength: 0)
            Text(reading.wrist == "right" ? String(localized: "Right wrist") : String(localized: "Left wrist"))
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.faint)
        }
    }

    @ViewBuilder private var traceCard: some View {
        if let trace {
            if trace.isEmpty {
                Text("This reading's trace did not come across.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.faint)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                NoopEcgStrips(segments: trace, beats: measured)
            }
        } else {
            RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                .fill(NoopHTMLColor.card)
                .frame(height: 3 * NoopEcgStrips.stripHeight + 2 * NoopEcgStrips.stripGap + 32)
        }
    }

    private func facts(_ m: EcgMeasurements) -> some View {
        let seconds = reading.sampleCount / EcgReading.sampleRateHz
        let even = m.rrNormal.filter { $0 }.count
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            NoopEcgFact(value: m.heartRate.map { "\(Int($0.rounded()))" } ?? (reading.averageHr.map(String.init) ?? "—"),
                        unit: "bpm", title: String(localized: "Heart rate"),
                        note: String(localized: "from \(m.beatIndices.count) beats"), tint: NoopEcgResult.accent)
            NoopEcgFact(value: m.rmssdMs.map { "\(Int($0.rounded()))" } ?? "—", unit: "ms",
                        title: String(localized: "HRV"),
                        note: m.rmssdMs == nil ? String(localized: "too uneven to measure") : String(localized: "beat to beat, RMSSD"),
                        tint: NoopHTMLColor.green)
            NoopEcgFact(value: "\(m.irregularBeats)", unit: "",
                        title: m.irregularBeats == 1 ? String(localized: "Uneven gap") : String(localized: "Uneven gaps"),
                        note: String(localized: "\(even) of \(m.rrMs.count) even"),
                        tint: m.irregularBeats > 0 ? NoopHTMLColor.warm : NoopHTMLColor.faint)
            NoopEcgFact(value: "\(seconds)", unit: "s", title: String(localized: "Length"),
                        note: reading.averageHr.map { String(localized: "strap's average \($0) bpm") } ?? "",
                        tint: NoopHTMLColor.faint)
        }
    }

    private func rhythm(_ m: EcgMeasurements) -> some View {
        let points = m.rrMs.indices.map { (i: $0, rr: m.rrMs[$0], even: m.rrNormal[$0]) }
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text("Beat to beat")
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                .textCase(String.noopHasCaps ? .uppercase : nil).noopCapsTracking(0.8)
                .foregroundStyle(NoopHTMLColor.faint)
            Chart {
                ForEach(points, id: \.i) { p in
                    LineMark(x: .value("Beat", p.i), y: .value("Gap", p.rr))
                        .foregroundStyle(NoopHTMLColor.inkSoft.opacity(0.35))
                        .interpolationMethod(.monotone)
                }
                ForEach(points, id: \.i) { p in
                    PointMark(x: .value("Beat", p.i), y: .value("Gap", p.rr))
                        .foregroundStyle(p.even ? NoopHTMLColor.green : NoopHTMLColor.warm)
                        .symbolSize(p.even ? 22 : 46)
                }
            }
            .chartXAxis(.hidden)
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.05))
                    AxisValueLabel { if let ms = v.as(Double.self) { Text("\(Int(ms)) ms") } }
                        .foregroundStyle(NoopHTMLColor.faint)
                }
            }
            .frame(height: 130)
            .noopChartVoice(String(localized: "Beat to beat")) {
                var voice = NoopChartVoice(title: String(localized: "Beat to beat"),
                                           points: points.map { (x: Double($0.i), y: Double($0.rr)) },
                                           value: { String(localized: "\(Int($0.rounded())) ms") },
                                           place: { String(localized: "Beat \(Int($0.rounded()) + 1)") })
                voice.axis = String(localized: "Beat")
                voice.saysLatest = false
                voice.saysTrend = false
                voice.notes = [String(localized: "\(m.irregularBeats) uneven gaps")]
                return voice
            }
            Text("Each dot is the gap between two beats. Amber ones are more than a fifth off their neighbours, and are left out of HRV.")
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(NoopSpace.cardPadding)
        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func timings(_ m: EcgMeasurements) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            HStack {
                Text("Beat shape")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                    .textCase(String.noopHasCaps ? .uppercase : nil).noopCapsTracking(0.8)
                    .foregroundStyle(NoopHTMLColor.faint)
                Spacer()
                Text("Labs").lineLimit(1).minimumScaleFactor(0.8)
                    .font(NoopHTMLFont.sans(11, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.warm)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(NoopHTMLColor.warm.opacity(0.14), in: Capsule())
            }
            if let beat = m.medianBeat {
                NoopEcgMedianBeat(beat: beat, intervals: m.intervals)
                    .frame(height: 150)
                Text("Your average beat, from \(beat.beatsAveraged) beats that match it.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.faint)
            }
            timingRow("QRS", m.intervals?.qrsMs, EcgAccuracy.qrsMedianErrorMs, String(localized: "the main spike's width"))
            Text("The ± is the median distance from a cardiologist's mark on public ECGs. PR and QT stay out: at 100 samples a second from one wrist lead they ran about 43 ms off, too far to tell a normal value from a worrying one.")
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(NoopSpace.cardPadding)
        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func timingRow(_ name: String, _ value: Double?, _ error: Double, _ meaning: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text(meaning)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: NoopSpace.s)
            Text(value.map { "\(Int($0.rounded())) ms" } ?? String(localized: "not found"))
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(value == nil ? NoopHTMLColor.faint : NoopHTMLColor.ink)
                .monospacedDigit()
            Text("±\(Int(error))")
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.faint)
                .monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private var method: some View {
        Button { showingMethod = true } label: {
            HStack(spacing: NoopSpace.s) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Checked on \(EcgAccuracy.beatsChecked.formatted()) labelled beats")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("Finds \(String(format: "%.1f", locale: AppLanguage.activeLocale, EcgAccuracy.beatSensitivity * 100)) % of them · How Aura measures")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.faint)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.faint)
            }
            .padding(NoopSpace.cardPadding)
            .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        }
        .buttonStyle(NoopPlainHitStyle())
    }
}

struct NoopEcgFact: View {
    let value: String
    let unit: String
    let title: String
    let note: String
    let tint: Color

    var body: some View {
        let lit = tint != NoopHTMLColor.faint
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(lit ? tint : NoopHTMLColor.copy)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(NoopHTMLFont.outfit200(NoopType.title1))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit()
                if !unit.isEmpty {
                    Text(unit)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.faint)
                }
            }
            Text(note)
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.faint)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .background(lit ? tint.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct NoopEcgDisclaimer: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "stethoscope")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.copy)
                .frame(width: 20)
            Text("The result is what your strap reported. It is not a diagnosis, and Aura reads no rhythm of its own. If you feel unwell, or a reading says atrial fibrillation, talk to a doctor.")
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopHTMLColor.card.opacity(0.6), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }
}

// MARK: - How Aura measures

struct NoopEcgMethodSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                paragraph(String(localized: "Your strap decides the result. Aura measures the rest from the trace itself, with the steps ECG software has used for decades: it removes drift, finds each beat by its steep rise, and times the gaps between beats."))
                VStack(spacing: 0) {
                    row(String(localized: "Beats found"), String(format: "%.1f %%", locale: AppLanguage.activeLocale, EcgAccuracy.beatSensitivity * 100))
                    row(String(localized: "Beats found that were real"), String(format: "%.1f %%", locale: AppLanguage.activeLocale, EcgAccuracy.beatPositivePredictivity * 100))
                    row(String(localized: "Heart rate, typical error"), String(format: "%.2f bpm", locale: AppLanguage.activeLocale, EcgAccuracy.heartRateMedianErrorBpm))
                    row(String(localized: "HRV, typical error"), String(format: "%.1f ms", locale: AppLanguage.activeLocale, EcgAccuracy.rmssdMedianErrorMs))
                    row(String(localized: "QRS width, typical error"), "\(Int(EcgAccuracy.qrsMedianErrorMs)) ms", last: true)
                }
                .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                paragraph(String(localized: "Checked on \(EcgAccuracy.beatsChecked.formatted()) beats in the MIT-BIH Arrhythmia Database and \(EcgAccuracy.qtDatabaseRecords) recordings in the QT Database, every beat and boundary marked by cardiologists. Each recording was first made to look like your strap's: 100 samples a second, the strap's filter, 30 second readings."))
                paragraph(String(localized: "HRV is left out when more than a fifth of the gaps are uneven: then it says more about the uneven beats than about your nervous system. PR and QT are not shown: at this sample rate they ran about 43 ms off a cardiologist's mark."))
                NoopEcgDisclaimer()
            }
            .padding(.horizontal, NoopSpace.gutter)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .noopSheetHeader { NoopSheetHeader(title: "How Aura measures") { dismiss() } }
        .background(NoopHTMLColor.canvas)
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(NoopHTMLFont.sans(NoopType.footnote))
            .foregroundStyle(NoopHTMLColor.copy)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ title: String, _ value: String, last: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                Spacer()
                Text(value).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
            }
            .padding(.horizontal, NoopSpace.m).padding(.vertical, 12)
            if !last { Divider().overlay(NoopHTMLColor.border).padding(.leading, NoopSpace.m) }
        }
    }
}

// MARK: - Apple Watch

struct NoopEcgWatchCompare: View {
    let reading: EcgReading
    let trace: [[Int16]]?

    private enum Load: Equatable { case idle, loading, none, loaded }
    @State private var load: Load = .idle
    @State private var watch: AppleWatchEcg?
    @State private var strap: EcgMeasurements?
    @State private var theirs: EcgMeasurements?

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            Button { if load == .idle || load == .none { Task { await compare() } } } label: { header }
                .buttonStyle(NoopPlainHitStyle())
                .disabled(load == .loading || load == .loaded)
            if load == .loaded, let watch, let theirs {
                NoopEcgStrips(segments: [Array(watch.samples100Hz.prefix(1000)).map { Int16(clamping: Int($0.rounded())) }],
                              beats: nil, stripCount: 1, tint: NoopHTMLColor.blue)
                    .transition(.opacity)
                table(watch: watch, theirs: theirs)
            }
        }
        .padding(NoopSpace.cardPadding)
        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .animation(NoopMotion.enter, value: load)
    }

    private var header: some View {
            HStack(spacing: NoopSpace.s) {
                Image(systemName: "applewatch")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.blue)
                    .frame(width: 40, height: 40)
                    .background(NoopHTMLColor.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Compare with Apple Watch")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(caption)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if load == .loading {
                    ProgressView().controlSize(.small).tint(NoopHTMLColor.ink)
                } else if load == .idle || load == .none {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.faint)
                }
            }
            .contentShape(Rectangle())
    }

    private var caption: String {
        switch load {
        case .idle: String(localized: "Your nearest Watch ECG beside this one")
        case .loading: String(localized: "Reading Apple Health")
        case .none: String(localized: "No Apple Watch ECG within a week of this reading, or Health access is off.")
        case .loaded: watch.map { String(localized: "Watch reading of \($0.start.formatted(.dateTime.day().month(.abbreviated).hour().minute())), first 10 seconds") } ?? ""
        }
    }

    private func compare() async {
        load = .loading
        guard await AppleWatchEcg.requestAccess(), let w = await AppleWatchEcg.nearest(to: reading.start) else {
            load = .none
            return
        }
        let mine = trace ?? []
        let watchSamples = w.samples100Hz
        let (a, b) = await Task.detached(priority: .userInitiated) {
            (EcgMeasure.measure(segments: mine), EcgMeasure.measure(segments: [watchSamples], compensateHighPassHz: nil))
        }.value
        watch = w
        strap = a
        theirs = b
        load = .loaded
    }

    private func table(watch: AppleWatchEcg, theirs: EcgMeasurements) -> some View {
        let rows: [(String, String, String)] = [
            (String(localized: "Result"), NoopEcgResult.title(reading.category), watch.appleResult),
            (String(localized: "Heart rate"), strap?.heartRate.map { "\(Int($0.rounded())) bpm" } ?? "—",
             theirs.heartRate.map { "\(Int($0.rounded())) bpm" } ?? "—"),
            (String(localized: "HRV"), strap?.rmssdMs.map { "\(Int($0.rounded())) ms" } ?? "—",
             theirs.rmssdMs.map { "\(Int($0.rounded())) ms" } ?? "—"),
            ("QRS", strap?.intervals?.qrsMs.map { "\(Int($0.rounded())) ms" } ?? "—",
             theirs.intervals?.qrsMs.map { "\(Int($0.rounded())) ms" } ?? "—"),
        ]
        return Grid(alignment: .leading, horizontalSpacing: NoopSpace.s, verticalSpacing: 10) {
            GridRow {
                Text(verbatim: "")
                Text("Strap").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopEcgResult.accent)
                Text("Watch").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.blue)
            }
            ForEach(rows, id: \.0) { row in
                GridRow {
                    Text(row.0).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.faint)
                    Text(row.1).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Text(row.2).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                }
                .monospacedDigit()
            }
        }
    }
}

// MARK: - The trace

enum NoopEcgPaper {
    /// Microvolts shown above and below the middle of a strip.
    static let halfRangeMicrovolts: CGFloat = 1_500

    /// ECG paper: a fine square every 0.04 s and 0.1 mV, a bold one every 0.2 s and 0.5 mV.
    static func draw(_ context: GraphicsContext, _ size: CGSize, seconds: Double, ink: Color = NoopHTMLColor.blush,
                     background: Double = 0.05, fine: Double = 0.07, bold: Double = 0.18,
                     halfRange: CGFloat = halfRangeMicrovolts) {
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ink.opacity(background)))
        let perSecond = size.width / seconds
        let perMicrovolt = size.height / (2 * halfRange)
        func lines(every step: CGFloat, vertical: Bool, opacity: Double, width: CGFloat) {
            guard step > 0 else { return }
            var path = Path()
            var at: CGFloat = 0
            let limit = vertical ? size.width : size.height
            while at <= limit + 0.5 {
                if vertical { path.move(to: CGPoint(x: at, y: 0)); path.addLine(to: CGPoint(x: at, y: size.height)) }
                else { path.move(to: CGPoint(x: 0, y: at)); path.addLine(to: CGPoint(x: size.width, y: at)) }
                at += step
            }
            context.stroke(path, with: .color(ink.opacity(opacity)), lineWidth: width)
        }
        lines(every: perSecond * 0.04, vertical: true, opacity: fine, width: 0.5)
        lines(every: perMicrovolt * 100, vertical: false, opacity: fine, width: 0.5)
        lines(every: perSecond * 0.2, vertical: true, opacity: bold, width: 0.75)
        lines(every: perMicrovolt * 500, vertical: false, opacity: bold, width: 0.75)
    }
}

/// The trace as a printout: 10 seconds a strip on ECG paper. A gap where packets went missing is left
/// open for one second. With measurements, each beat gets a dot above it, amber when its gap was uneven.
struct NoopEcgStrips: View {
    let segments: [[Int16]]
    let beats: EcgMeasurements?
    var stripCount: Int? = nil
    var tint: Color = NoopHTMLColor.ink

    static let secondsPerStrip = 10
    static let stripHeight: CGFloat = 118
    static let stripGap: CGFloat = 10

    var body: some View {
        let perStrip = Self.secondsPerStrip * EcgReading.sampleRateHz
        let (timeline, beatAt) = layout()
        let half = Self.halfRange(timeline)
        let strips = stripCount ?? max(1, Int(ceil(Double(timeline.count) / Double(perStrip))))
        VStack(spacing: Self.stripGap) {
            ForEach(0..<strips, id: \.self) { strip in
                let lo = min(timeline.count, strip * perStrip), hi = min(timeline.count, (strip + 1) * perStrip)
                let slice = Array(timeline[lo..<hi])
                let marks = beatAt.filter { $0.key >= lo && $0.key < hi }.map { ($0.key - lo, $0.value) }
                Canvas { context, size in
                    NoopEcgPaper.draw(context, size, seconds: Double(Self.secondsPerStrip), halfRange: half)
                    Self.drawTrace(context, size, slice, perStrip: perStrip, tint: tint, halfRange: half)
                    for (i, even) in marks {
                        let x = CGFloat(i) * size.width / CGFloat(perStrip)
                        context.fill(Path(ellipseIn: CGRect(x: x - 2, y: 6, width: 4, height: 4)),
                                     with: .color(even ? NoopEcgResult.accent.opacity(0.8) : NoopHTMLColor.warm))
                    }
                }
                .frame(height: Self.stripHeight)
                .clipShape(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    Text("\(strip * Self.secondsPerStrip) s")
                        .font(NoopHTMLFont.sans(11))
                        .foregroundStyle(NoopHTMLColor.faint)
                        .monospacedDigit()
                        .padding(6)
                }
            }
        }
        .padding(stripCount == 1 ? 0 : 16)
        .background(stripCount == 1 ? Color.clear : NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(Text("ECG trace, \(timeline.count / EcgReading.sampleRateHz) seconds"))
    }

    /// The samples on one timeline with nil in each gap, and each beat's place on it (true when its gap
    /// from the beat before was even).
    private func layout() -> ([Int16?], [Int: Bool]) {
        var timeline: [Int16?] = []
        var map: [Int: Bool] = [:]
        var joined = 0
        var beatIndex = 0
        var segmentsWithBeats = 0
        let indices = beats?.beatIndices ?? []
        for (s, segment) in segments.enumerated() {
            if s > 0 { timeline += Array(repeating: nil, count: EcgReading.sampleRateHz) }
            let start = timeline.count
            timeline += segment.map { Optional($0) }
            var first = true
            while beatIndex < indices.count, indices[beatIndex] < joined + segment.count {
                // RR intervals never span a gap, so each segment's first beat closes none.
                if first { segmentsWithBeats += 1 }
                let rrIndex = beatIndex - segmentsWithBeats
                map[start + indices[beatIndex] - joined] = first ? true : (beats?.rrNormal[safe: rrIndex] ?? true)
                first = false
                beatIndex += 1
            }
            joined += segment.count
        }
        return (timeline, map)
    }

    /// The half-height a reading needs so its tallest beats fit: at least the paper's 1.5 mV, more when the
    /// 99.5th percentile of the trace runs past it. One value per reading, so every strip shares a scale.
    static func halfRange(_ samples: [Int16?]) -> CGFloat {
        let present = samples.compactMap { $0 }.map { Double($0) }.sorted()
        guard let median = present[safe: present.count / 2] else { return NoopEcgPaper.halfRangeMicrovolts }
        let spread = present.map { abs($0 - median) }.sorted()
        let p = spread[safe: Int(Double(spread.count - 1) * 0.995)] ?? 0
        return max(NoopEcgPaper.halfRangeMicrovolts, CGFloat(p) * 1.15)
    }

    static func drawTrace(_ context: GraphicsContext, _ size: CGSize, _ samples: [Int16?], perStrip: Int, tint: Color,
                          halfRange: CGFloat = NoopEcgPaper.halfRangeMicrovolts) {
        // Centre on the strip's own median, so wander does not push the trace off the paper.
        let present = samples.compactMap { $0 }.sorted()
        let centre = CGFloat(present[safe: present.count / 2] ?? 0)
        let dx = size.width / CGFloat(perStrip)
        let mid = size.height / 2
        let perMicrovolt = size.height / (2 * halfRange)
        var path = Path()
        var pen = false
        for (i, sample) in samples.enumerated() {
            guard let sample else { pen = false; continue }
            let y = min(size.height, max(0, mid - (CGFloat(sample) - centre) * perMicrovolt))
            let point = CGPoint(x: CGFloat(i) * dx, y: y)
            if pen { path.addLine(to: point) } else { path.move(to: point); pen = true }
        }
        context.stroke(path, with: .color(tint), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
    }
}

/// The averaged beat with its timing spans under it.
struct NoopEcgMedianBeat: View {
    let beat: EcgMeasurements.MedianBeat
    let intervals: EcgMeasurements.Intervals?

    var body: some View {
        Canvas { ctx, size in
            let n = beat.samples.count
            guard n > 1 else { return }
            NoopEcgPaper.draw(ctx, size, seconds: Double(n) / EcgMeasure.sampleRate)
            let lo = beat.samples.min() ?? 0, hi = beat.samples.max() ?? 1
            let pad = (hi - lo) * 0.25
            func x(_ i: Double) -> CGFloat { CGFloat(i / Double(n - 1)) * size.width }
            func y(_ v: Double) -> CGFloat { size.height - CGFloat((v - lo + pad) / (hi - lo + 2 * pad)) * size.height }
            var path = Path()
            for (i, v) in beat.samples.enumerated() {
                let p = CGPoint(x: x(Double(i)), y: y(v))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            ctx.stroke(path, with: .color(NoopHTMLColor.ink), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            guard let iv = intervals, let qrs = iv.qrsMs else { return }
            // The QRS onset is not kept; it is placed a little before R by its width, which is where it sits.
            let fs = EcgMeasure.sampleRate
            let qOn = Double(beat.rIndex) - qrs / 1000 * fs * 0.45
            let spans: [(Double, Double, Color, String)] = [(qOn, qOn + qrs / 1000 * fs, NoopEcgResult.accent, "QRS")]
            for (k, span) in spans.enumerated() {
                let yy = size.height - 10 - CGFloat(k) * 12
                var line = Path()
                line.move(to: CGPoint(x: x(span.0), y: yy))
                line.addLine(to: CGPoint(x: x(span.1), y: yy))
                ctx.stroke(line, with: .color(span.2), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                ctx.draw(Text(verbatim: span.3).font(NoopHTMLFont.sans(10, weight: .semibold)).foregroundStyle(span.2),
                         at: CGPoint(x: x(span.1) + 4, y: yy), anchor: .leading)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        .accessibilityLabel(Text("Average beat with its timing marks"))
    }
}

// MARK: - All readings

struct NoopEcgAllReadings: View {
    let readings: [EcgReading]
    var onChange: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(Repository.self) private var repo
    @State private var open: EcgReading?
    @State private var hrv: [String: Double] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                if readings.count >= 2 { trend }
                ForEach(months, id: \.0) { month, items in
                    VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
                        Text(month)
                            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                            .textCase(String.noopHasCaps ? .uppercase : nil).noopCapsTracking(0.8)
                            .foregroundStyle(NoopHTMLColor.faint)
                        NoopEcgList(readings: items) { open = $0 }
                    }
                }
            }
            .padding(.horizontal, NoopSpace.gutter)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .noopSheetHeader {
            NoopSheetHeader(title: "ECG readings", subtitle: String(localized: "\(readings.count) readings")) { dismiss() }
        }
        .background(NoopHTMLColor.canvas)
        .sheet(item: $open) { reading in
            NoopEcgReadingView(reading: reading) { onChange(); dismiss() }
                .presentationDetents([.large])
                .presentationBackground(NoopHTMLColor.canvas)
                .noopSheetPane()
        }
        .task { await loadHrv() }
    }

    private var months: [(String, [EcgReading])] {
        var out: [(String, [EcgReading])] = []
        for r in readings {
            let key = r.start.formatted(.dateTime.month(.wide).year())
            if let i = out.firstIndex(where: { $0.0 == key }) { out[i].1.append(r) } else { out.append((key, [r])) }
        }
        return out
    }

    private var trend: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: NoopSpace.m) {
                legend(NoopEcgResult.accent, String(localized: "Heart rate"))
                legend(NoopHTMLColor.green, String(localized: "HRV"))
            }
            Chart {
                ForEach(readings) { r in
                    if let hr = r.averageHr {
                        PointMark(x: .value("Date", r.start), y: .value("Value", hr))
                            .foregroundStyle(NoopEcgResult.accent)
                            .symbolSize(40)
                    }
                }
                ForEach(readings) { r in
                    if let v = hrv[r.id] {
                        PointMark(x: .value("Date", r.start), y: .value("Value", v))
                            .foregroundStyle(NoopHTMLColor.green)
                            .symbol(.diamond)
                            .symbolSize(36)
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.05))
                    AxisValueLabel().foregroundStyle(NoopHTMLColor.faint)
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated)).foregroundStyle(NoopHTMLColor.faint)
                }
            }
            .frame(height: 150)
            // Two measures on one axis: each is an element with its own audio graph.
            .accessibilityElement(children: .ignore)
            .accessibilityChildren {
                HStack(spacing: 0) {
                    spoken(String(localized: "Heart rate"), readings.compactMap { r in r.averageHr.map { (r.start, Double($0)) } }) {
                        String(localized: "\(Int($0.rounded())) bpm")
                    }
                    spoken(String(localized: "HRV"), readings.compactMap { r in hrv[r.id].map { (r.start, $0) } }) {
                        String(localized: "\(Int($0.rounded())) ms")
                    }
                }
            }
            Text("Heart rate in bpm and HRV in ms, one mark each per reading.")
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.faint)
        }
        .padding(NoopSpace.cardPadding)
        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func spoken(_ title: String, _ points: [(date: Date, value: Double)], _ value: @escaping (Double) -> String) -> some View {
        Rectangle().noopChartVoice(title) { NoopChartVoice(title: title, dated: points, value: value) }
    }

    private func legend(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
        }
    }

    private func loadHrv() async {
        guard let store = await repo.storeHandle() else { return }
        for r in readings.prefix(60) {
            guard let segments = try? await store.ecgTrace(readingId: r.id) else { continue }
            let m = await Task.detached(priority: .utility) { EcgMeasure.measure(segments: segments) }.value
            if let v = m.rmssdMs { hrv[r.id] = v }
        }
    }
}

// MARK: - PDF for a doctor

/// Shares a reading as a one-page PDF on real ECG paper scale: 25 mm a second, 10 mm a millivolt.
struct NoopEcgShareButton: View {
    let reading: EcgReading
    @Environment(Repository.self) private var repo
    @State private var url: URL?

    var body: some View {
        Group {
            if let url {
                ShareLink(item: url) {
                    NoopIconDiscShape(size: .medium) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: NoopControlSize.medium.icon, weight: .semibold))
                    }
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel(Text("Share as PDF"))
            } else {
                Color.clear.frame(width: NoopCloseButton.side, height: NoopCloseButton.side)
            }
        }
        .task {
            let segments = (try? await repo.storeHandle()?.ecgTrace(readingId: reading.id)) ?? []
            let m = await Task.detached { EcgMeasure.measure(segments: segments) }.value
            url = NoopEcgPDF.write(reading: reading, segments: segments, measured: m)
        }
    }
}

enum NoopEcgPDF {
    /// A4 landscape, in points.
    static let page = CGSize(width: 842, height: 595)
    static let mmToPt: CGFloat = 72 / 25.4

    @MainActor
    static func write(reading: EcgReading, segments: [[Int16]], measured: EcgMeasurements) -> URL? {
        let name = "ECG \(reading.start.formatted(.iso8601.year().month().day())).pdf"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let renderer = ImageRenderer(content: NoopEcgPrintPage(reading: reading, segments: segments, measured: measured))
        var box = CGRect(origin: .zero, size: page)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return nil }
        renderer.render { _, draw in
            ctx.beginPDFPage(nil)
            draw(ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }
}

/// The printed page: white paper, the full trace at 25 mm/s and 10 mm/mV, the facts, the note.
private struct NoopEcgPrintPage: View {
    let reading: EcgReading
    let segments: [[Int16]]
    let measured: EcgMeasurements

    private let ink = Color(white: 0.1)
    private let grid = Color(red: 0.86, green: 0.36, blue: 0.36)

    var body: some View {
        let mm = NoopEcgPDF.mmToPt
        let stripWidth = 250 * mm          // 10 s at 25 mm/s
        let stripHeight = 30 * mm          // 3 mV at 10 mm/mV
        let timeline = Self.timeline(segments)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ECG, one lead, wrist to finger").font(.system(size: 15, weight: .semibold))
                    Text(reading.start.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute()))
                        .font(.system(size: 10))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Strap result: \(NoopEcgResult.title(reading.category))").font(.system(size: 11, weight: .semibold))
                    Text(facts).font(.system(size: 10))
                }
            }
            .foregroundStyle(ink)
            ForEach(0..<3, id: \.self) { strip in
                Canvas { ctx, size in
                    NoopEcgPaper.draw(ctx, size, seconds: 10, ink: grid, background: 0, fine: 0.25, bold: 0.6)
                    let lo = min(timeline.count, strip * 1000), hi = min(timeline.count, lo + 1000)
                    NoopEcgStrips.drawTrace(ctx, size, Array(timeline[lo..<hi]), perStrip: 1000, tint: ink)
                }
                .frame(width: stripWidth, height: stripHeight)
                .overlay(alignment: .bottomLeading) {
                    Text("\(strip * 10) s").font(.system(size: 7)).foregroundStyle(ink.opacity(0.6)).padding(2)
                }
            }
            Text("25 mm/s, 10 mm/mV. 100 samples a second as the WHOOP MG recorded them, between the wrist and a finger of the other hand on the clasp. Aura's drawing adds no filter.")
                .font(.system(size: 7.5)).foregroundStyle(ink.opacity(0.7))
            Text("The result is the strap's own. It is not a diagnosis, and Aura reads no rhythm of its own. Heart rate, HRV and the beat count are measured by Aura from this trace.")
                .font(.system(size: 7.5)).foregroundStyle(ink.opacity(0.7))
        }
        .padding(.horizontal, (NoopEcgPDF.page.width - stripWidth) / 2)
        .padding(.vertical, 24)
        .frame(width: NoopEcgPDF.page.width, height: NoopEcgPDF.page.height, alignment: .topLeading)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private var facts: String {
        var parts: [String] = []
        if let hr = measured.heartRate { parts.append("Heart rate \(Int(hr.rounded())) bpm") }
        if let v = measured.rmssdMs { parts.append("HRV (RMSSD) \(Int(v.rounded())) ms") }
        parts.append("\(measured.beatIndices.count) beats, \(measured.irregularBeats) uneven gaps")
        parts.append(reading.wrist == "right" ? "right wrist" : "left wrist")
        return parts.joined(separator: " · ")
    }

    static func timeline(_ segments: [[Int16]]) -> [Int16?] {
        var t: [Int16?] = []
        for (i, s) in segments.enumerated() {
            if i > 0 { t += Array(repeating: nil, count: EcgReading.sampleRateHz) }
            t += s.map { Optional($0) }
        }
        return t
    }
}
#endif
