import SwiftUI
import WidgetKit
import Biscuit
import StrandFitness

/// Leaves the mood widget and the won widgets what they read: the day's facts, the wear streak and the road to
/// its next chest, and drawn pictures of Biscuit in the outfit worn, the flame kept and the next chest. Pictures
/// are drawn again only when one of those changes.
@MainActor
enum NoopCompanionPublish {
    private static let signatureKey = "noop.widget.companion.pictures"

    static func publish(trainedToday: Bool, now: Date = Date()) {
        let store = NoopGoalsStore.shared
        let progress = NoopProgressStore.shared
        let training = store.streaksOn ? store.streak : nil
        let previous = WidgetCompanion.load()
        let days = progress.streakDays
        let chest = progress.nextChest
        let trained = trainedToday || training?.todayCover == .trained
        let companion = WidgetCompanion(
            streaksOn: progress.wear != nil,
            streakDays: days,
            legStart: chest.map { _ in ProgressRules.rungs(through: days).last ?? 0 },
            legTarget: chest?.rung,
            trainedOn: trained ? WidgetCompanion.today(previous?.trainedOn, now: now) : previous?.trainedOn,
            restOn: training?.todayCover == .earnedRest
                ? WidgetCompanion.today(previous?.restOn, now: now) : previous?.restOn,
            milestoneOn: progress.rungReached(on: now) != nil
                ? WidgetCompanion.today(previous?.milestoneOn, now: now) : previous?.milestoneOn,
            ownsFire: store.owned.contains("widget-fire"),
            ownsRoad: store.owned.contains("widget-road"),
            biscuitOn: NoopAISwitches.biscuitOn,
            atRisk: progress.streakAtRisk,
            atRiskOn: progress.streakAtRisk ? Calendar.current.startOfDay(for: now) : nil)
        let wrote = companion.saveIfChanged()
        let drew = drawPictures(chest: chest.flatMap { ProgressRules.chest(forRung: $0.rung) } ?? .rare)
        if wrote || drew {
            for kind in WidgetCompanion.kinds { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
        }
    }

    private static func drawPictures(chest tier: RewardChest.Tier) -> Bool {
        let face = UserDefaults.standard.string(forKey: NoopCollectible.faceKey) ?? ""
        let flame = UserDefaults.standard.string(forKey: NoopFlameSkin.storageKey) ?? NoopFlameSkin.ember.id
        let eyes = NoopBiscuitStyle.shared.eyes
        // `v2`: the chest colours became the app's one rarity set (17 Dec 2026), so pictures drawn before are redrawn.
        // `v4`: both eyes the same in every face.
        // `v5`: the chest became the box the opening draws.
        let signature = "v5|\(face)|\(flame)|\(tier.rawValue)|\(eyes.rawValue)"
        guard UserDefaults.standard.string(forKey: signatureKey) != signature else { return false }
        let outfits = NoopCollectible.outfit(forFace: face).map { Set([$0]) } ?? []
        for mood in BiscuitMood.allCases where WidgetCompanion.moods.contains(mood.rawValue) {
            write(BiscuitStillView(mood: mood, outfits: outfits, eyes: eyes).frame(width: 160, height: 160), as: mood.rawValue)
        }
        write(NoopTierFlame(skin: NoopFlameSkin.named(flame), size: 130).frame(width: 180, height: 180), as: "flame")
        write(NoopChestArt(tier: tier, size: 120).frame(width: 120, height: 120), as: "chest")
        UserDefaults.standard.set(signature, forKey: signatureKey)
        return true
    }

    private static func write(_ view: some View, as name: String) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        renderer.isOpaque = false
        guard let url = WidgetCompanion.pictureURL(name), let data = renderer.uiImage?.pngData() else { return }
        try? data.write(to: url, options: .atomic)
    }
}
