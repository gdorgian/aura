import Foundation
import SwiftUI
import UIKit
import UserNotifications
import PhotosUI
import AVFoundation
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: Apple Health

/// The switch that saves food, drinks and caffeine to Apple Health (`HealthIntakeOutbox`). Turning it on asks
/// Health for those kinds; when iOS allows none of them it stays off and says where to allow it.
private struct NoopIntakeHealthRow: View {
    @Environment(HealthKitBridge.self) private var health
    @AppStorage(HealthIntakeOutbox.onKey) private var on = false
    @State private var asking = false
    @State private var refused = false
    /// The switch is on, but iOS has not asked about every kind (caffeine, for someone connected before it).
    @State private var needsAsking = false

    var body: some View {
        VStack(spacing: 0) {
            NoopDiscRow(symbol: "fork.knife", tint: NoopHTMLColor.aqua, title: "Food and drinks",
                        detail: refused ? "iOS didn't allow it. Turn Aura on in Settings \u{203A} Health \u{203A} Data Access & Devices."
                            : "Saves the food, water and caffeine you log to Apple Health, from now on. Earlier logs go in when you edit them.",
                        detailColor: refused ? NoopHTMLColor.warm : NoopHTMLColor.copy) {
                NoopSwitch(isOn: on, label: "Food and drinks") {
                    guard !asking else { return }
                    NoopHaptics.play(.tick)
                    refused = false
                    if on { HealthIntakeOutbox.turnOff() } else { ask() }
                }
            }
            if on, needsAsking {
                NoopDiscDivider()
                NoopDiscRow(symbol: "cup.and.saucer.fill", tint: NoopHTMLColor.aqua, title: "One more permission",
                            detail: "Apple Health hasn't been asked about everything yet, such as caffeine. Until you allow it, that stays out.") {
                    NoopCapsuleAction(title: "Allow", tint: NoopHTMLColor.aqua) {
                        guard !asking else { return }
                        NoopHaptics.play(.tick)
                        ask()
                    }
                }
            }
        }
        .task(id: on) { needsAsking = await health.intakeNeedsAsking() }
    }

    private func ask() {
        asking = true
        Task {
            refused = await !health.turnOnIntake()
            needsAsking = await health.intakeNeedsAsking()
            asking = false
        }
    }
}

/// The switch that writes the night's heartbeats, and on iOS 27 its RMSSD, to Apple Health (`turnOnBeats`).
private struct NoopBeatsHealthRow: View {
    @Environment(HealthKitBridge.self) private var health
    @AppStorage(HealthKitBridge.beatsOnKey) private var on = false
    @State private var asking = false
    @State private var refused = false

    var body: some View {
        NoopDiscRow(symbol: "waveform.path.ecg", tint: NoopHTMLColor.blue, title: "Every heartbeat of the night",
                    detail: refused ? "iOS didn't allow it. Turn Aura on in Settings \u{203A} Health \u{203A} Data Access & Devices."
                        : "Lets other apps work out their own HRV from your heartbeats. Sends the last three nights, then each new one.",
                    detailColor: refused ? NoopHTMLColor.warm : NoopHTMLColor.copy) {
            NoopSwitch(isOn: on, label: "Every heartbeat of the night") {
                guard !asking else { return }
                NoopHaptics.play(.tick)
                refused = false
                guard !on else { on = false; return }
                asking = true
                Task {
                    refused = await !health.turnOnBeats()
                    asking = false
                }
            }
        }
    }
}

extension NoopAct5Screens {
    @ViewBuilder var appleHealthScreen: some View {
        liveAppleHealthScreen
    }

    /// Apple Health's colour, as its row on Your data.
    static var healthTone: Color { Color(hex: 0xFF375F) }

