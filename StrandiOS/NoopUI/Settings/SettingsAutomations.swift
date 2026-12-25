import Foundation
import SwiftUI
import UIKit
import UserNotifications
import PhotosUI
import AVFoundation
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: Automations

extension NoopAct5Screens {
    var automationsScreen: some View {
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 12) {
                act5BackHeader("Settings") { navigation.back(or: .settings) }
                // A split window (the iPhone Duo open): Settings' pages before the fold, this page after it.
                settingsSidebar()
            } content: {

                automationGroup("The strap as a button", note: "the phone may stay locked") {
                    settingsLine("Double tap", symbol: NoopSettingsGlyph.tap.rawValue, tint: Color(hex: 0x0A84FF), value: doubleTapValue) { navigation.push(.doubleTap) }
                }

                automationGroup("Quietly, in the background", note: "each one costs a buzz you did not ask for") {
                    toggleRow("Move reminder", detail: "When the strap shows you have sat for this long, it buzzes and a notice offers +10, which logs a set without opening Aura. Quiet while you sleep, in a workout and when you have just moved. The strap is read about every 15 minutes, so it can come that much later.")
                    if inactivityOn { moveReminderOptions }
                    Divider().overlay(NoopHTMLColor.border)
                    toggleRow("Stress check-ins", detail: "A passive haptic when stress holds high for twenty minutes. Off by default, because most people find it lands at the worst moment.")
                    Divider().overlay(NoopHTMLColor.border)
                    toggleRow("Illness early warning", detail: "Watches four signals against your own 28-day normal and says what it ruled out first. It shows as a quiet card and never takes over the screen.")
                }

                .onChange(of: inactivityOn) { _, on in
                    if on { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
                }

                automationGroup("A ceiling, and a nudge", note: "") {
                    VStack(alignment: .leading, spacing: 0) {
                        toggleRow("Buzz if I go over", detail: "One buzz when you cross it, then nothing until you have been under for a full minute.")
                        if isEnabled("Buzz if I go over") {
                            Divider().overlay(NoopHTMLColor.border)
                            VStack(alignment: .leading, spacing: 11) {
                                automationBareSegment(["Profile zone", "Fixed bpm"], selection: shownCeilingMode) { setCeilingMode($0) }
                                if shownCeilingMode == "Profile zone" {
                                    automationBareSegment(["Zone 3", "Zone 4", "Zone 5"], selection: shownCeilingZone) { setCeilingZone($0) }
                                } else {
                                    HStack(spacing: 18) {
                                        Spacer()
                                        automationStepButton(plus: false) { setCeilingBPM(shownCeilingBPM - 2) }
                                        Text("\(shownCeilingBPM) bpm")
                                            .font(NoopHTMLFont.outfit(NoopType.title2, weight: .light))
                                            .tracking(-0.9)
                                            .monospacedDigit()
                                            .frame(minWidth: 104)
                                        automationStepButton(plus: true) { setCeilingBPM(shownCeilingBPM + 2) }
                                        Spacer()
                                    }
                                }
                                if let armsAt = resolvedCeilingBPMShown {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("ARMS AT \(armsAt) BPM")
                                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                                        .noopCapsTracking(1)
                                        .foregroundStyle(Self.blushLight)
                                    Text(shownCeilingMode == "Profile zone"
                                         ? String(localized: "\(shownCeilingZone) starts at \(armsAt) bpm on your record. It arms with that number, and it moves if your maximum does.")
                                         : String(localized: "It arms with exactly this number, whatever your zones do later."))
                                        .font(NoopHTMLFont.sans(NoopType.caption))
                                        .foregroundStyle(Color(hex: 0xC9BEC0))
                                        .lineSpacing(3)
                                }
                                .padding(.horizontal, 13)
                                .padding(.vertical, 11)
                                .background(Self.blush.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Self.blush.opacity(0.20), lineWidth: 0.5))
                                }
                            }
                            .padding(.vertical, 13)
                        }
                    }
                }

