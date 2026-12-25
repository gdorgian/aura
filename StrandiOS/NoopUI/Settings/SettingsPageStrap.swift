import Foundation
import SwiftUI
import UIKit
import UserNotifications
import PhotosUI
import AVFoundation
import StrandAnalytics
import StrandDesign
import WhoopStore

extension NoopAct5Screens {
    func strapSections(tint: Color) -> [NoopSettingsSection] {
        // Strap: the strap in its blue, battery in green, capture in indigo.
        // The strap log moved to About › Developer tools with the other bug-report files (12 Dec 2026).
        let power = Color(hex: 0x34C759), capture = Color(hex: 0x8E9BFF)
        return [
            NoopSettingsSection(items: (strapCountsSteps ? [
                linkItem(tint, "strap-steps", "Steps and placement", "where you wear the strap, and how its steps are corrected",
                         symbol: NoopSettingsGlyph.shoe.rawValue,
                         keywords: "steps calibration counter high low wrist bicep arm torso waist leg worn recount") { navigation.push(.settingsStrapSteps) },
            ] : []) + [
                linkItem(tint, "strap-device", "Strap controls", "connection, battery, sync and buzz to find", symbol: NoopSettingsPage.strap.symbol,
                         keywords: "your strap connection battery sensors sync now buzz find firmware disconnect details") { navigation.push(.strap) },
                linkItem(tint, "strap-manage", "Manage straps", "pair, switch or forget a strap", symbol: NoopSettingsGlyph.swap.rawValue,
                         keywords: "pair switch forget rename band devices") { navigation.enter(.devices, from: .strap) },
                linkItem(tint, "strap-automations", "Automations", "what the strap does on its own, and what a tap on it does", symbol: NoopSettingsGlyph.automation.rawValue,
                         keywords: "double tap move reminder stress check-ins illness zone buzz") { navigation.push(.automations) },
                toggleItem(tint, "strap-island", "Live heart rate in the Dynamic Island", "All day, on the Lock Screen too. iOS stops it after about 8 hours, and opening Aura starts it again. A workout has its own switch under Fitness, and a timer always shows its banner. With Aura closed, a WHOOP 4.0 uses more of its battery for it, so it rests at night and when the strap is low.",
                           keywords: "live activity lock screen bpm", symbol: NoopSettingsGlyph.heart.rawValue),
                NoopSettingsItem(id: "strap-island-style", title: "Banner style", detail: "Pulse, Ring or Minimal",
                                 keywords: "live activity lock screen dynamic island banner look style ring minimal pulse") {
                    AnyView(NoopLiveStylePicker())
                },
                toggleItem(tint, "strap-sync-activity", "Sync on the Lock Screen", "A long sync shows its progress on the Lock Screen and in the Dynamic Island, then goes.",
                           keywords: "live activity sync progress history", symbol: NoopSettingsGlyph.sync.rawValue),
                toggleItem(tint, "strap-sync-awake", "Keep the screen on while syncing", "While Aura is open, the iPhone stays awake until the strap has sent its history, so a long sync is not cut off. It uses more of the phone’s battery.",
                           keywords: "awake auto-lock sleep long sync history screen", symbol: NoopSettingsGlyph.sun.rawValue)
            ]),
            // iOS gives no list of the wearer's Shortcuts, so each is named, as under Double tap.
            NoopSettingsSection(title: "Shortcuts", note: "Type a Shortcut’s name exactly as in the Shortcuts app. It runs only while Aura is open on your screen: iOS does not let an app start one from the background.", items: [
                wristShortcutItem("strap-shortcut-off", "When the strap comes off", symbol: NoopSettingsGlyph.strapOff.rawValue, name: \.wristOffShortcut),
                wristShortcutItem("strap-shortcut-on", "When it goes back on", symbol: NoopSettingsGlyph.strapOn.rawValue, name: \.wristOnShortcut)
            ]),
            NoopSettingsSection(title: "Alerts", items: [
                alertsLinkItem("strap-alerts", "Strap alerts", titles: ["Battery alerts", "Recharge tonight", "Off-wrist reminder", "Sync reminder"], focus: "alerts-battery")
            ]),
            NoopSettingsSection(title: "Battery", items: [
                toggleItem(power, "strap-power-saving", "Power saving", "Syncs every 45 minutes instead of 15 once the strap is low and discharging. Never while charging.",
                           keywords: "battery low sync 45 minutes", symbol: NoopSettingsGlyph.leaf.rawValue),
                segmentItem(power, "strap-power-at", "Power saving at", "the strap battery that starts it", choices: ["10%", "20%", "30%"],
                            keywords: "battery threshold percent", symbol: NoopSettingsGlyph.batteryLow.rawValue),
                labItem(power, "strap-hourly", "Hourly sync at any charge", "Syncs once an hour whatever the battery, not only when low. Nothing is lost: the strap keeps its history until it is read.",
                        gate: "Follows Power saving — with it off, this does nothing.",
                        keywords: "battery sync hourly cadence low refresh", symbol: NoopSettingsGlyph.clock.rawValue),
                toggleItem(power, "strap-pause-hrv", "Pause the HRV stream when low", "Releases the always-on stream too. Costs overnight variability detail on that night only.",
                           keywords: "battery hrv stream", symbol: NoopSettingsGlyph.pause.rawValue)
            ]),
            NoopSettingsSection(title: "Capture", items: [
                labItem(capture, "strap-continuous-hrv", "Continuous HRV capture", "Holds the dense beat-to-beat stream armed so overnight variability has more to work with. Costs roughly a day of battery.",
                        keywords: "hrv beat-to-beat stream variability", symbol: NoopSettingsGlyph.pulse.rawValue),
                labItem(capture, "strap-hrv-overnight", "Overnight only", "Arms that stream inside quiet hours instead of around the clock. Most of the benefit, a fraction of the cost.",
                        gate: "Follows Continuous HRV capture — with the switch above off, this does nothing.",
                        keywords: "hrv night stream", symbol: NoopSettingsGlyph.sleep.rawValue),
                labItem(capture, "strap-broadcast", "Broadcast heart rate", "Makes the strap advertise its pulse as a standard sensor, so a bike computer or a gym machine can read it.",
                        badge: "writes to strap", keywords: "bluetooth sensor bike gym machine ant", symbol: NoopSettingsGlyph.broadcast.rawValue)
            ])
        ]
    }

