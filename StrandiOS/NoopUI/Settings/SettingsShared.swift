import Foundation
import SwiftUI
import UIKit
import UserNotifications
import PhotosUI
import AVFoundation
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: Shared Act 5 vocabulary

extension NoopAct5Screens {
    static var blush: Color { Color(hex: 0xE08A9B) }
    static var blushLight: Color { Color(hex: 0xF6D3DA) }
    static var blushLabel: Color { Color(hex: 0xC08E98) }
    static var green: Color { Color(hex: 0x2ECC80) }
    static var lavender: Color { Color(hex: 0x8B99D6) }
    static var warm: Color { Color(hex: 0xF2B45C) }

    var imperial: Bool { preferences["Units"] == "Imperial" }

    var monthName: String {
        let names = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        return names[max(0, min(11, birthMonth - 1))]
    }

    /// Every switch and choice reads and writes the app's real setting, and one with no feature behind
    /// it is drawn in the designed "Later" state instead of as a switch.
    func isEnabled(_ key: String) -> Bool {
        liveToggle(key)?.wrappedValue ?? false
    }

    func flip(_ key: String) {
        guard let binding = liveToggle(key) else { return }
        binding.wrappedValue.toggle()
        toggleSideEffect(key)
    }

    /// True in production for a switch with no real setting behind it.
    func isLater(_ key: String) -> Bool { liveToggle(key) == nil }

    func liveToggle(_ key: String) -> Binding<Bool>? {
        switch key {
        case "Reduce motion in Aura": $quietMotionOn
        case "Goals":
            Binding(get: { goalsStore.goalsOn }, set: { on in
                if on { goalsStore.setGoals(true); goalsChanged() } else { turningOff = .goals }
            })
        case "Wear streak":
            Binding(get: { goalsStore.wearStreakOn }, set: { on in
                NoopProgressStore.shared.setWearStreak(on)
                goalsChanged()
                NoopCompanionPublish.publish(trainedToday: false)
                AuraNotices.updateStreakActivity()
                if !on { Task { await StreakAlarm.plan(days: nil, atRisk: false) } }
            })
        case "Streaks":
            Binding(get: { goalsStore.streaksOn }, set: { on in
                if on { goalsStore.setStreaks(true); goalsChanged() } else { turningOff = .streaks }
            })
        case "Hide the tab bar while scrolling": $tabBarHidesOn
        case "Reward sounds": $rewardSoundsOn
        case "Touch sounds": $touchSoundsOn
        case "Food tracking": $foodTrackingOn
        case "Water tracking": $waterTrackingOn
        case "ECG beat shape": $ecgTimingsOn
        case "Shadow checks": $shadowChecksOn
        case "Live heart rate in the Dynamic Island": $liveActivityOn
        case "Sync on the Lock Screen": $syncActivityOn
        case "Keep the screen on while syncing": $syncKeepsScreenOn
        case "Hourly sync at any charge": $hourlySyncOn
        case "Recharge tonight": Bindable(behavior).batteryPredictiveAlerts
        case "Strain target reached": Bindable(behavior).strainTargetNudge
        case "Battery alerts": Bindable(behavior).batteryAlerts
        case "Off-wrist reminder": Bindable(behavior).wearAlerts
        case "Sync reminder": Bindable(behavior).syncReminder
        case "Your night is in": noticeBinding(.morning)
        case "Bedtime nudge": noticeBinding(.bedtime)
        case "Bedtime countdown": Binding(get: { AuraNotices.isOn(.bedtimeActivity) }, set: { on in
            AuraNotices.set(.bedtimeActivity, on)
            NoopBedtimeLiveActivity.shared.refresh()
        })
        case "A new best": noticeBinding(.best)
        case "Session offer": noticeBinding(.sessionOffer)
        case "Weekly read": noticeBinding(.weekly)
        case "Body age on Sunday": noticeBinding(.bodyAgeWeek)
        case "Streak at risk": noticeBinding(.streakRisk)
        case "Monday goals": noticeBinding(.goalsWeek)
        case "Backup reminder": noticeBinding(.backup)
        case "Water reminders": noticeBinding(.water)
        case "Water Live Activity": noticeBinding(.waterActivity)
        case "Tell me when one ends": $activityNoticesOn
        case "Find workouts you didn't start": $autoLogOn
        // Turning it on turns the stack's reminders on too: it is one of them.
        case "Morning stack after waking": Binding(get: { stacks.remind && stacks.afterWake }, set: { on in
            stacks.setAfterWake(on)
            if on && !stacks.remind { stacks.setRemind(true) }
        })
        case "Morning stack missed, 3 h after waking": Binding(get: { stacks.followUp }, set: { stacks.setFollowUp($0) })
        case "Power saving": $powerSavingOn
        // Stored as "pause disabled"; the switch asks the positive question.
        case "Pause the HRV stream when low": Binding(get: { !pauseHrvDisabled }, set: { pauseHrvDisabled = !$0 })
        case "Weather on sessions": $weatherOn
        case "Medals and trophies": $medalsOn
        case "Auto-pause runs": $autoPauseRunOn
        case "Auto-pause rides": $autoPauseRideOn
        case "Voice cues": $voiceCuesOn
        case "Heart rate in voice cues": $voiceCuesHeartRate
        case "Weather sky": skyTheme.wearsSky ? $weatherSkyOn : $themedSkyOn
        case "Keep the screen on in a workout": $keepScreenOn
        case "Workout buzzes": $workoutBuzzesOn
        case "Breathing buzzes": $breathingBuzzesOn
        case "Timer buzzes": $timerBuzzesOn
        case "Lift on the Lock Screen": $liftActivityOn
        case "Workout on the Lock Screen": $workoutActivityOn
        case "Fitness Focus during sessions": $fitnessFocusOn
        case "Quiet hours": $quietHoursOn
        case "Move reminder": $inactivityOn
        case "Stress check-ins": Bindable(behavior).stressCheckIn
        case "Illness early warning": Bindable(behavior).illnessWatch
        case "Buzz if I go over": Bindable(behavior).zoneCoaching
        case "Continuous HRV capture": $continuousHrvOn
        case "Overnight only": $hrvOvernightOnly
        case "SpO₂ strap estimate": $spo2EstimateOn
        case "Exponential strain": $exponentialEffortOn
        case "Strength in Strain": $strengthEffortOn
        case "Body shape in body age": $bodyShapeOn
        case "Record protocol frames": $frameRecorderOn
        default: nil
        }
    }