                Text("These need Aura running in the background.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .lineSpacing(4)
                    .padding(.horizontal, 2)
                    .padding(.bottom, 20)
            }
        }
    }

    /// How long a sit, and the hours it may speak in.
    private var moveReminderOptions: some View {
        VStack(spacing: 11) {
            automationBareSegment(["45 min", "60 min"], selection: inactivityMinutes < 60 ? "45 min" : "60 min") {
                inactivityMinutes = $0 == "45 min" ? 45 : 60
            }
            moveReminderHour("From", minutes: inactivityFrom) { inactivityFrom = min(max($0, 0), inactivityUntil - 60) }
            moveReminderHour("Until", minutes: inactivityUntil) { inactivityUntil = max(min($0, 1439), inactivityFrom + 60) }
        }
        .padding(.vertical, 13)
    }

    private func moveReminderHour(_ title: String, minutes: Int, set: @escaping (Int) -> Void) -> some View {
        let time = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
        return HStack(spacing: 14) {
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
            Spacer()
            // 23:59 is the end of the day: one step back from it is 23:30.
            automationStepButton(plus: false) { set((minutes - 1) / 30 * 30) }.accessibilityLabel("Earlier".noopLocalized)
            Text(time, format: .dateTime.hour().minute())
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink).frame(minWidth: 76)
            automationStepButton(plus: true) { set((minutes / 30 + 1) * 30) }.accessibilityLabel("Later".noopLocalized)
        }
    }

    // Production reads and writes the ceiling `AppModel` arms from; the prototype keeps its own state.
    var shownCeilingMode: String {
        return behavior.hrCeilingThresholdMode == .bpm ? "Fixed bpm" : "Profile zone"
    }
    func setCeilingMode(_ value: String) {
        behavior.hrCeilingThresholdMode = value == "Fixed bpm" ? .bpm : .zone
    }
    /// The zone it arms at is the one above the highest allowed zone.
    var shownCeilingZone: String {
        return String(localized: "Zone \(min(max(behavior.hrCeilingAllowedZone, 1), 4) + 1)")
    }
    func setCeilingZone(_ value: String) {
        behavior.hrCeilingAllowedZone = (Int(value.dropFirst(5)) ?? 5) - 1
    }
    var shownCeilingBPM: Int { behavior.hrCeilingBPM}
    func setCeilingBPM(_ value: Int) {
        let clamped = min(200, max(120, value))
        behavior.hrCeilingBPM = clamped
    }
    /// Where it arms: the lower edge of the chosen zone on the wearer's own zones (nil until those are
    /// the wearer's), or the fixed number.
    var resolvedCeilingBPMShown: Int? {
        if behavior.hrCeilingThresholdMode == .bpm { return behavior.hrCeilingBPM }
        guard profileConfirmed || profile.hrMaxOverride > 0 || profile.hasCustomHRZones else { return nil }
        let zones = profile.hrZoneSet.zones
        let index = min(max(behavior.hrCeilingAllowedZone, 1), 4)
        return zones.indices.contains(index) ? Int(zones[index].lower.rounded()) : nil
    }

    func automationGroup<Content: View>(_ title: String, note: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                NoopSectionLabel(title)
                Spacer(minLength: 8)
                if !note.isEmpty {
                    Text(note.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow))
                        .foregroundStyle(NoopQuietInk())
                        .multilineTextAlignment(.trailing)
                }
            }
            .padding(.horizontal, 2)
            dividedCard { content() }
        }
    }

    func automationBareSegment(_ choices: [String], selection: String, action: @escaping (String) -> Void) -> some View {
        HStack(spacing: 4) {
            ForEach(choices, id: \.self) { choice in
                Button { action(choice) } label: {
                    Text(choice.noopLocalized).lineLimit(1).minimumScaleFactor(0.8)
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: choice == selection ? .semibold : .regular))
                        .foregroundStyle(choice == selection ? .white : NoopSettingsColor.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 34)
                        .background(choice == selection ? NoopSettingsColor.selected : .clear, in: Capsule())
                }
                .buttonStyle(NoopPlainHitStyle())
                .accessibilityAddTraits(choice == selection ? .isSelected : [])
            }
        }
        .padding(3)
        .background(NoopSettingsColor.track, in: Capsule())
    }

    func automationStepButton(plus: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Capsule().fill(NoopHTMLColor.inkSoft).frame(width: 11, height: 1.6)
                if plus { Capsule().fill(NoopHTMLColor.inkSoft).frame(width: 1.6, height: 11) }
            }
            .frame(width: 32, height: 32).noopHitTarget()
            .background(Color.white.opacity(0.06), in: Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.10), lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}
