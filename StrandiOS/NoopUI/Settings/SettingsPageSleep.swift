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
    func sleepSections(tint: Color) -> [NoopSettingsSection] {
        // Sleep: your nights in night violet, waking in sunrise amber.
        let night = NoopHTMLColor.night, wake = Color(hex: 0xF2B45C)
        let needSetByYou = SleepNeedPrefs.userMinutes() != nil
        let bedtimeLine = "when you usually fall asleep, from your recent nights"
        var yourSleep = [linkItem(night, "sleep-need", "Your sleep need", needSetByYou ? "set by you" : "what sleep debt and Rest measure against",
                                  symbol: NoopSettingsGlyph.sleep.rawValue, value: NoopSleepNeedSheet.rowValue(needMin: you.needMin, setByYou: needSetByYou),
                                  keywords: "need target hours debt") { choosingSleepNeed = true }]
        if let onset = you.usualOnsetHour {
            // Information, not a control: no press state, no chevron, and its line says what it is.
            yourSleep.append(NoopSettingsItem(id: "sleep-bedtime", title: "Your bedtime hour", detail: bedtimeLine, keywords: "bedtime onset usual fall asleep", hasIcon: true) {
                AnyView(HStack(spacing: NoopSettingsRow.spacing) {
                    NoopSettingsTile(symbol: NoopSettingsGlyph.bed.rawValue, tint: night)
                    VStack(alignment: .leading, spacing: 2) {
                        NoopSettingsTitleValue(title: "Your bedtime hour", value: NoopYouRecord.clock(onset))
                        Text(bedtimeLine.noopLocalized)
                            .font(.subheadline)
                            .foregroundStyle(NoopSettingsColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, NoopSettingsRow.verticalPadding)
                .frame(minHeight: NoopSettingsRow.minHeight)
                .accessibilityElement(children: .combine))
            })
        }
        let deleted = model.repo.dismissedSleepManagementWindows().count + NotSleepMarks.all().count
        if deleted > 0 {
            yourSleep.append(linkItem(night, "sleep-deleted", "Deleted sleep", "nights you deleted or marked awake, to bring back",
                                      symbol: NoopSettingsGlyph.trash.rawValue, value: "\(deleted)",
                                      keywords: "deleted removed restore bring back missing night") { sheet = .deletedSleep })
        }
        return [
            NoopSettingsSection(title: "Your sleep", items: yourSleep),
            NoopSettingsSection(title: "Looks", items: [
                segmentItem(night, "sleep-chart", "Sleep chart", "how your night’s stages are drawn on Sleep, shared pictures and the widget",
                            choices: NoopSleepChart.allCases.map(\.title), keywords: "hypnogram stages rows ribbon lanes chart", symbol: NoopSettingsGlyph.stages.rawValue),
            ]),
            NoopSettingsSection(title: "Alerts", items: [
                alertsLinkItem("sleep-alerts", "Sleep alerts", titles: ["Your night is in", "Bedtime nudge"], focus: "alerts-night")
            ]),
            NoopSettingsSection(title: "Waking", items: [
                linkItem(wake, "sleep-alarm", "Smart alarm", "wakes you at the time you set", symbol: NoopSettingsGlyph.alarm.rawValue,
                         keywords: "alarm wake window wake-up") { navigation.push(.alarm) }
            ]),
            // Sleep settings that live on other pages, shown here as links so each switch stays in one place.
            // Link titles differ from the rows they open: those rows store by title.
            NoopSettingsSection(title: "Elsewhere", items: [
                elsewhereItem(.look, NoopSettingsGlyph.dayEnds.rawValue, "sleep-day-ends", "When your day ends", "in Look and feel · food, water and scores follow it",
                              value: DayCycleMode.persisted(dayCycleModeRaw) == .sleepOnset ? "Sleep" : "Midnight",
                              keywords: "day ends at midnight sleep onset boundary", focus: "look-day"),
                elsewhereItem(.alerts, NoopSettingsGlyph.quiet.rawValue, "sleep-quiet", "Quiet while you sleep", "in Notifications · Aura keeps its own suggestions back",
                              value: quietHoursOn ? "On" : "Off",
                              keywords: "quiet hours do not disturb night silent", focus: "alerts-quiet")
            ])
        ]
    }

    /// A link to a sleep setting on another page: it wears the icon that setting has there, in that page's colour,
    /// shows its value, and opens the page scrolled to the row, glowing it, as `alertsLinkItem` does.
    private func elsewhereItem(_ page: NoopSettingsPage, _ symbol: String, _ id: String, _ title: String, _ detail: String, value: String,
                               keywords: String, focus: String) -> NoopSettingsItem {
        linkItem(page.tint, id, title, detail, symbol: symbol, value: value, keywords: keywords) {
            navigation.settingsFocus = focus
            navigation.settingsFocusGlowed = false
            navigation.push(page.route)
        }
    }
}