    /// Everything outside the app's own views that reads goals: notifications and widgets.
    func goalsChanged() {
        Task {
            await goalsStore.refresh(repo: model.repo)
            await AuraNotices.refresh(repo: model.repo)
            await WidgetPanelsPublisher.publish(from: model, force: true)
        }
    }

    /// What turning it off costs, in numbers where there are numbers.
    var goalsOffWarning: String {
        let water = String(localized: "Your water streak ends. If you turn it on again, it starts over from day one.")
        guard turningOff == .goals else { return water }
        let goals = goalsStore.goals.isEmpty ? "" : String(localized: "Your goals are kept but hidden.") + " "
        return goals + (goalsStore.streaksOn ? water + " " : "") + String(localized: "Quests and chests continue on the You page.")
    }

    /// One of Aura's own notifications (`AuraNotices`): the switch saves, asks for permission when turned
    /// on, and re-plans what is pending.
    func noticeBinding(_ kind: AuraNotices.Kind) -> Binding<Bool> {
        Binding(get: { AuraNotices.isOn(kind) }, set: { on in
            AuraNotices.set(kind, on)
            Task { await AuraNotices.refresh(repo: model.repo) }
        })
    }

    /// The same follow-ups the classic Settings screen runs when these change.
    func toggleSideEffect(_ key: String) {
        switch key {
        case "Quiet hours": Task { await NoticeDesk.shared.settle() }
        case "Continuous HRV capture": model.ble.setKeepRealtimeForData(continuousHrvOn)
        case "Overnight only": model.ble.setKeepRealtimeForData(PuffinExperiment.keepRealtimeForDataEnabled)
        case "SpO₂ strap estimate", "Exponential strain", "Strength in Strain": Task { await model.intelligence.analyzeRecent(); await model.repo.refresh() }
        case "Illness early warning": if behavior.illnessWatch { IllnessNotifier.requestAuthorization() }
        // Body age reads it on its next load, which a refresh starts.
        case "Body shape in body age": Task { await model.repo.refresh() }
        // The food widget blanks (or comes back) now, not on the next sync.
        case "Food tracking": Task { await WidgetPanelsPublisher.publish(from: model, force: true) }
        // Water off: the widget blanks, pending water notices and the Lock Screen glass go, the water streak and
        // quest stop reading. On: all of it comes back now, not at the next drink.
        case "Water tracking":
            Task {
                await WidgetPanelsPublisher.publish(from: model, force: true)
                await WaterReminders.plan(repo: model.repo, sex: model.profile.sex)
                await NoopGoalsStore.shared.refreshWater(repo: model.repo)
            }
        case "Power saving", "Hourly sync at any charge": model.applyPowerSaving()
        case "Recharge tonight": if behavior.batteryPredictiveAlerts { BatteryNotifier.requestAuthorization() }
        case "Strain target reached":
            if behavior.strainTargetNudge {
                StrainTargetNotifier.requestAuthorization()
                model.evaluateStrainTarget()
            }
        case "Sync reminder":
            if behavior.syncReminder { SyncReminder.requestAuthorization() }
            model.rearmSyncReminder()
        default: break
        }
    }

