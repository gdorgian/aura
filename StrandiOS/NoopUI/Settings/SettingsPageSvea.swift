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
    func sveaSections(tint: Color) -> [NoopSettingsSection] {
        // The coach in its violet, Biscuit in his toasted orange.
        let biscuit = Color(hex: 0xF0965A)
        let companionDetail = "A coach that reads your data, with a model you choose. Off, nothing talks to a model."
        let companion = NoopSettingsItem(id: "ai-companion", title: "AI companion", detail: companionDetail,
                                         keywords: "ai svea coach opt in off", hasIcon: true) {
            AnyView(aiSwitchRow("AI companion", detail: companionDetail,
                                isOn: companionOn, tint: tint, symbol: NoopSettingsGlyph.chat.rawValue) {
                if companionOn { setCompanion(false) } else { sheet = .aiAgreement }
            })
        }
        guard companionOn else { return [NoopSettingsSection(items: [companion])] }
        let biscuitDetail = "A face for the coach, in the tab bar. Still being finished."
        let biscuitSwitch = NoopSettingsItem(id: "ai-biscuit", title: "Biscuit (beta)", detail: biscuitDetail,
                                             keywords: "biscuit companion character beta svea", hasIcon: true) {
            AnyView(aiSwitchRow("Biscuit (beta)", detail: biscuitDetail,
                                isOn: biscuitOn, tint: biscuit, symbol: NoopSettingsTile.biscuitFace) {
                biscuitOn.toggle()
                NoopCompanionPublish.publish(trainedToday: false)
            })
        }
        // The ghost row keeps its title and menu; its line here says what a ghost chat leaves behind.
        let ghost = ghostChatsItem(tint: tint)
        let ghostItem = NoopSettingsItem(id: ghost.id, title: ghost.title, detail: "Nothing is kept from a ghost chat",
                                         keywords: ghost.keywords + " svea", hasIcon: ghost.hasIcon, row: ghost.row)
        let momentsDetail = "its Today notes as notifications: morning, after a workout, evening"
        let readerDetail = "\(AuraPack.logReader.detail) · \(AuraPack.logReader.sizeText) download"
        let reader = NoopSettingsItem(id: "ai-log-reader", title: AuraPack.logReader.title, detail: readerDetail,
                                      keywords: "log reader model download on device ai", hasIcon: true) {
            AnyView(settingsSwitchLine(AuraPack.logReader.title, detail: readerDetail, symbol: NoopSettingsGlyph.reader.rawValue, tint: tint) {
                AuraPackStatus(download: AuraDownloads.shared.logReader)
            })
        }
        return [NoopSettingsSection(items: [companion, reader]), NoopSettingsSection(items: [
            linkItem(tint, "svea-provider", "Provider and key", "which model answers, with your own key", symbol: NoopSettingsGlyph.key.rawValue,
                     keywords: "model anthropic openai api key coach ai") { navigation.push(.setup) },
            linkItem(tint, "svea-consent", "What it may read", "purpose by purpose, revocable", symbol: NoopSettingsGlyph.shield.rawValue,
                     keywords: "consent privacy permissions svea") { navigation.push(.consent) },
            linkItem(tint, "svea-memory", "Memory", "what it keeps between conversations", symbol: NoopSettingsGlyph.memory.rawValue,
                     keywords: "remember forget conversations svea") { navigation.push(.memory) },
            ghostItem,
            linkItem(tint, "svea-talk", "How it talks", "personality, length and your own instructions",
                     symbol: NoopSettingsGlyph.speech.rawValue, value: coach.persona.title,
                     keywords: "personality persona tone length verbosity emoji instructions prompt style svea") { sheet = .sveaTalk },
            NoopSettingsItem(id: "svea-summaries", title: "Summarise finished chats",
                             detail: "a cheap model sums up each chat you leave, with your key, so a new chat knows the days before",
                             keywords: "summary summaries remember memory chats cheap model", hasIcon: true) {
                AnyView(aiSwitchRow("Summarise finished chats",
                                    detail: "a cheap model sums up each chat you leave, with your key, so a new chat knows the days before",
                                    isOn: coach.autoSummarize, tint: tint, symbol: NoopSettingsGlyph.summary.rawValue) {
                    coach.autoSummarize.toggle()
                })
            },
            NoopSettingsItem(id: "svea-moments", title: "Tell me at these moments", detail: momentsDetail,
                             keywords: "notifications notify proactive moments today alerts svea", hasIcon: true) {
                AnyView(aiSwitchRow("Tell me at these moments", detail: momentsDetail,
                                    isOn: sveaMomentNotifications, tint: tint, symbol: NoopSettingsGlyph.alerts.rawValue) {
                    sveaMomentNotifications.toggle()
                })
            }
        ]),
        NoopSettingsSection(title: "Biscuit", items: !biscuitOn ? [biscuitSwitch] : [
            biscuitSwitch,
            linkItem(biscuit, "biscuit-style", "Make it yours", "name, coat, outfits, temper and haptics", symbol: NoopSettingsGlyph.palette.rawValue,
                     keywords: "biscuit companion name colour color coat toasted outfit hat temper lively haptics customize") {
                navigation.push(.biscuitStyle)
            }
        ])]
    }
}
