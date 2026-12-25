extension NoopThemeRecipe {
    /// Black, a slate panel with the day in a sentence, and every bar and chart poured from sand.
    static let grain = NoopThemeRecipe(
        id: "grain",
        name: Name(en: "Grain", de: "Korn", es: "Grano", ka: "მარცვალი", ru: "Песок"),
        page: Page(foot: 0x000000, today: 0x000000, sleep: 0x000000, recovery: 0x000000, strain: 0x000000, other: 0x000000,
                   top: Top(fill: 0x1A1A1A, light: 0x50535F)),
        card: Card(fill: 0x131313, raised: 0x1F1F1F, rim: 0.14, corner: 28, quiet: 0x8E8E92, open: true),
        // Violet is sleep, blue strain, sand food; anything else says nothing and is white.
        tones: Tones(night: 0xB6A6FD, energy: 0xE6E6E6, heart: 0xE6E6E6, breath: 0xE6E6E6, move: 0x79B2EE, body: 0xE6E6E6, neutral: 0xE6E6E6),
        // Green, yellow and red are how good it is.
        scores: Scores(low: 0xEE6385, medium: 0xF2CE5C, high: 0x6DCB6E, sleep: 0xB6A6FD, strain: 0x79B2EE, signal: true),
        stages: Stages(awake: 0xFFFFFF, light: 0x9B86F0, rem: 0xD6CCFF, deep: 0x8250C8),
        ring: Ring(track: 0x2B2B2B, range: 0x6E6E6E, white: true, bar: 1),
        figures: .rounded,
        titles: .page,
        header: .sentence,
        ages: .band,
        stress: Stress(low: 0xFFFFFF, medium: 0xF2CE5C, high: 0xEE6385),
        night: .stream,
        selected: 0xFFFFFF,
        tab: .apart,
        bar: 0x1F1F1F,
        controlFill: 0x2B2B2B,
        sand: Sand(low: Shade(from: 0xE05C7E, to: 0xE05C7E), medium: Shade(from: 0xEBC85A, to: 0xEBC85A), high: Shade(from: 0x6BC46C, to: 0x6BC46C),
                   sleep: Shade(from: 0xB373E2, to: 0x6F40B8), strain: Shade(from: 0x74B6E0, to: 0x4C80D0), food: Shade(from: 0xEAD2AA, to: 0xCBAC7C),
                   plain: Shade(from: 0xE6E6E6, to: 0xB8B8B8), fresh: Shade(from: 0x84D49A, to: 0x84D49A)))
}
