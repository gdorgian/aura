import Foundation
import SwiftUI
import UIKit
import UserNotifications
import PhotosUI
import AVFoundation
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: Sheets

extension NoopAct5Screens {
    /// Each sheet keeps the size and close action it had when it had its own switch.
    @ViewBuilder func sheetContent(_ which: Sheet) -> some View {
        switch which {
        case .sveaTalk:
            NoopSveaTalkSheet(close: { sheet = nil }).noopSheet([.large])
        case .deletedSleep:
            NoopDeletedSleepScreen(repo: model.repo, reanalyze: {
                await model.intelligence.analyzeRecent()
                await model.repo.refresh()
            }, close: { sheet = nil })
            .noopSheet([.large])
        case .logItem:
            NoopLogItemPicker(selected: behavior.doubleTapLogItem, pick: { behavior.doubleTapLogItem = $0 },
                              close: { sheet = nil })
            .noopSheet([.large])
        case .hevy: NoopHevyScreen().noopSheet()
        case .strava: NoopStravaScreen().noopSheet()
        case .intervals: NoopIntervalsScreen().noopSheet()
        case .routePrivacy: NoopRoutePrivacyScreen().noopSheet()
        case .voicePicker: NoopVoicePicker().noopSheet()
        case .gymKit: NoopGymKitSheet().noopSheet([.large])
        case .releaseNotes:
            WhatsNewView(presentation: .bell, onClose: { sheet = nil }, onFind: { route in
                sheet = nil
                NoopSheetExit.then { navigation.push(route) }
            })
            .noopSheet()
        case .coffee: NoopGetCoffeeSheet { sheet = nil }.noopSheet()
        case .sleepReport:
            NoopDeveloperReportSheet(repo: model.repo, live: live, close: { sheet = nil }, openStorage: {
                sheet = nil
                NoopSheetExit.then { navigation.enter(.storage, from: .settingsData) }
            })
            .noopSheet([.large])
        case .doctorReport:
            NoopDoctorReportSheet(repo: model.repo, close: { sheet = nil }).noopSheet([.large])
        case .terms: NoopTermsReader { sheet = nil }.noopSheet()
        case .soberNotices: NoopSoberNoticesSheet { sheet = nil }
        case .shadowChecks: NoopShadowChecksSheet { sheet = nil }.noopSheet([.large])
        case .beatRhythm: NoopBeatRhythmSheet(repo: model.repo) { sheet = nil }.noopSheet([.large])
        case .guides:
            NoopGuidesSheet { guide in
                sheet = nil
                // Once the sheet is down: the + sheet, or Today with the lesson's control lit.
                NoopSheetExit.then { NoopGuideCenter.shared.open(guide, navigation: navigation) }
            }
            .noopSheet([.large])
        case .thanks: NoopThanksSheet { sheet = nil }.noopSheet()
        case .aiAgreement:
            NoopAIAgreementSheet(agree: { agreeToCompanion(includeSensitive: $0) }, decline: { sheet = nil })
        case .sleepNeed:
            // The estimate is read as the sheet is built. Kept in state and set beside `sheet`, it was still nil
            // when this closure first ran, and the sheet came up empty.
            NoopSleepNeedSheet(estimate: NoopSleepNeedSheet.readEstimate(days: model.repo.days),
                               chosen: SleepNeedPrefs.userMinutes().map { Int($0) },
                               pick: { if $0 != sleepNeedUserMinutes { setSleepNeed($0) } }, close: { sheet = nil })
                .noopFloatingSheet(height: NoopSleepNeedSheet.height)
        }
    }
}
