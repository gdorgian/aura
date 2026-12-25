extension NoopThemeRecipe {
    /// Thin rings and narrow white figures on slate cards.
    static let halo = NoopThemeRecipe(
        id: "halo",
        name: Name(en: "Halo", de: "Halo", es: "Halo", ka: "ჰალო", ru: "Гало"),
        page: Page(foot: 0x0F1119, today: 0x1D2337, sleep: 0x302A54, recovery: 0x393A40, strain: 0x18284E, other: 0x282B3C,
                   panel: 0x12141C),
        card: Card(fill: 0x1D202C, raised: 0x2A2D3C, rim: 0, corner: 16, quiet: 0xA3A9BA),
        tones: Tones(night: 0xCFC4FF, energy: 0x3FCFA6, heart: 0xE58CA0, breath: 0x68CDBB, move: 0x5F97FF, body: 0xA9C2FF, neutral: 0xC6CAD7),
        // Medium is grey: neither good nor bad.
        scores: Scores(low: 0xF2CE7C, medium: 0x838EA6, high: 0x3FCFA6, sleep: 0xCFC4FF, strain: 0x5F97FF),
        stages: Stages(awake: 0xF1F1F7, light: 0xBBA9F3, rem: 0x68CDBB, deep: 0x7D62DC),
        ring: Ring(width: 0.065, page: 182, track: 0x353A4B, range: 0x878DA3),
        figures: .narrow,
        titles: .sentence,
        trends: .tiles,
        selected: 0xFFFFFF,
        tab: .plain,
        settings: Settings(on: 0xA9C4FF, tinted: true))
}
