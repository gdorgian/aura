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
    func labSections(tint: Color) -> [NoopSettingsSection] {
        // Developer tools: what a bug report asks for first, then the switches for testing.
        // Each group says who it is for; nobody needs this page day to day.
        // Readings in blue, the probes that touch the strap in warm, so the risky ones look it.
        let reading = Color(hex: 0x4FB8E8), probe = NoopHTMLColor.warm, dev = Color(hex: 0x98A2A8)
        var sections: [NoopSettingsSection] = []
        // The three bug-report files and the strap log in one place: they left Your data, About and Strap.
        sections.append(NoopSettingsSection(title: "For a bug report",
                                            note: "Only when a bug report asks for one. Nothing leaves this phone until you share it.", items: [
            actionItem(dev, "data-raw-log", "Support file", labExportBusy ? String(localized: "Preparing the export\u{2026}") : String(localized: "the decoded sensor data and the strap log, zipped, for a bug report"),
                       symbol: NoopSettingsGlyph.archive.rawValue, keywords: "raw sensor data export zip streams samples strap log bug report diagnostics support") {
                runLabAction("Export raw and log together")
            },
            actionItem(dev, "data-report", "Send a sleep report", "your strap's data for the days you choose, sealed with a password",
                       symbol: NoopSettingsGlyph.sleep.rawValue, keywords: "sleep report developer help improve which is closer") { sheet = .sleepReport },
            actionItem(dev, "about-phone", "This phone’s details", "model, iOS build, data protection, background refresh and certificate expiry, as a file to attach to a bug report",
                       symbol: NoopSettingsGlyph.phone.rawValue, keywords: "environment diagnostics device ios version bug report") { runLabAction("This phone’s environment") },
            actionItem(dev, "strap-log-copy", "Copy the strap log", "the connection and protocol trace, as text", symbol: NoopSettingsGlyph.copy.rawValue,
                       keywords: "log logs diagnostics trace bug report copy") { runLabAction("Copy the strap log") },
            actionItem(dev, "strap-log-share", "Share the strap log", "the same trace as a file", symbol: NoopSettingsGlyph.share.rawValue,
                       keywords: "log logs diagnostics file send bug report share") { runLabAction("Share the strap log") },
            NoopSettingsItem(id: "strap-log-daily", title: "Save one copy of the log a day",
                             detail: "A timestamped file at 22:00, on this phone. Off by default.",
                             keywords: "log logs daily automatic file debug diagnostics", hasIcon: true) {
                AnyView(settingsSwitchLine("Save one copy of the log a day",
                                           detail: "A timestamped file at 22:00, on this phone. Off by default.",
                                           symbol: NoopSettingsGlyph.calendar.rawValue, tint: dev) {
                    NoopA5TintToggle(isOn: dailyLogOn, tint: NoopSettingsColor.on, label: "Save one copy of the log a day") {
                        let on = !dailyLogOn
                        dailyLogOn = on
                        if on { ScheduledDebugExport.setTimeMinutes(22 * 60) }
                        ScheduledDebugExport.setEnabled(on)
                    }
                })
            }
        ]))
        var readings: [NoopSettingsItem] = [
            labItem(reading, "lab-spo2", "SpO₂ strap estimate", "Shows the strap’s own unverified nightly oxygen mean where no calibrated figure exists. Display only — writes nothing.",
                    keywords: "spo2 oxygen saturation estimate", symbol: NoopSettingsGlyph.lungs.rawValue),
            toggleItem(reading, "lab-ecg-timings", "ECG beat shape", "Adds your average beat and its QRS width to each ECG reading, with how far it typically runs from a cardiologist’s mark.",
                       keywords: "ecg qrs beat shape intervals timings", symbol: NoopSettingsGlyph.ruler.rawValue),
            toggleItem(reading, "lab-sleep-net", "Shadow checks", "Runs three new checks on each new night and writes them beside Aura’s values in the strap log: a second sleep stage model, an HRV noise check and an oxygen window rule. Changes no number Aura shows.",
                       keywords: "shadow checks sleep stages model compare neural hrv noise spo2 oxygen experimental", symbol: NoopSettingsGlyph.bed.rawValue)
        ]
        // The checks' result on the wearer's nights, where the owner decides whether one should be used.
        if shadowChecksOn {
            readings.append(actionItem(reading, "lab-shadow-compare", "What would change", "The current method beside each check, night by night",
                                       symbol: NoopSettingsGlyph.swap.rawValue, keywords: "shadow checks compare result nights deep sleep hrv held oxygen") {
                sheet = .shadowChecks
            })
        }
        readings.append(actionItem(reading, "lab-beat-rhythm", "Beat rhythm", "How evenly your heartbeats followed each other at night. Not a medical test.",
                                   symbol: NoopSettingsGlyph.pulse.rawValue, keywords: "beat rhythm regular heartbeat interval even") {
            sheet = .beatRhythm
        })
        sections.append(NoopSettingsSection(title: "Readings still being tested",
                                            note: "For testing only. These change what a number says; leave them off unless you are trying one.", items: readings))
        sections.append(NoopSettingsSection(title: "Probes that touch the strap",
                                            note: "For testing what the strap can do. Two of these write a flag that survives a reboot. Turning one off stops Aura sending it; it does not undo what the strap stored, so Aura offers to clear it.", items: [
            labItem(probe, "lab-r22", "R22 deep data", "Writes sixteen feature flags that unlock the denser frame set. Aura reads every one back and reports what the strap actually stored.",
                    badge: "writes to strap", gate: "Needs the full encrypted bond — close the official app and pair to Aura first.",
                    keywords: "r22 deep data frames flags", symbol: NoopSettingsGlyph.chip.rawValue),
            labItem(probe, "lab-ecg", "ECG raw data", "Stores the raw-ECG config key on an attested MG. One tap writes it, then Aura reads it back rather than trusting the write.",
                    badge: "writes to strap", gate: "Waiting for your strap to identify itself as an MG. Only an MG has the electrodes, so Aura will not write this to anything else.",
                    keywords: "ecg raw electrodes mg", symbol: NoopSettingsGlyph.pulse.rawValue),
            labItem(probe, "lab-frames", "Record protocol frames", "Captures raw frames to a file for working out what an undocumented packet means. Local, and large.",
                    keywords: "protocol frames capture record packets", symbol: NoopSettingsGlyph.record.rawValue)
        ]))
        #if DEBUG
        // In builds made for testing only, never in a released Aura.
        sections.append(NoopSettingsSection(title: "Experiments", note: "Developer builds only.", items: [
            actionItem(dev, "lab-phase", "Mark an experiment phase", "timestamps the local capture file — sends nothing to the strap", symbol: NoopSettingsGlyph.clock.rawValue,
                       keywords: "experiment phase marker capture") { runLabAction("Mark an experiment phase") }
        ]))
        #endif
        if NoopAISwitches.biscuitOn {
            sections.append(NoopSettingsSection(title: "Being built", note: "A first look, for testers.", items: [
                linkItem(Color(hex: 0xF0965A), "lab-biscuit", "Meet Biscuit", "the companion: every mood and outfit, and a day played through", symbol: NoopSettingsGlyph.smile.rawValue,
                         keywords: "biscuit companion moods outfits") { navigation.push(.companion) }
            ]))
        }
        return sections
    }
}
