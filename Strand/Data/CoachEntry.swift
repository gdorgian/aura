import SwiftUI

/// The master availability switch for the AI Coach.
///
/// This is deliberately separate from `CoachEntryPrefs`: those preferences only arrange entry points on
/// Today, whereas this switch turns the Coach feature itself on or off. A new installation starts off —
/// until a person has deliberately connected a provider and chosen to use the feature, the app should
/// neither advertise a dead chat button nor generate coach work in the background. Turning it off hides
/// all Coach entry points but keeps the locally stored chats, preferences and data intact for a later
/// re-enable.
enum CoachFeaturePrefs {
    static let enabledKey = "coach.featureEnabled"

    /// Absent key means a fresh install, where the Coach is intentionally inactive by default.
    static var isEnabled: Bool { isEnabled(defaults: .standard) }

    /// Dependency-injected form keeps the fresh-install default testable without touching a person's
    /// real settings.
    static func isEnabled(defaults: UserDefaults) -> Bool {
        #if os(iOS)
        // Aura's one switch. What she may do on her own is still chosen in Settings, AI.
        if defaults.bool(forKey: "noop.ai.companion") { return true }
        #endif
        return defaults.object(forKey: enabledKey) == nil
            ? false
            : defaults.bool(forKey: enabledKey)
    }
}

/// How the user reaches the Coach from the home surfaces — three INDEPENDENT entry points, each its own
/// on/off switch. Replaces the old three-way `card`/`button`/`both` picker (`CoachEntryMode`), which could
/// only express "row XOR button XOR both" and had no room for the Liquid header-icon entry added later —
/// a user who wanted the banner AND the header icon AND the floating button simultaneously had no way to
/// say so. The user picked in the old Coach settings; `CoachTodayRow` / the Liquid coach
/// banner, `LiquidTodayView`'s header icon, and `CoachFloatingButton` each read their own key directly.
enum CoachEntryPrefs {
    /// Full-width row on Today — `CoachTodayRow` on classic, the Liquid-styled coach banner on Liquid.
    /// Both render as the reorderable `TodaySection.coach` (see `TodayLayoutPrefs`), so its POSITION is
    /// controlled by the Arrange sheet, not by a setting here — this key only turns it on/off.
    static let bannerKey = "coach.entry.banner"
    /// Compact avatar/sparkle button in Liquid Today's header icon cluster. No classic-Today counterpart —
    /// classic has no such header slot, so only `LiquidTodayView` reads this key.
    static let headerIconKey = "coach.entry.headerIcon"
    /// The draggable floating Coach button (`CoachFloatingButton`), mounted app-wide by `RootTabView`,
    /// iOS only.
    static let floatingButtonKey = "coach.entry.floatingButton"

    /// The retired three-way picker's storage key (`card` / `button` / `both`). Read ONLY by
    /// `migrateIfNeeded()` below, never by a live surface.
    private static let legacyModeKey = "coach.entryMode"

    /// One-time migration off the retired card/button/both picker: preserves what an existing install
    /// already had for the header icon and the floating button, and turns the (new) banner on
    /// unconditionally — it's a brand-new capability on Liquid Today, and was already effectively on for
    /// classic Today (whose banner, `CoachTodayRow`, used to be gated by the SAME "card" bit the header
    /// icon now reads independently). A user who had explicitly turned that bit off will see their classic
    /// banner once more after updating, and can hide it again with the new, more precise `bannerKey`
    /// toggle. No-ops once the three new keys exist (call it as often as you like, from any reader's init).
    static func migrateIfNeeded(defaults: UserDefaults = .standard) {
        guard let legacy = defaults.string(forKey: legacyModeKey),
              defaults.object(forKey: bannerKey) == nil,
              defaults.object(forKey: headerIconKey) == nil,
              defaults.object(forKey: floatingButtonKey) == nil else { return }
        let showedCard = legacy == "card" || legacy == "both"
        let showedButton = legacy == "button" || legacy == "both"
        defaults.set(true, forKey: bannerKey)
        defaults.set(showedCard, forKey: headerIconKey)
        defaults.set(showedButton, forKey: floatingButtonKey)
    }
}

#if os(iOS)
#endif
