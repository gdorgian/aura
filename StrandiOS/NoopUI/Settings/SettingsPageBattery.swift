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
    func batterySections(tint: Color) -> [NoopSettingsSection] {
        return [NoopSettingsSection(items: [
            NoopSettingsItem(id: "battery", title: "Phone battery and heat", detail: "what Aura costs the phone, and easing off when it is warm",
                             keywords: "battery heat hot warm temperature thermal low power energy drain cpu usage ease off",
                             focusable: false) { AnyView(EmptyView()) },
            // The page's one switch, so search finds it (12 Dec 2026). The page is drawn on its own, so nothing to focus.
            NoopSettingsItem(id: "battery-ease-off", title: "Ease off when warm",
                             detail: "syncing spaces out and scoring waits while the phone is hot or in Low Power Mode",
                             keywords: "ease off warm hot heat thermal low power slow down delay sync scoring",
                             focusable: false) { AnyView(EmptyView()) },
        ])]
    }
}
