#if os(iOS)
import SwiftUI
import UIKit
import StrandAnalytics
import WhoopStore

/// The visual grammar follows instrument/raw and instrument/capture. Prototype sample rows are
/// confined to `--demo-seed`; outside that Debug fixture every value comes from persisted IMU data.
struct NoopInstrumentRawScreen: View {
    var navigation: NoopNavigation
    @Environment(AppModel.self) private var model
    @Environment(NoopLiveGlance.self) private var live
    @State private var store = RawDataSessionStore()
    @State private var now = Date()
    @State private var deleteCandidate: RawDataSessionStore.Session?
    @State private var errorMessage: String?
    @State private var exporting = false

    private var sessions: [RawDataSessionStore.Session] {
        return store.sessions
    }

    private var active: RawDataSessionStore.Session? {
        store.active
    }

    private var selected: RawDataSessionStore.Session? {
        if let id = navigation.instrumentRawSessionID {
            return sessions.first { $0.id == id }
        }
        return sessions.first { !$0.active }
    }

    var body: some View {
        Group {
            if navigation.route == .instrumentCapture { captureScreen }
            else { rawScreen }
        }
        .task { restoreActiveCaptureIfPossible() }
        .onChange(of: live.bonded) { _, bonded in
            if bonded { restoreActiveCaptureIfPossible() }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
        .alert("Raw capture", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .confirmationDialog("Delete this capture?", isPresented: Binding(
            get: { deleteCandidate != nil }, set: { if !$0 { deleteCandidate = nil } }
        ), titleVisibility: .visible) {
            Button("Delete capture", role: .destructive) {
                guard let candidate = deleteCandidate else { return }
                deleteCandidate = nil
                if store.removeMetadata(candidate.id) { navigation.back(or: .instrumentRaw) }
                else { errorMessage = "The capture could not be deleted. Its record was kept so you can try again." }
            }
            Button("Cancel", role: .cancel) { deleteCandidate = nil }
        } message: { Text("Its local session record and captured motion data will be deleted permanently.") }
    }

    private var rawScreen: some View {
        // A split window (the iPhone Duo open): cut once, where the two sides come out most even.
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 0) {
                NoopInstrumentBackHeader(label: "All signals") {
                    navigation.back(or: .instrumentIndex)
                }
                Text("Accelerometer and gyroscope at 100 Hz from a connected WHOOP 5/MG, written to this phone. Nothing is uploaded or fed into another Aura screen.")
                    .font(NoopHTMLFont.sans(12.5)).foregroundStyle(NoopHTMLColor.copy)
                    .lineSpacing(4.5).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)

                armCard.padding(.top, NoopSpace.m)
                VStack(alignment: .leading, spacing: 10) {
                    NoopSectionLabel("What it will record")
                    specRow("Channels", "accel · gyro")
                    specRow(String(localized: "spec.rate", defaultValue: "Rate", comment: "Sampling rate of a sensor, e.g. 100 Hz"), "100 Hz")
                    specRow("Written to", "this phone")
                    specRow("Leaves the phone", "only if you export")
                }
                .padding(.horizontal, NoopSpace.cardPadding).padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .noopPageCard(NoopRadius.card)
                .noopCardGap()

                HStack {
                    NoopSectionLabel("Captures on this phone")
                    Spacer()
                    Text("\(sessions.count) files")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                .padding(.horizontal, 4).padding(.top, 18).padding(.bottom, 9)

                if sessions.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No captures yet").font(NoopHTMLFont.sans(13))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text("Arm one above. Nothing is running in the background and nothing starts on its own.")
                            .font(NoopHTMLFont.sans(11.5)).foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(17).frame(maxWidth: .infinity, alignment: .leading)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                } else {
                    VStack(spacing: 0) {
                        ForEach(sessions) { session in
                            Button {
                                navigation.instrumentRawSessionID = session.id
                                navigation.push(.instrumentCapture)
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("cap_\(session.id.suffix(6))")
                                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(NoopHTMLColor.ink)
                                        Text(Self.date(session.startedAtMs))
                                            .font(NoopHTMLFont.sans(11)).foregroundStyle(NoopHTMLColor.copy)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 3) {
                                        Text(Self.duration(session, now: now))
                                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(NoopHTMLColor.ink)
                                        Text(Self.size(stats(for: session).bytes))
                                            .font(NoopHTMLFont.sans(11)).foregroundStyle(NoopHTMLColor.copy)
                                    }
                                    NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                                }
                                .frame(minHeight: 68).contentShape(Rectangle())
                            }
                            .buttonStyle(NoopPlainHitStyle())
                            if session.id != sessions.last?.id {
                                Divider().overlay(NoopHTMLColor.border).frame(height: 0.5)
                            }
                        }
                    }
                    .padding(.horizontal, 15)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                }
                Text("Captures remain on this phone until you delete them. Export opens the iOS share sheet; Aura does not send a capture on its own.")
                    .font(NoopHTMLFont.sans(11.5)).foregroundStyle(NoopHTMLColor.copy)
                    .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2).padding(.top, 13)
            }
        }
    }

    private var armCard: some View {
        let active = self.active
        let stats = active.map { stats(for: $0) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Circle().fill(active == nil ? Color.white.opacity(0.2) : Color(hex: 0xE3574E))
                    .frame(width: 9, height: 9)
                Text(active == nil ? "Not recording" : live.bonded ? "Recording" : "Armed · disconnected")
                    .font(NoopHTMLFont.sans(10, weight: .semibold)).noopCapsTracking(1.4)
                    .textCase(String.noopHasCaps ? .uppercase : nil)
                    .foregroundStyle(active == nil ? NoopHTMLColor.copy : Color(hex: 0xF2B3AE))
            }
            HStack(alignment: .bottom) {
                Text(active.map { Self.duration($0, now: now) } ?? "00:00")
                    .font(.system(size: active == nil ? 26 : 38, weight: .semibold, design: .monospaced))
                    .foregroundStyle(active == nil ? Color(hex: 0x3E4643) : NoopHTMLColor.ink)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Self.size(stats?.bytes ?? 0))
                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(active == nil ? String(localized: "nothing recorded now") : String(localized: "100 Hz · \(stats?.coveredSeconds ?? 0) s covered"))
                        .font(NoopHTMLFont.sans(10.5)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
            Text(active == nil
                 ? "Arming records until you stop it. It does not stop when you leave this screen. A connected WHOOP 5/MG is required."
                 : live.bonded
                    ? "The strap is sending 100 Hz motion data. This uses noticeable battery and continues after you leave this screen until you stop it."
                    : "The strap is disconnected, so no new samples can arrive. The capture remains armed and can resume when the strap reconnects.")
                .font(NoopHTMLFont.sans(11.5)).foregroundStyle(Color(hex: 0xB7C3C9))
                .lineSpacing(3.5).fixedSize(horizontal: false, vertical: true)
            Button {
                if active == nil { start() }
                else { Task { await stop() } }
            } label: {
                Text(active == nil ? "Arm capture" : "Stop recording")
                    .font(NoopHTMLFont.sans(15, weight: .semibold))
                    .foregroundStyle(active == nil ? NoopHTMLColor.ink : Color(hex: 0x1A0705))
                    .frame(maxWidth: .infinity).frame(minHeight: 56)
                    .background(active == nil ? Color.white.opacity(0.07) : Color(hex: 0xE3574E),
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(active == nil ? Color.white.opacity(0.16) : Color.clear, lineWidth: 0.5))
            }
            .buttonStyle(NoopPlainHitStyle())
        }
        .padding(.horizontal, NoopSpace.cardPadding).padding(.top, 16).padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(active == nil ? AnyShapeStyle(NoopThemeFill()) : AnyShapeStyle(Color(hex: 0xE3574E).opacity(0.09)),
                    in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
            .strokeBorder(active == nil ? NoopHTMLColor.border : Color(hex: 0xE3574E).opacity(0.42), lineWidth: 0.5))
    }

    private var captureScreen: some View {
        // A split window (the iPhone Duo open): cut once, where the two sides come out most even.
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 0) {
                NoopInstrumentBackHeader(label: "Raw capture") {
                    navigation.back(or: .instrumentRaw)
                }
                if let selected {
                    Text("cap_\(selected.id.suffix(6))")
                        .font(.system(size: 19, weight: .semibold, design: .monospaced))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(Self.date(selected.startedAtMs))
                        .font(NoopHTMLFont.sans(12.5)).foregroundStyle(NoopHTMLColor.copy)
                        .padding(.top, 5)
                    let stats = stats(for: selected)
                    VStack(spacing: 0) {
                        captureRow("Duration", Self.duration(selected, now: now))
                        captureRow("Channels", "2")
                        captureRow(String(localized: "spec.rate", defaultValue: "Rate", comment: "Sampling rate of a sensor, e.g. 100 Hz"), "100 Hz")
                        captureRow("Samples / channel", "\(stats.coveredSeconds * 100)")
                        captureRow("Covered seconds", "\(stats.coveredSeconds)")
                        captureRow("Size on disk", Self.size(stats.bytes))
                        specRow("Source", "WHOOP 5/MG", minHeight: 46)
                    }
                    .padding(.horizontal, NoopSpace.cardPadding).padding(.vertical, 4)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                    .padding(.top, 16)
                    VStack(alignment: .leading, spacing: 11) {
                        HStack {
                            NoopSectionLabel("Samples per channel")
                            Spacer()
                            Text("100 Hz").font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(NoopHTMLColor.copy)
                        }
                        coverageRow("accel", stats.coveredSeconds * 100)
                        coverageRow("gyro", stats.coveredSeconds * 100)
                        Text("Only complete recorded seconds are counted. An exact gap-by-gap waveform is not available here, so none is invented.")
                            .font(NoopHTMLFont.sans(11)).foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16).background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                    .noopCardGap()
                    Button { Task { await export(selected) } } label: {
                        Text(exporting ? "Preparing export…" : "Export capture")
                            .font(NoopHTMLFont.sans(14, weight: .semibold))
                            .frame(maxWidth: .infinity).frame(minHeight: 52)
                    }
                    .buttonStyle(NoopPlainHitStyle()).disabled(exporting || selected.active)
                    .foregroundStyle(NoopHTMLColor.ink)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(.top, 12)
                    Button { deleteCandidate = selected } label: {
                        Text("Delete this capture").font(NoopHTMLFont.sans(14))
                            .frame(maxWidth: .infinity).frame(minHeight: 52)
                    }
                    .buttonStyle(NoopPlainHitStyle()).disabled(selected.active)
                    .foregroundStyle(NoopHTMLColor.ink)
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5))
                    .padding(.top, 8)
                    Text("Export creates a local ZIP of the recorded stream and opens the share sheet. Where it goes after that is your decision.")
                        .font(NoopHTMLFont.sans(11.5)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 2).padding(.top, 12)
                } else {
                    Text("This capture is no longer on this phone.")
                        .font(NoopHTMLFont.sans(13.5)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
        }
    }

    private func specRow(_ name: String, _ value: String, minHeight: CGFloat = 17) -> some View {
        HStack(spacing: 12) {
            Text(name.noopLocalized).font(NoopHTMLFont.sans(12.5)).foregroundStyle(Color(hex: 0xC6CEC9))
            Spacer(minLength: 0)
            Text(value.noopLocalized).font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(NoopHTMLColor.ink).multilineTextAlignment(.trailing)
        }
        .frame(minHeight: minHeight)
    }

    private func captureRow(_ name: String, _ value: String) -> some View {
        specRow(name, value, minHeight: 46)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.white.opacity(0.06)).frame(height: 0.5)
            }
    }

    private func coverageRow(_ name: String, _ count: Int) -> some View {
        HStack(spacing: 11) {
            Text(name.noopLocalized).font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .frame(width: 52, alignment: .leading)
            Rectangle().fill(NoopHTMLColor.blue.opacity(count == 0 ? 0.15 : 0.55))
                .frame(height: 12).clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        
            Text(count.formatted(.number.grouping(.automatic)))
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
        }
        .foregroundStyle(NoopHTMLColor.ink)
    }

    private func stats(for session: RawDataSessionStore.Session) -> ImuSessionFileStore.Stats {
        let from = Int(session.startedAtMs / 1_000)
        let endMs = session.endedAtMs ?? Int64(now.timeIntervalSince1970 * 1_000)
        return ImuSessionFileStore.shared.stats(session.id, from: from, to: Int(endMs / 1_000))
    }

    private func start() {
        guard live.bonded, model.ble.isWhoop5 else {
            errorMessage = "Connect a WHOOP 5/MG before arming a capture."
            return
        }
        guard let session = store.start(deviceId: model.ble.deviceId) else { return }
        guard model.ble.startGroundTruthRawCapture(sessionId: session.id) else {
            store.stop()
            _ = store.removeMetadata(session.id)
            errorMessage = "The motion stream could not be started. No capture was kept."
            return
        }
    }

    private func restoreActiveCaptureIfPossible() {
        guard let session = store.active, live.bonded, model.ble.isWhoop5 else { return }
        _ = model.ble.startGroundTruthRawCapture(sessionId: session.id)
    }

    private func stop() async {
        await model.ble.stopGroundTruthRawCapture()
        store.stop()
    }

    private func export(_ session: RawDataSessionStore.Session) async {
        guard let endMs = session.endedAtMs else { return }
        exporting = true
        defer { exporting = false }
        let from = Int(session.startedAtMs / 1_000)
        let to = Int(endMs / 1_000)
        let segments = ImuSessionFileStore.shared.exportSegments(session.id, from: from, to: to)
        guard !segments.isEmpty else {
            errorMessage = "There are no complete motion samples to export from this capture."
            return
        }
        var entries = store.exportEntries(for: session, sensorAvailable: true)
        entries += segments.map { FileExport.BundleEntry(name: "imu/\($0.name)", data: $0.data) }
        if await FileExport.exportBundle(entries: entries,
                                         suggestedName: "noop-5mg-raw-\(session.id).zip") == nil {
            errorMessage = "The export file could not be created or shared."
        } else {
            store.markExported(session.id)
        }
    }

    private static func date(_ milliseconds: Int64) -> String {
        Date(timeIntervalSince1970: Double(milliseconds) / 1_000)
            .formatted(date: .abbreviated, time: .shortened)
    }

    private static func duration(_ session: RawDataSessionStore.Session, now: Date) -> String {
        let end = session.endedAtMs ?? Int64(now.timeIntervalSince1970 * 1_000)
        let seconds = max(0, Int((end - session.startedAtMs) / 1_000))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private static func size(_ bytes: Int64) -> String {
        bytes < 1_000_000 ? String(localized: "\(max(0, bytes / 1_000)) kB")
            : String(format: "%.1f MB".noopLocalized, locale: AppLanguage.activeLocale, Double(bytes) / 1_000_000)
    }
}
#endif
