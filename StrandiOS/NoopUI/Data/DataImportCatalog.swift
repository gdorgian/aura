#if os(iOS)
import StrandAnalytics
import StrandImport
import StrandDesign
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import WhoopStore

// MARK: - The twelve, one tap down

struct NoopImportCatalogSheet: View {
    @Environment(\.dismiss) private var dismiss

    static let groups: [(String, [(String, String)])] = [
        ("Wearables", [
            ("WHOOP", String(localized: ".zip or folder — the four CSVs; 4.0, 5.0 and MG. Biomarker export too.")),
            ("Apple Health", "export.zip, export.xml or a folder. Streamed and aggregated on-device."),
            ("Oura", String(localized: "Account → Export Data JSON, or the per-category daily CSVs.")),
            ("Google Health or Fitbit", "Google Takeout: the new CSV export or the older Fitbit JSON."),
            ("Garmin", "Connect → Export Your Data, the GDPR .zip."),
            ("Mi Fitness or Mi Band", "The Mi Fitness sandbox folder, a .zip of it, or the bare user_id.db. Xiaomi's own export takes up to 15 days."),
            ("Samsung Health, Withings, Zepp, Polar, Strava", "Each brand's own data export, as a .zip or a folder.")
        ]),
        ("Files", [
            ("A single workout", "GPX, TCX or FIT."),
            ("Nutrition", "Daily CSV from Cronometer or MacroFactor."),
            ("Lab markers", "CSV."),
            ("A lab report", "As text."),
            ("Lifting", "A strength-training log."),
            ("The strap", "Live over Bluetooth — the one that is not a file.")
        ])
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                ForEach(Array(Self.groups.enumerated()), id: \.offset) { _, group in
                    VStack(alignment: .leading, spacing: 11) {
                        NoopSectionLabel(group.0, color: Color(hex: 0x8B958F))
                        ForEach(Array(group.1.enumerated()), id: \.offset) { index, item in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.0.noopLocalized)
                                    .font(NoopHTMLFont.sans(NoopType.footnote))
                                    .foregroundStyle(NoopHTMLColor.inkSoft)
                                Text(item.1.noopLocalized)
                                    .font(NoopHTMLFont.sans(NoopType.caption))
                                    .foregroundStyle(Color(hex: 0x8B958F))
                                    .lineSpacing(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if index < group.1.count - 1 {
                                Divider().overlay(NoopHTMLColor.border)
                            }
                        }
                    }
                }
                Text("Aura tells these apart by what is inside the file, so the name does not matter.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .lineSpacing(3.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, NoopSpace.gutter)
            .padding(.top, NoopSpace.s)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        // The pinned header keeps its own soft top edge; the list dissolves into the sheet's foot.
        .noopScrollFade(bottom: NoopSpace.xl)
        .noopSheetHeader {
            NoopSheetHeader(title: "What it can read") {
                dismiss()
            }
        }
    }
}
#endif