    private func wristShortcutItem(_ id: String, _ title: String, symbol: String,
                                   name: ReferenceWritableKeyPath<BehaviorStore, String>) -> NoopSettingsItem {
        NoopSettingsItem(id: id, title: title, detail: "the Shortcut to run, by name",
                         keywords: "shortcut wrist strap off on focus pause media automation", hasIcon: true) {
            AnyView(NoopShortcutNameRow(title: title, symbol: symbol, saved: Bindable(behavior)[dynamicMember: name]))
        }
    }
}

/// A Shortcut named by the wearer; empty runs nothing. The name is saved when typing ends, not at every letter.
private struct NoopShortcutNameRow: View {
    let title: String
    let symbol: String
    @Binding var saved: String
    @State private var draft = ""
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: NoopSettingsRow.spacing) {
            NoopSettingsTile(symbol: symbol, tint: Color(hex: 0xBF5AF2))
            VStack(alignment: .leading, spacing: 1) {
                NoopRowTitle(text: title)
                TextField("Shortcut name", text: $draft)
                    .font(.system(size: 15))
                    .foregroundStyle(.white)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($typing)
                    .frame(minHeight: 32)
                    .accessibilityLabel(Text(title.noopLocalized))
            }
        }
        .padding(.vertical, NoopSettingsRow.verticalPadding)
        .frame(minHeight: NoopSettingsRow.minHeight)
        .contentShape(Rectangle())
        .onTapGesture { typing = true }
        .onAppear { draft = saved }
        .onChange(of: typing) { _, now in if !now { save() } }
        .onDisappear { save() }
    }

    private func save() {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if name != saved { saved = name }
    }
}