    /// Apple Health's switch and state, and the one button that syncs or (on a free-account install) opens the
    /// Shortcuts path, on a wash of Health's colour (the data pages' look). Moved from Your
    /// strap (11 Nov 2026) so Apple Health has one home.
    var appleHealthControls: some View {
        let report = health.lastWritebackReport
        let wroteKinds = report?.entries.filter { $0.count > 0 }.count ?? 0
        let relative = RelativeDateTimeFormatter()
        let authorized = health.auth == .authorized
        // A free Apple ID sideload can never reach Apple Health, so the button that would only fail becomes the
        // path that works: the same place, the same shape, Shortcuts instead.
        let viaShortcuts = health.auth == .entitlementMissing
        let tone = Self.healthTone
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    NoopSectionLabel("Apple Health", color: tone.opacity(0.9))
                    Text(authorized ? "Connected" : viaShortcuts ? "Through Shortcuts" : "Not connected")
                        .font(NoopHTMLFont.outfit(NoopType.title1, weight: .light))
                        .tracking(-0.6)
                        .foregroundStyle(NoopHTMLColor.ink)
                        // Two lines before it is cut: Georgian lost its "not" and read "connected" (Duo review 18 Dec).
                        .lineLimit(2).minimumScaleFactor(0.7)
                        .fixedSize(horizontal: false, vertical: true)
                    // Off, the big line already says it; the state line would only repeat it.
                    if authorized || viaShortcuts || connectingHealth || health.isBusy {
                        Text((connectingHealth || health.isBusy ? "working\u{2026}" : healthStateLine(report: report, wroteKinds: wroteKinds, relative: relative)).noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if authorized {
                    // Only iOS can turn it off, so this is a state, not a switch that springs back.
                    Button {
                        NoopHaptics.play(.tick)
                        healthNote = "Apple Health stays on. To stop it, turn Aura off in Settings › Health › Data Access & Devices."
                    } label: {
                        Label("On", systemImage: "checkmark")
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(tone)
                            .noopHitTarget()
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityLabel("Apple Health is on")
                    .accessibilityHint("Says how to turn it off")
                } else {
                    NoopHTMLToggle(isOn: false, color: tone) { connectHealth() }
                        .accessibilityLabel("Apple Health")
                }
            }
            NoopActionButton(title: viaShortcuts ? "Send to Apple Health with Shortcuts"
                                    : !authorized ? "Turn on Apple Health" : "Sync Apple Health now",
                             systemImage: viaShortcuts ? "square.2.layers.3d" : authorized ? "arrow.triangle.2.circlepath" : "heart.fill") {
                if viaShortcuts {
                    NoopHaptics.play(.tick)
                    navigation.push(.shortcutExport)
                    return
                }
                guard !health.isBusy, !connectingHealth else { return }
                guard authorized else { connectHealth(); return }
                NoopHaptics.play(.tick)
                Task {
                    let synced = await health.sync()
                    NoopHaptics.play(synced ? .syncDone : .cancel)
                    healthNoteWarns = !synced
                    healthNote = synced ? "Synced with Apple Health just now."
                        : health.lastError ?? String(localized: "Apple Health didn't sync. Try again in a moment.")
                }
            }
            .noopPageAccent(NoopAccent(fill: tone, ink: Color(hex: 0x2A0710)))
            .accessibilityHint(viaShortcuts ? "Opens the Shortcuts export, the way this install sends data to Apple Health" : "")
            .padding(.top, 18)
            if let healthNote {
                Text(healthNote.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(authorized && !healthNoteWarns ? NoopHTMLColor.green : NoopHTMLColor.warm)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                    .transition(.opacity)
            }
        }
        .modifier(NoopToneCard(tone: tone, strength: authorized ? 0.2 : 0.12, radius: 24))
        // The note under the button fades in and the rows below make room.
        .noopAnimation(NoopMotion.reveal, value: healthNote)
    }

    /// What crosses to Health, each kind in its colour.
    private var healthKinds: some View {
        let kinds: [(String, String, Color)] = [
            ("Sleep", "moon.fill", NoopHTMLColor.night), ("Workouts", "figure.run", NoopHTMLColor.green),
            ("Heart rate", "heart.fill", NoopHTMLColor.red), ("HRV", "waveform.path.ecg", NoopHTMLColor.blue),
            ("Respiration", "lungs.fill", NoopHTMLColor.aqua), ("Body temp", "thermometer.medium", NoopHTMLColor.warm),
        ]
        return VStack(alignment: .leading, spacing: 9) {
            NoopSectionLabel("What goes to Health").padding(.horizontal, 2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(kinds, id: \.0) { kind in
                    VStack(spacing: 8) {
                        Image(systemName: kind.1)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(kind.2)
                            .frame(width: 36, height: 36)
                            .background(kind.2.opacity(0.16), in: Circle())
                        Text(kind.0.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.inkSoft)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(NoopThemeFill()))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                    .accessibilityElement(children: .combine)
                }
            }
            Text("Aura writes its numbers to Health. It reads back the last 30 days of heart rate, HRV, oxygen, breathing, temperature, steps, energy, VO₂ max, sleep and workouts, and your weight and body measures. Steps count as you choose in Sources.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk()).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
        }
    }

    /// Ten years of daily totals from Apple Health, on request. Normal syncs read only the last 30 days;
    /// this is for long-range questions to Svea. The bridge runs it as its `importingHistory` job.
    var healthHistoryImportRow: some View {
        let progress: Double? = { if case .importingHistory(let p) = health.job { return p }; return nil }()
        let detail: String = {
            if let progress { return String(localized: "Importing… \(Int((progress * 100).rounded()))%") }
            if let last = health.lastFullHistoryImport {
                return String(localized: "Imported \(RelativeDateTimeFormatter().localizedString(for: last, relativeTo: Date())). Tap to import again.")
            }
            return String(localized: "Up to ten years of daily totals, so the AI companion can answer questions about long stretches. Takes a few minutes.")
        }()
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                guard progress == nil, !health.isBusy else { return }
                NoopHaptics.play(.tick)
                health.startFullHistoryImport()
            } label: {
                NoopDiscRow(symbol: "clock.arrow.circlepath", tint: Self.healthTone, title: "Import 10 years", detail: detail) {
                    if progress != nil {
                        NoopCapsuleAction(title: "Cancel", tint: NoopHTMLColor.inkSoft) {
                            NoopHaptics.play(.cancel)
                            health.cancelFullHistoryImport()
                        }
                    } else {
                        NoopChevron()
                    }
                }
            }
            .buttonStyle(NoopHTMLPressStyle())
            .disabled(progress == nil && health.isBusy)
            if let progress {
                ProgressView(value: progress).tint(Self.healthTone).padding(.bottom, 12)
            }
        }
        .noopAnimation(NoopMotion.quick, value: progress)
        .sensoryFeedback(.success, trigger: health.lastFullHistoryImport)
    }

    /// Apple Health over the bridge's own last write-back: one row per group it wrote, the count it
    /// wrote and whether iOS let every kind in the group through. The HTML's per-kind lifetime totals,
    /// the step-source chart and the "Health holds these" list have no source in the bridge.
    var liveAppleHealthScreen: some View {
        let report = health.lastWritebackReport
        let refused = report?.entries.filter { $0.authorizedTypes < $0.totalTypes } ?? []
        return NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 22) {
                act5BackHeader("Your data") { navigation.back(or: .settingsData) }
                    .padding(.bottom, -8)
                // A split window (the iPhone Duo open): Settings' pages before the fold, this page after it.
                settingsSidebar()
            } content: {
                appleHealthControls
                healthKinds
                if health.auth == .authorized {
                    NoopDiscCard {
                        NoopIntakeHealthRow()
                        NoopDiscDivider()
                        NoopBeatsHealthRow()
                    }
                    Text("Use another health app too? Let each kind of data into Apple Health from one app only, or it can count twice there. For food and drinks, turn the switch above on only if you log them in Aura. For sleep, heart rate and workouts, put the app you trust most first: Health \u{203A} the kind of data \u{203A} Data Sources & Access \u{203A} Edit.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 2)
                }

                if let report, !report.entries.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            NoopSectionLabel("Every kind, and what happened to it")
                            Spacer()
                            Text(refused.isEmpty ? String(localized: "all crossing") : String(localized: "\(refused.count) needs you"))
                                .font(NoopHTMLFont.sans(NoopType.eyebrow))
                                .foregroundStyle(NoopQuietInk())
                        }
                        .padding(.horizontal, 2)
                        dividedCard {
                            ForEach(Array(report.entries.enumerated()), id: \.offset) { index, entry in
                                let blocked = entry.authorizedTypes < entry.totalTypes
                                appleKindRow(AppleKind(title: entry.id,
                                                       value: blocked ? String(localized: "refused") : entry.count.formatted(),
                                                       copy: "", state: blocked ? -1 : entry.count > 0 ? 1 : 0),
                                             openHealth: true)
                                if index < report.entries.count - 1 { Divider().overlay(NoopHTMLColor.border) }
                            }
                        }
                        Text("iOS never tells an app that a read was refused \u{2014} a denied kind and a kind with no data look identical from in here. That is why this page counts what was written rather than claiming everything worked.")
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopQuietInk())
                            .lineSpacing(4)
                            .padding(.horizontal, 2)
                    }
                }

                VStack(alignment: .leading, spacing: 9) {
                    NoopSectionLabel("Bring it in").padding(.horizontal, 2)
                    NoopDiscCard {
                        if health.auth == .authorized {
                            healthHistoryImportRow
                            NoopDiscDivider()
                        }
                        Button { navigation.enter(.importHistory, from: .settingsData) } label: {
                            NoopDiscRow(symbol: "square.and.arrow.down.fill", tint: NoopHTMLColor.green, title: "Bring history in",
                                        detail: "the one-time import \u{2014} a Health export, or any of the other eleven formats") {
                                NoopChevron()
                            }
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("An imported score never becomes your score")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.blueLight)
                    Text("Another app\u{2019}s readiness or sleep score is kept under its own name and is never shown as Recovery, Strain or Rest. Aura recomputes its own from the raw pulse, variability and sleep it can see.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(Color(hex: 0xB7C3C9))
                        .lineSpacing(3)
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 14)
                .background(NoopHTMLColor.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).stroke(NoopHTMLColor.blue.opacity(0.20), lineWidth: 0.5))
                .padding(.bottom, 22)
            }
        }
        .task {
            // The report lives for the session; the page is where someone looks for it, so write once.
            guard health.auth == .authorized, health.lastWritebackReport == nil, !health.isBusy else { return }
            _ = await health.sync()
        }
    }

    struct AppleKind {
        let title: String
        let value: String
        let copy: String
        let state: Int
    }

    func appleKindRow(_ item: AppleKind, openHealth: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Circle()
                .fill(item.state < 0 ? NoopHTMLColor.warm : item.state == 0 ? Color.white.opacity(0.16) : Self.green)
                .frame(width: 6, height: 6)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(item.title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                    Spacer(minLength: 8)
                    Text(item.value.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(item.state < 0 ? NoopHTMLColor.warm : Color(hex: 0x8B958F))
                        .monospacedDigit()
                }
                if !item.copy.isEmpty {
                Text(item.copy.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(item.state < 0 ? Color(hex: 0xC8934B) : Color(hex: 0x7F8A85))
                    .lineSpacing(3)
                }
                if item.state < 0 {
                    Button {
                        if openHealth, let url = URL(string: "x-apple-health://") {
                            UIApplication.shared.open(url)
                        } else {
                            healthAccessFixed = true
                        }
                    } label: {
                        Text("Open Health → Aura")
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.warm)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(NoopHTMLColor.warm.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(NoopHTMLColor.warm.opacity(0.34), lineWidth: 0.5))
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .padding(.top, 4)
                }
            }
        }
        .padding(.vertical, 13)
    }

}