    /// The stored choice for a segmented row, or nil when production has nothing behind it.
    func liveChoice(_ title: String) -> Binding<String>? {
        switch title {
        case "Units":
            Binding(get: { UnitSystem(rawValue: unitSystemRaw) == .imperial ? "Imperial" : "Metric" },
                    set: { unitSystemRaw = ($0 == "Imperial" ? UnitSystem.imperial : .metric).rawValue })
        case "Distance":
            Binding(get: {
                UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric,
                                          override: distanceSystemRaw) == .imperial ? "Miles" : "Kilometres"
            }, set: { setDistance(($0 == "Miles" ? UnitSystem.imperial : .metric).rawValue) })
        case "Temperature":
            Binding(get: {
                UnitPrefs.resolveTemperature(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric,
                                             override: temperatureRaw) == .fahrenheit ? "°F" : "°C"
            }, set: { temperatureRaw = ($0 == "°F" ? TemperatureUnit.fahrenheit : .celsius).rawValue })
        case "Skin temperature":
            Binding(get: { skinTempDisplayRaw == SkinTempDisplay.Kind.deviation.rawValue ? "From normal" : "Degrees" },
                    set: { setSkinTempChange($0 == "From normal") })
        case "Sleep chart":
            Binding(get: { sleepChart.title },
                    set: { label in setSleepChart(NoopSleepChart.allCases.first { $0.title == label } ?? .stepped) })
        case "Trend charts":
            Binding(get: { trendStyleRaw == NoopTrendStyle.bars ? "As bars" : "As a line" },
                    set: { trendStyleRaw = $0 == "As bars" ? NoopTrendStyle.bars : "" })
        case "Streak alarm":
            Binding(get: { StreakAlarm.time?.noopClock ?? "streak.alarm.off" },
                    set: { label in
                        let time = StreakAlarm.times.first { $0.noopClock == label }
                        Task {
                            await StreakAlarm.set(time)
                            await AuraNotices.refresh(repo: model.repo)
                        }
                    })
        case "Fourth tab":
            Binding(get: { NoopFourthTab.resolved(fourthTabRaw, foodOn: foodTrackingOn, waterOn: waterTrackingOn).title },
                    set: { label in fourthTabRaw = (NoopFourthTab.allCases.first { $0.title == label } ?? .nutrition).rawValue })
        case "Day ends at":
            Binding(get: { DayCycleMode.persisted(dayCycleModeRaw) == .midnight ? "Midnight" : "Sleep" },
                    set: { setDayCycle($0 == "Midnight" ? .midnight : .sleepOnset) })
        case "Clock":
            Binding(get: {
                switch ClockFormatPreference.from(stored: clockRaw) {
                case .system: "iPhone"
                case .twelveHour: "12-hour"
                case .twentyFourHour: "24-hour"
                }
            }, set: {
                clockRaw = ($0 == "12-hour" ? ClockFormatPreference.twelveHour
                            : $0 == "24-hour" ? .twentyFourHour : .system).rawValue
            })
        case "Speak every":
            Binding(get: { Self.voiceIntervalChoices.first { $0.0.rawValue == voiceCuesIntervalRaw }?.1 ?? "1 km" },
                    set: { label in voiceCuesIntervalRaw = (Self.voiceIntervalChoices.first { $0.1 == label }?.0 ?? .km).rawValue })
        case "Strain":
            Binding(get: { UnitPrefs.resolveEffortScale(effortScaleRaw) == .whoop ? "0–21" : "0–100" },
                    set: { effortScaleRaw = ($0 == "0–21" ? EffortScale.whoop : .hundred).rawValue })
        case "Power saving at":
            Binding(get: { "\(powerSavingPct)%" },
                    set: { powerSavingPct = Int($0.dropLast()) ?? powerSavingPct; model.applyPowerSaving() })
        // Dark is the only designed appearance.
        case "Appearance": .constant("Dark")
        case "Language":
            Binding(get: {
                let choice = AppLanguage.resolve(appLanguageRaw)
                return choice == .system ? "iPhone" : choice.autonym
            }, set: { label in
                let choice = AppLanguage.shipped.first { $0 != .system && $0.autonym == label } ?? .system
                appLanguageRaw = choice.rawValue
                AppLanguage.apply(choice.rawValue)
            })
        default: nil
        }
    }

    func pageCopy(_ copy: String) -> some View {
        Text(copy.noopLocalized)
            .font(NoopHTMLFont.sans(NoopType.footnote))
            .tracking(-0.15)
            .foregroundStyle(NoopHTMLColor.copy)
            .lineSpacing(4)
    }

    @ViewBuilder
    func dividedCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let card = NoopHTMLCard(radius: 22, padding: 0) {
            VStack(spacing: 0) {
                content()
            }
            .padding(.horizontal, NoopSpace.cardPadding)
        }
        if settingsSurface {
            // A pressed Settings row's highlight runs edge to edge; the card's corners cut it.
            card.modifier(NoopSettingsGroupClip())
        } else {
            card
        }
    }

    func act5BackHeader(_ label: String, action: @escaping () -> Void) -> some View {
        NoopBackHeader(label: label, action: action)
            // HTML gives the header 18 px horizontal padding while page content uses 20 px.
            .padding(.horizontal, -2)
            // The header is outside the HTML content stack; cancel the shared stack's extra gap.
            .padding(.bottom, -10)
    }

    func copyRow(_ title: String, detail: String?, symbol: String? = nil, tint: Color = NoopHTMLColor.blue, value: String? = nil, action: (() -> Void)? = nil) -> some View {
        Button { action?() } label: {
            HStack(spacing: 13) {
                if let symbol { NoopIconTile(symbol: symbol, tint: tint) }
                if settingsSurface {
                    // A Settings page shows the value the way its hub does; the detail stays with search.
                    NoopSettingsTitleValue(title: title, value: value)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        NoopRowTitle(text: title)
                        if let detail { NoopRowDetail(text: detail) }
                    }
                    Spacer(minLength: 8)
                    if let value {
                        Text(value.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    }
                }
                if action != nil { NoopChevron() }
            }
            .padding(.vertical, settingsSurface ? NoopSettingsRow.verticalPadding : 13)
            .frame(minHeight: settingsSurface ? NoopSettingsRow.minHeight : 58)
        }
        .noopRowPressStyle(settings: settingsSurface)
    }

    func toggleRow(_ title: String, detail: String, gate: String? = nil, persistent: Bool = false, badge: String? = nil,
                   symbol: String? = nil, tint: Color = .clear) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            settingsSwitchLine(title, detail: detail, badge: badge, symbol: symbol, tint: tint) {
                if isLater(title) {
                    NoopLaterChip()
                } else {
                    NoopA5TintToggle(isOn: isEnabled(title), tint: NoopSettingsColor.on, label: title) {
                        if persistent, isEnabled(title) {
                            labFlagToClear = title
                        } else {
                            flip(title)
                        }
                    }
                }
            }
            if let gate { settingsGateNote(gate) }
        }
    }

    /// Every switch on a Settings page draws this one line: the title, its ⓘ, a Lab chip when it has
    /// one, and the switch. What the switch does lives behind the ⓘ, so the row stays one line.
    func settingsSwitchLine<Trailing: View>(_ title: String, detail: String, badge: String? = nil,
                                            symbol: String? = nil, tint: Color = .clear,
                                            @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 13) {
            if let symbol { NoopSettingsTile(symbol: symbol, tint: tint) }
            VStack(alignment: .leading, spacing: 3) {
                if let badge {
                    // The chip sits beside the title when both fit, otherwise under it, so the title never squeezes.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 2) {
                            NoopRowTitle(text: title)
                            NoopRowInfo(title: title, text: detail)
                            settingsBadge(badge).padding(.leading, 5)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 2) {
                                NoopRowTitle(text: title)
                                NoopRowInfo(title: title, text: detail)
                            }
                            settingsBadge(badge)
                        }
                    }
                } else {
                    HStack(spacing: 2) {
                        NoopRowTitle(text: title)
                        NoopRowInfo(title: title, text: detail)
                    }
                }
                NoopRowDetail(text: detail)
            }
            // The title takes all the room the switch leaves: a spacer beside it held the column about 20 pt
            // narrower, and long words broke mid-word (Duo review, 17 Dec 2026).
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
                .fixedSize()
        }
        .padding(.vertical, settingsSurface ? NoopSettingsRow.verticalPadding : 13)
        .frame(minHeight: settingsSurface ? NoopSettingsRow.minHeight : nil)
    }

    /// The Lab's chip, for a feature that is on offer but still being finished, or one that writes to the strap.
    func settingsBadge(_ badge: String) -> some View {
        let strap = badge == "writes to strap"
        return Text(badge.noopLocalized.noopCaps)
            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
            .noopCapsTracking(0.6)
            .foregroundStyle(strap ? Color(hex: 0xF6DCB4) : Color(hex: 0xC9D0EE))
            // A long translation ("ЗАПИСЫВАЕТ ДАННЫЕ В БРАСЛЕТ") wraps inside the row: held to one line, the chip
            // pushed its card past the page's edge.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 7).frame(minHeight: 21)
            .background((strap ? Self.warm : Self.lavender).opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    /// A line under a switch about when it can work.
    func settingsGateNote(_ text: String) -> some View {
        Text(text.noopLocalized)
            .font(NoopHTMLFont.sans(NoopType.eyebrow))
            .foregroundStyle(NoopSettingsColor.gate)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 13)
    }

    func segmentRow(
        _ title: String,
        detail: String,
        choices: [String],
        disabledChoices: Set<String> = [],
        symbol: String? = nil,
        tint: Color? = nil
    ) -> some View {
        let live = liveChoice(title)
        let current = live?.wrappedValue ?? preferences[title] ?? ""
        let selection = Binding<String>(get: { current }, set: { choice in
            guard !disabledChoices.contains(choice) else { return }
            if let live {
                live.wrappedValue = choice
            } else {
                preferences[title] = choice
            }
        })
        return VStack(alignment: .leading, spacing: 9) {
            if let symbol {
                // A row with a tile (Look and feel): the tile, the title and its ⓘ; the choice sits under the title.
                HStack(spacing: 13) {
                    NoopSettingsTile(symbol: symbol, tint: tint ?? NoopHTMLColor.blue)
                    HStack(spacing: 2) {
                        segmentTitle(title)
                        NoopRowInfo(title: title, text: detail)
                    }
                    Spacer(minLength: 0)
                }
            } else {
                // Title and detail share a line when they fit; with large text or a long translation the detail goes under.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        segmentTitle(title)
                        Spacer()
                        segmentDetail(detail).multilineTextAlignment(.trailing)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        segmentTitle(title)
                        segmentDetail(detail)
                    }
                }
            }
            NoopTabs(options: choices.map { ($0, $0) }, selection: selection, disabled: disabledChoices, settingsTint: tint)
        }
        .padding(.vertical, 13)
    }

    private func segmentTitle(_ title: String) -> some View {
        Text(title.noopLocalized).font(.body).foregroundStyle(.white)
    }

    private func segmentDetail(_ detail: String) -> some View {
        Text(detail.noopLocalized).font(.footnote).foregroundStyle(NoopSettingsColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension NoopAct5Screens {
    // MARK: You, measured

    /// The active strap's model, from the device registry. Nil when none is paired.
    var liveStrapDetail: String? {
        guard let registry = model.deviceRegistry else { return nil }
        let paired = NoopStraps.paired(registry.devices)
        // The active id can still be the unpaired seed while another band is paired: name that band.
        guard let active = paired.first(where: { $0.id == registry.activeDeviceId }) ?? paired.first else { return nil }
        return StrapVariant.name(of: active)
    }

    /// Store the wearer's sleep need (0 = back to the estimate) and re-score recent nights against it.
    /// The screens reload because the shell keys their loads on this setting.
    func setSleepNeed(_ minutes: Int) {
        sleepNeedUserMinutes = minutes
        Task { await model.intelligence.analyzeRecent(); await model.repo.refresh() }
    }

}

struct NoopSettingsSearchMatch: ViewModifier {
    let id: String
    let namespace: Namespace.ID
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.matchedGeometryEffect(id: id, in: namespace, properties: .position)
        } else {
            content
        }
    }
}

