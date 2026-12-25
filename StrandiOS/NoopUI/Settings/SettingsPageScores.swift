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
    func scoresSections(tint: Color) -> [NoopSettingsSection] {
        // Trends and scores: every row with its own colour and tile.
        return [NoopSettingsSection(items: [
            segmentItem(NoopHTMLColor.blue, "scores-effort", "Strain", "display only — Strain is stored 0–100", choices: ["0–100", "0–21"],
                        keywords: "strain scale 21 effort scale", symbol: NoopSettingsGlyph.flame.rawValue),
            segmentItem(NoopHTMLColor.green, "scores-trend-style", "Trend charts", "one measure over days or weeks, drawn as a line or as bars", choices: ["As a line", "As bars"],
                        keywords: "trend chart style graph line bar", symbol: NoopSettingsGlyph.bars.rawValue),
            toggleItem(Color(hex: 0x8E9BFF), "scores-exponential", "Exponential strain",
                       "Scores Strain minute by minute on an exponential curve (Banister) instead of from the day's average heart rate, its peak and your workouts, so hard minutes count far more. Re-scores your history; both reach the same maximum.",
                       keywords: "banister trimp strain curve lifting intensity", symbol: NoopSettingsGlyph.curve.rawValue),
            toggleItem(NoopHTMLColor.aqua, "scores-waist", "Body shape in body age",
                       "Adds your waist against your height to body age, from the newest waist logged or from Apple Health in the last 90 days, or your profile's. Without a waist, your scale's body fat, averaged over at least three weigh-ins in 30 days, under 60. Only above the healthy range does either add years. Experimental.",
                       keywords: "waist height ratio body age shape belly tape measure scale", symbol: NoopSettingsGlyph.body.rawValue),
            toggleItem(NoopHTMLColor.volt, "scores-strength", "Strength in Strain",
                       "Strength sessions you rate after training add to Strain beyond your heart rate, more for a harder or longer session. Experimental.",
                       keywords: "strength lifting rpe strain effort muscles", symbol: NoopSettingsGlyph.lift.rawValue),
            NoopSettingsItem(id: "scores-recalibrate", title: "Recalibrate your baselines",
                             detail: "Restart the four-night build-up if a bad week — being ill, a flight — set it wrong.",
                             keywords: "baselines recovery charge hrv resting pulse respiration skin temperature restart reset", hasIcon: true) {
                AnyView(recalibrateBaselinesRow)
            }
        ]),
        NoopSettingsSection(title: "Alerts", items: [
            alertsLinkItem("scores-alerts", "Progress alerts", titles: ["Strain target reached", "A new best", "Session offer", "Weekly read", "Body age on Sunday"], focus: "alerts-effort-target")
        ])]
    }
}
