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
    func dataSections(tint: Color) -> [NoopSettingsSection] {
        // One Your data page: Backups, On this phone (Storage, Bring in), Export, Connections, then Privacy
        // (Sources moved to Devices, 12 Dec 2026),
        // each thing in one place. The backup settings, the four "what goes in" switches and the folder sit
        // one tap behind Backups; Restore is one door that asks add or replace.
        let safe = Color(hex: 0x4FB8E8), bringIn = Color(hex: 0x30D158), out = Color(hex: 0xFF9F0A)
        let lastMs = NoopDataScreen.lastBackupMs
        let place = FolderBackup.folderLabel() ?? String(localized: "no folder chosen")
        let schedule = FolderBackup.autoEnabled && FolderBackup.hasFolder ? String(localized: "every day") : String(localized: "by hand")
        let flow = NoopDataFlow.shared
        // Google Health and the Fitbit moved to Devices › Fitbit, the one place for a Fitbit (12 Dec 2026).
        let connections: [NoopSettingsItem] = [
            linkItem(Color(hex: 0xFF375F), "data-health", "Apple Health", "what Aura writes and reads", symbol: NoopSettingsGlyph.heart.rawValue, value: healthStateValue,
                     keywords: "healthkit sync write read") { navigation.enter(.apple, from: .settingsData) },
            linkItem(Color(hex: 0xBF5AF2), "data-siri", "Siri and Shortcuts", "the actions Aura gives Siri, and ready-made Shortcut ideas",
                     symbol: NoopSettingsGlyph.wand.rawValue,
                     // Shortcuts export is the Siri page's last row since 12 Dec 2026; its words find it here.
                     keywords: "voice app intents automation action button control center shortcuts ideas back tap shortcuts export healthkit-free sideloaded drop file") { navigation.push(.shortcuts) }
        ]
        return [
            NoopSettingsSection(title: "Backups", items: [
                // Under the Backups heading the row says what it shows, not the heading again.
                linkItem(safe, "data-backup", "Last backup", "\(schedule) \u{00B7} \(place)", symbol: NoopSettingsGlyph.backup.rawValue,
                         value: lastMs > 0 ? NoopDataFormat.age(sinceMs: lastMs) : String(localized: "None yet"),
                         keywords: "backup and export back up automatic folder icloud keep daily what goes in svea photos lab reports scale keys noopbak") {
                    navigation.enter(.backup, from: .settingsData)
                },
                actionItem(safe, "data-backup-now", "Back up now", FolderBackup.hasFolder ? String(localized: "a snapshot to \(place)") : String(localized: "save a backup file where you choose"),
                           symbol: NoopSettingsGlyph.backupNow.rawValue, keywords: "back up now save full backup file noopbak move to a new phone",
                           busy: backupNowBusy ? String(localized: "Backing up\u{2026}") : nil) { backUpNow() },
                actionItem(safe, "data-restore", "Restore", "from a backup file: add it to what is here, or replace everything",
                           symbol: NoopSettingsGlyph.restore.rawValue, keywords: "restore backup file noopbak merge add replace new phone coming from noop") {
                    flow.restoreBackupAsking(hasData: !model.repo.days.isEmpty)
                }
            ]),
            // Storage and Bring in share one group: each alone was a heading over one row of the same name.
            NoopSettingsSection(title: "On this phone", items: [
                linkItem(tint, "data-storage", "Storage", "what is kept on this phone and how much space it uses", symbol: NoopSettingsGlyph.storage.rawValue,
                         keywords: "phone space database size clean duplicate backups") { navigation.enter(.storage, from: .settingsData) },
                linkItem(bringIn, "data-import", "Bring your history in", "from Google, Mi Fitness, WHOOP, Apple Health and more", symbol: NoopSettingsGlyph.bringIn.rawValue,
                         keywords: "import history export file zip fitbit garmin oura samsung nutrition csv") { navigation.enter(.importHistory, from: .settingsData) }
            ]),
            // Export is what a wearer takes away; the sleep report and the support file are for a bug report and
            // live in About › Developer tools.
            NoopSettingsSection(title: "Export", items: [
                actionItem(out, "data-csv", "Readable copy", flow.backupBusy ? String(localized: "Working\u{2026}") : String(localized: "four CSVs in a zip, as WHOOP lays them out"),
                           symbol: NoopSettingsGlyph.table.rawValue, keywords: "csv whoop export readable spreadsheet zip") { flow.exportCSV(repo: model.repo) },
                actionItem(out, "data-doctor", "Doctor report", "a plain PDF of what your wearable measured, to take to an appointment",
                           symbol: NoopSettingsGlyph.stethoscope.rawValue, keywords: "doctor report pdf appointment summary gp physician health summary") { sheet = .doctorReport }
            ]),
            NoopSettingsSection(title: "Connections", items: connections),
            // What Aura records left on 12 Dec 2026: what it said that holds is in About › How Aura works.
            NoopSettingsSection(title: "Privacy", items: [
                NoopSettingsItem(id: "data-delete", title: "Delete my account and data", detail: "everything Aura holds on this phone",
                                 keywords: "delete erase wipe remove everything reset") {
                    AnyView(Button { navigation.show(.destructiveConfirmation("your account and data")) } label: {
                        Text("Delete my account and data".noopLocalized)
                            .font(.body)
                            .foregroundStyle(NoopSettingsColor.destructive)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: NoopSettingsRow.minHeight)
                    }
                    .buttonStyle(NoopSettingsRowPressStyle()))
                }
            ])
        ]
    }
}
