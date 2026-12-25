import Foundation
import SwiftUI
import UIKit
import UserNotifications
import PhotosUI
import AVFoundation
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: Widgets

extension NoopAct5Screens {
    var widgetFamilyCountWord: String {
        let formatter = NumberFormatter()
        // English spells it out; other languages take the digit, which needs no agreement.
        guard (Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("en") else { return String(NoopWidgetFamilyRegistry.count) }
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .spellOut
        return formatter.string(from: NSNumber(value: NoopWidgetFamilyRegistry.count)) ?? String(NoopWidgetFamilyRegistry.count)
    }

    var widgetsScreen: some View {
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 14) {
                act5BackHeader("Settings", action: navigation.back)
                // A split window (the iPhone Duo open): Settings' pages before the fold, this page after it.
                settingsSidebar()
            } content: {
                pageCopy(String(localized: "\(widgetFamilyCountWord.noopCapitalizedFirst) families.")
                )

                NoopWidgetLinkCard()

                // The three drawn widgets carry the example person's figures; production lists the
                // families without them rather than show numbers that are not the wearer's.

                VStack(spacing: 0) {
                    ForEach(Array(NoopWidgetFamilyRegistry.families.enumerated()), id: \.element.id) { index, family in
                        if index > 0 {
                            Divider().overlay(Color.white.opacity(0.06))
                        }
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(family.title.noopLocalized)
                                    .font(NoopHTMLFont.sans(NoopType.footnote))
                                    .foregroundStyle(NoopHTMLColor.ink)
                                Text(family.detail.noopLocalized)
                                    .font(NoopHTMLFont.sans(NoopType.caption))
                                    .foregroundStyle(NoopQuietInk())
                                    .lineSpacing(2.7)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            if family.isNew {
                                Text("new")
                                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                                    .noopCapsTracking(0.9)
                                    .textCase(String.noopHasCaps ? .uppercase : nil)
                                    .foregroundStyle(NoopHTMLColor.blueLight)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .stroke(NoopHTMLColor.blue.opacity(0.4), lineWidth: 0.5)
                                    )
                            }
                        }
                        .padding(.vertical, 12)
                        .frame(minHeight: 56)
                    }
                }
                .padding(.horizontal, NoopSpace.cardPadding)
                .padding(.vertical, 6)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .stroke(Color.white.opacity(0.06), lineWidth: 0.5)
                )

                Text("Long-press your Home Screen, tap the +, and search Aura. Every one of them reads the last sync — none of them starts one on its own, and none of them shows a figure the app itself would withhold.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .lineSpacing(4)
                    .padding(.horizontal, 2)
            }
        }
    }

}
