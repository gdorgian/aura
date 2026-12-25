import Foundation
import SwiftUI
import UIKit
import UserNotifications
import PhotosUI
import AVFoundation
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: Zones

extension NoopAct5Screens {

    func anchorCard(value: String, title: String, copy: String) -> some View {
        NoopHTMLCard(radius: 20, padding: 16) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value.noopLocalized).font(NoopHTMLFont.outfit(NoopType.title2, weight: .light)).tracking(-0.8)
                    Text("bpm").font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                }
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                if !copy.isEmpty {
                    Text(copy.noopLocalized).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(Color(hex: 0x7F8A85)).lineSpacing(2)
                }
            }
        }
    }

    static let zones: [NoopA5Zone] = [
        .init(name: "Resting", range: "40–62", percent: "22–33% of your maximum", lower: "40 bpm", progress: 0.22, color: Color(hex: 0x3E6C86), use: "Sitting, sleeping, standing in a queue. Nothing to train here — it is the floor the other four are measured from."),
        .init(name: "Easy", range: "62–96", percent: "33–52% of your maximum", lower: "62 bpm", progress: 0.33, color: Color(hex: 0x4FB8E8), use: "Walking, gentle riding, most of a long day. The zone that built almost all of your capacity this year."),
        .init(name: "Steady", range: "96–128", percent: "52–69% of your maximum", lower: "96 bpm", progress: 0.52, color: NoopHTMLColor.blue, use: "Conversation pace with effort behind it. Where the recommended sessions live and where the hours should go."),
        .init(name: "Hard", range: "128–152", percent: "69–82% of your maximum", lower: "128 bpm", progress: 0.69, color: Self.warm, use: "Hills, the last ten minutes, an interval you can hold for a few minutes. Costs a day of recovery."),
        .init(name: "All out", range: "152–186", percent: "82–100% of your maximum", lower: "152 bpm", progress: 0.82, color: NoopHTMLColor.amber, use: "A minute at a time, no more. Nine of these in six months is about right for you.")
    ]
}

struct NoopA5Zone {
    let name: String
    let range: String
    let percent: String
    let lower: String
    let progress: Double
    let color: Color
    let use: String
}
