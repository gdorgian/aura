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
    func updatesSections(tint: Color) -> [NoopSettingsSection] {
        return [NoopSettingsSection(items: [
            NoopSettingsItem(id: "updates", title: "Updates", detail: "check for a new version, betas, and where downloads go",
                             keywords: "version release new update check beta channel download folder ipa",
                             focusable: false) { AnyView(EmptyView()) }
        ])]
    }
}