struct NoopA5TintToggle: View {
    let isOn: Bool
    let tint: Color
    /// The row's title, for VoiceOver.
    var label: String? = nil
    let action: () -> Void

    /// Drawn as Aura's one switch; `tint` is kept for callers and no longer changes the look.
    var body: some View { NoopSwitch(isOn: isOn, label: label, action: action) }
}

/// Settings › Look and feel › Fourth tab: one picture per tab, its symbol and name in the tab's own colour.
/// The chosen one is lit; a tap moves the light (21 Nov 2026).
struct NoopFourthTabPicker: View {
    let choices: [NoopFourthTab]
    let selected: NoopFourthTab
    let pick: (NoopFourthTab) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 2) {
                NoopRowTitle(text: "Fourth tab")
                NoopRowInfo(title: "Fourth tab", text: "the last tab in the bar")
            }
            HStack(spacing: 8) {
                ForEach(choices, id: \.self) { tab in tile(tab) }
            }
        }
        .padding(.vertical, 13)
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func tile(_ tab: NoopFourthTab) -> some View {
        let on = tab == selected
        return Button { noopWithAnimation(NoopMotion.pop) { pick(tab) } } label: {
            VStack(spacing: 6) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tab.tint)
                Text(tab.title.noopLocalized)
                    .font(.subheadline.weight(on ? .semibold : .regular))
                    .foregroundStyle(on ? .white : NoopSettingsColor.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(on ? tab.tint.opacity(0.18) : NoopSettingsColor.track))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(on ? tab.tint.opacity(0.75) : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(tab.title.noopLocalized)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension NoopAct5Screens {
    /// A Settings page's line with a value and ±: tile, title and its ⓘ, the same height as the switches around it.
    func stepperRow(_ title: String, detail: String, value: String, symbol: String, tint: Color,
                    minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            NoopSettingsTile(symbol: symbol, tint: tint).padding(.trailing, 3)
            HStack(spacing: 2) {
                NoopRowTitle(text: title)
                if !detail.isEmpty { NoopRowInfo(title: title, text: detail) }
            }
            Spacer(minLength: 4)
            NoopStepperValue(title: title, value: value, minus: minus, plus: plus)
        }
        .frame(minHeight: NoopSettingsRow.minHeight)
        .padding(.vertical, NoopSettingsRow.verticalPadding)
    }
}

/// The value and its − and +, on a Settings page and in Your details.
struct NoopStepperValue: View {
    let title: String
    let value: String
    let minus: () -> Void
    let plus: () -> Void

    var body: some View {
        Text(value.noopLocalized).font(NoopHTMLFont.outfit(NoopType.body)).monospacedDigit().multilineTextAlignment(.trailing)
        HStack(spacing: 4) {
            Button(action: minus) { Image(systemName: "minus") }.accessibilityLabel("Less, \(title.noopLocalized)")
            Button(action: plus) { Image(systemName: "plus") }.accessibilityLabel("More, \(title.noopLocalized)")
        }
        .font(.system(size: 10, weight: .semibold))
        .buttonStyle(NoopA5StepButtonStyle())
    }
}

struct NoopA5StepButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .foregroundStyle(NoopHTMLColor.inkSoft)
            .frame(width: 32, height: 32).noopHitTarget()
            .background(Color.white.opacity(configuration.isPressed ? 0.12 : 0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.11), lineWidth: 0.5))
    }
}

/// The corners of a group of Settings, read where the theme is set.
private struct NoopSettingsGroupClip: ViewModifier {
    @Environment(\.noopTheme) private var theme
    func body(content: Content) -> some View {
        content.clipShape(RoundedRectangle(cornerRadius: theme.settingsCorner, style: .continuous))
    }
}
