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
    func alertsSections(tint: Color) -> [NoopSettingsSection] {
        // Notifications: each group in its feature's colour, every switch with its own tile.
        return [
            NoopSettingsSection(items: [
                NoopSettingsItem(id: "alerts-permission", title: "Notification permission",
                                 detail: "whether iOS lets Aura’s notices through at all",
                                 keywords: "allow permission ios banners sounds denied blocked") {
                    AnyView(notificationPermissionRow(tint: tint))
                },
                toggleItem(Color(hex: 0x8E9BFF), "alerts-quiet", "Quiet hours", "From your anchor to your usual wake Aura keeps its own suggestions back. What you set a time for still comes: alarms, plans, stacks, medicines and Sober.",
                           keywords: "do not disturb silence night buzz", symbol: NoopSettingsGlyph.quiet.rawValue)
            ]),
            // A Fitbit with no strap has no strap battery or sync to tell of.
            NoopSettingsSection(title: "Strap", items: NoopStraps.fitbitOnly(model.deviceRegistry?.devices ?? []) ? [] : [
                toggleItem(NoopHTMLColor.blue, "alerts-battery", "Battery alerts", "One notice at 15% and one when it finishes charging. Never twice for the same crossing.",
                           keywords: "charging low battery", symbol: NoopSettingsGlyph.batteryLow.rawValue),
                toggleItem(NoopHTMLColor.blue, "alerts-recharge", "Recharge tonight", "An early notice when the strap has about a day of runtime left, at most once per charge. Follows Battery alerts.",
                           keywords: "battery estimate runtime predictive charge", symbol: NoopSettingsGlyph.bolt.rawValue),
                toggleItem(NoopHTMLColor.blue, "alerts-off-wrist", "Off-wrist reminder", "One notice when the strap has been off your wrist for ten minutes. Not while it charges.",
                           keywords: "wear wrist", symbol: NoopSettingsGlyph.strapOff.rawValue),
                toggleItem(NoopHTMLColor.blue, "alerts-sync", "Sync reminder", "A silent notice when the strap hasn’t synced for three hours, usually because Aura was swiped away. Every sync pushes it back.",
                           keywords: "not synced swiped away", symbol: NoopSettingsGlyph.sync.rawValue)
            ]),
            NoopSettingsSection(title: "Sleep", items: [
                toggleItem(NoopHTMLColor.night, "alerts-night", "Your night is in", "Once last night is scored, its sleep and recovery. Not when Aura is already open.",
                           keywords: "morning sleep charge scored", symbol: NoopSettingsGlyph.sunrise.rawValue),
                toggleItem(NoopHTMLColor.night, "alerts-bedtime", "Bedtime nudge", "Thirty minutes before the bedtime that gets you your own sleep need before your usual wake. Learned per weekday after fourteen nights.",
                           keywords: "wind down bedtime reminder", symbol: NoopSettingsGlyph.bed.rawValue),
                toggleItem(NoopHTMLColor.night, "alerts-bedtime-live", "Bedtime countdown", "The time left until lights out, on the Lock Screen and in the Dynamic Island. Starts when you open Aura in the three hours before. Off by default.",
                           keywords: "lights out bedtime countdown live activity lock screen dynamic island", symbol: NoopSettingsGlyph.sleep.rawValue)
            ]),
            NoopSettingsSection(title: "Stacks", items: [
                toggleItem(Color(hex: 0xF0965A), "alerts-stack-wake", "Morning stack after waking", "Your morning stack's reminder comes 15 minutes after Aura sees you up, instead of at a set time. Off by default.",
                           keywords: "supplements stack vitamins morning wake reminder", symbol: NoopSettingsGlyph.pills.rawValue),
                toggleItem(Color(hex: 0xF0965A), "alerts-stack-followup", "Morning stack missed, 3 h after waking", "One reminder three hours after Aura sees you up, when something from your morning stack is still not ticked. Nothing when it's done. On by default.",
                           keywords: "supplements stack vitamins forgot missed afternoon reminder", symbol: NoopSettingsGlyph.pills.rawValue)
            ]),
            NoopSettingsSection(title: "Medicines", items: [
                linkItem(LogItem.Group.medicines.tint, "alerts-medicines", "Medicines", "Your medicines and their times, with a reminder and a buzz on your wrist. The Lock Screen names none of them unless you allow it.",
                         symbol: NoopSettingsGlyph.medicine.rawValue, keywords: "medicine medication meds pill tablet reminder buzz lock screen names") { navigation.medicinesSheetPresented = true }
            ]),
            // Sober keeps its switches in one sheet, the same its own page opens.
            NoopSettingsSection(title: "Sober", items: [
                linkItem(NoopIntakeTone.detox, "alerts-sober", "Sober notices", "Before your hard hours, when a chip is waiting, the day after a slip, and your morning and evening questions. Each has its own switch.",
                         symbol: NoopSettingsGlyph.leaf.rawValue, keywords: "sober quit counter chip slip hard hour lock screen details") { sheet = .soberNotices }
            ]),
            // Water tracking off: no water notices to switch.
            NoopSettingsSection(title: "Nutrition", items: !waterTrackingOn ? [] : [
                toggleItem(NoopIntakeTone.water, "alerts-water", "Water reminders", "Only when you fall a glass behind your pace, three a day at most and none in the two hours before bed. Log your usual glass from the notice. Only after you've logged water in the last three days.",
                           keywords: "water hydration drink glass reminder", symbol: NoopSettingsGlyph.water.rawValue),
                toggleItem(NoopIntakeTone.water, "alerts-water-live", "Water Live Activity", "Your glass on the Lock Screen and in the Dynamic Island through the day, with a button for your usual glass. It turns murky when you fall a glass behind. Starts when you open Aura, only after you've logged water in the last three days.",
                           keywords: "water hydration live activity lock screen dynamic island glass", symbol: NoopSettingsGlyph.lockScreen.rawValue)
            ]),
            NoopSettingsSection(title: "Progress", items: [
                toggleItem(Color(hex: 0xF2B45C), "alerts-effort-target", "Strain target reached", "Once a day, when today's Strain reaches the low end of the target band on your Today ring.",
                           keywords: "strain target optimal effort goal", symbol: NoopSettingsGlyph.target.rawValue),
                toggleItem(Color(hex: 0xF2B45C), "alerts-best", "A new best", "When last night beat three months on HRV, resting pulse or recovery. Never more than one a day.",
                           keywords: "record hrv resting personal best", symbol: NoopSettingsGlyph.trophy.rawValue),
                toggleItem(Color(hex: 0xF2B45C), "alerts-session-offer", "Session offer", "One notice in the morning with today's workout idea: your plan, the next routine in your rotation, or what fits your recovery. Not when you're ill or have trained already. Off by default.",
                           keywords: "workout idea morning suggestion training routine rotation today", symbol: NoopSettingsGlyph.shoe.rawValue),
                toggleItem(Color(hex: 0xF2B45C), "alerts-weekly", "Weekly read", "Sunday at seven: sleep, recovery and sessions against the week before. Off by default.",
                           keywords: "week summary sunday digest", symbol: NoopSettingsGlyph.calendar.rawValue),
                toggleItem(Color(hex: 0xF2B45C), "alerts-body-age-week", "Body age on Sunday", "Sunday at six: a note when your body age for the week is ready.",
                           keywords: "body age week sunday recap pace", symbol: NoopSettingsGlyph.hourglass.rawValue),
                toggleItem(Color(hex: 0xF2B45C), "alerts-reward-sounds", "Reward sounds", "Short sounds when a chest opens or a medal lands. The ring/silent switch mutes them, and music keeps playing.",
                           keywords: "sound audio chest reward trophy medal reveal", symbol: NoopSettingsGlyph.sound.rawValue),
                // Year in Sport has no switch here: listing it would give the surprise away. Its notice
                // stays on by default (AuraNotices.Kind.yearInSport), and iOS settings can still silence it.
            ] + (goalsStore.wearStreakOn ? [
                toggleItem(Color(hex: 0xF2B45C), "alerts-streak-risk", "Streak at risk", "At half past eight in the evening when your band is still off and your streak would end. From six, a countdown on the Lock Screen when you open Aura.",
                           keywords: "streak at risk reminder band wear countdown live activity", symbol: NoopSettingsGlyph.flame.rawValue),
                segmentItem(Color(hex: 0xF2B45C), "alerts-streak-alarm", "Streak alarm", "A real alarm, through silent mode, only on evenings the streak would end. Gone once your band is back on.",
                            choices: ["streak.alarm.off"] + StreakAlarm.times.map(\.noopClock),
                            keywords: "streak alarm ring wake loud", symbol: NoopSettingsGlyph.alarm.rawValue)
            ] : []) + (goalsStore.goalsOn ? [
                toggleItem(Color(hex: 0xF2B45C), "alerts-goals-week", "Monday goals", "Monday at nine: last week's goals, and the new week to set up.",
                           keywords: "goals week monday recap distance", symbol: NoopSettingsGlyph.flag.rawValue)
            ] : [])),
            NoopSettingsSection(title: "Data", items: [
                toggleItem(Color(hex: 0x98A2A8), "alerts-backup", "Backup reminder", "Your record lives only on this phone. A quiet reminder when the last backup is a month old.",
                           keywords: "backup month", symbol: NoopSettingsGlyph.backup.rawValue)
            ]),
        ]
    }
}
