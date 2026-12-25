extension NoopThemeRecipe {
    /// Dark green cards with soft corners, small thin rings on them and small coloured capitals.
    static let forest = NoopThemeRecipe(
        id: "forest",
        name: Name(en: "Forest", de: "Wald", es: "Bosque", ka: "ტყე", ru: "Лес"),
        page: Page(foot: 0x091616, today: 0x091616, sleep: 0x091616, recovery: 0x091616, strain: 0x091616, other: 0x091616),
        card: Card(fill: 0x122322, raised: 0x263836, rim: 0.055, corner: 26, wash: 0.13, quiet: 0x93A39D),
        tones: Tones(night: 0xBCB6FF, energy: 0xFC9331, heart: 0xA6EFC4, breath: 0x98DAF0, move: 0x7383FB, body: 0x7DCBF7, neutral: 0xB6C4BF,
                     figures: .rows),
        // Recovery keeps Aura's green, yellow and red.
        scores: Scores(sleep: 0xBCB6FF, strain: 0x7383FB),
        stages: Stages(awake: 0x748A82, light: 0x8D89BD, rem: 0x98DAF0, deep: 0xBCB6FF),
        ring: Ring(width: 0.061, track: 0x283636, range: 0x677A77, bar: 6),
        figures: .bold,
        titles: .toned,
        header: .cards,
        night: .lanes,
        selected: 0xA6EFC4)
}
