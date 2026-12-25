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
    func aboutSections(tint: Color) -> [NoopSettingsSection] {
        return [
            NoopSettingsSection(title: "Aura", items: [
                lineItem(tint, "about-whats-new", "What’s new", "every new thing, and where to find it", symbol: NoopSettingsGlyph.gift.rawValue, value: currentChangelogDisplayVersion,
                         keywords: "release notes changelog") { sheet = .releaseNotes },
                lineItem(NoopHTMLColor.warm, "about-guides", "Guides", "everything Aura teaches, each opened again", symbol: NoopSettingsGlyph.guides.rawValue,
                         keywords: "guides tips help how to show where tour learn") { sheet = .guides },
                lineItem(tint, "about-how", "How Aura works", "how sleep is sorted, how the scores build, and where your data goes", symbol: NoopSettingsGlyph.gear.rawValue,
                         // What Aura records joined this page (12 Dec 2026); its words find it here.
                         keywords: "scoring explained method privacy what aura records recorded collected permissions servers sold advertising where it lives") { navigation.push(.howItWorks) },
                lineItem(tint, "about-limitations", "Strap limitations", "4.0 against 5.0 against MG: what each band can read", symbol: NoopSettingsPage.strap.symbol,
                         keywords: "4.0 5.0 mg capabilities what works") { navigation.push(.limitations) },
                lineItem(NoopHTMLColor.blue, "about-updates", "Updates", "check for a new version, betas, and where downloads go", symbol: NoopSettingsPage.updates.symbol,
                         keywords: "version release new update check beta channel download folder ipa") { navigation.push(.settingsUpdates) }
            ]),
            NoopSettingsSection(title: "Community", items: [
                lineItem(Color(hex: 0x8C9EFF), "about-discord", "Discord", "the community: questions, logs and ideas", symbol: NoopSettingsGlyph.chat.rawValue,
                         keywords: "community chat help server noop discord") { UIApplication.shared.open(NoopAuraLinks.discord) },
                lineItem(Color(hex: 0x1DA1F2), "about-x", "@Busy__K", "what is being built next, as it happens", symbol: "at", asset: "TwitterBird",
                         keywords: "twitter x maker developer follow") { UIApplication.shared.open(NoopAuraLinks.x) },
                NoopSettingsItem(id: "about-share", title: "Share Aura", detail: "send the download page to a friend",
                                 keywords: "share invite friend download") {
                    AnyView(ShareLink(item: NoopAuraLinks.releases) {
                        settingsLine("Share Aura", symbol: NoopSettingsGlyph.share.rawValue, tint: NoopHTMLColor.blue) {}
                            .allowsHitTesting(false)
                    })
                },
                lineItem(NoopHTMLColor.warm, "about-ideas", "Feature requests", "write to us; Mail opens with it addressed", symbol: NoopSettingsGlyph.bulb.rawValue,
                         keywords: "idea request suggest email mail write feature") {
                    NoopReportMail.featureRequest {
                        UIPasteboard.general.string = NoopReportMail.address
                        actionNotice = String(localized: "No mail app opened on this phone. Our address, \(NoopReportMail.address), is copied: paste it into any mail.")
                    }
                },
                lineItem(NoopHTMLColor.blush, "about-bugs", "Bug reports", "on GitHub, with a log if you can", symbol: NoopSettingsGlyph.bug.rawValue,
                         keywords: "bug issue broken report github") { UIApplication.shared.open(NoopAuraLinks.issues) }
            ]),
            // The Lab left the hub: its page is Developer tools, one tap from here, with the
            // bug-report files (support file, sleep report, this phone's details, the strap log).
            NoopSettingsSection(items: [
                lineItem(NoopSettingsPage.lab.tint, "about-dev", "Developer tools", "files for a bug report, and switches for testing",
                         symbol: NoopSettingsPage.lab.symbol, keywords: "lab developer tools experiments probes r22 ecg raw frames spo2 biscuit support file sleep report strap log phone details diagnostics bug") {
                    navigation.push(.lab)
                }
            ]),
            NoopSettingsSection(title: "Legal and credits", items: [
                lineItem(Color(hex: 0x6F8FAF), "about-terms", "Terms & Privacy", "what you agreed to, to read any time", symbol: NoopSettingsGlyph.document.rawValue,
                         keywords: "terms privacy legal agreement") { sheet = .terms },
                lineItem(NoopHTMLColor.green, "about-thanks", "Thanks to", "everyone whose work is in Aura", symbol: NoopSettingsGlyph.smile.rawValue,
                         keywords: "thanks contributors credits people ryanbr upstream noop my-whoop goose") { sheet = .thanks }
            ])
        ]
    }
}
