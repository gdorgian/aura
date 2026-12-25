extension NoopThemeRecipe {
    /// Fields of fine dots on black. It draws the cards of Aura's own theme Glance (`NoopHeroFamily.glance`), whose
    /// headers and place in the picker are its own, so it is not in `all`.
    static let glance = NoopThemeRecipe(
        id: "glance",
        name: Name(en: "Glance", de: "Überblick", es: "Vistazo", ka: "მზერა", ru: "Взгляд"),
        page: Page(foot: 0x000000, today: 0x000000, sleep: 0x000000, recovery: 0x000000, strain: 0x000000, other: 0x000000),
        card: Card(fill: 0x0D0D0D, raised: 0x1F1F1F, rim: 0.07, corner: 22, quiet: 0xABB3AE),
        // One colour, one meaning: sleep is periwinkle, strain blue, the verdicts green, yellow and red, all else white.
        tones: Tones(night: 0x9AA5FF, energy: 0xFFFFFF, heart: 0xFFFFFF, breath: 0xFFFFFF, move: 0xFFFFFF, body: 0xFFFFFF, neutral: 0xFFFFFF),
        scores: Scores(sleep: 0x9AA5FF, strain: 0x8FD3F5),
        stages: Stages(awake: 0xFFFFFF, light: 0x9AA5FF, rem: 0xC9CFFF, deep: 0x6F7BFF),
        ring: Ring(width: 0.05, track: 0x333333, range: 0x7A7A7A),
        figures: .thin,
        titles: .sentence,
        bars: Bars(marker: 12.6),
        night: .lanes,
        selected: 0xFFFFFF,
        tab: .inset,
        bar: 0x242424,
        settings: Settings(on: 0x5BF0A6),
        style: Style(marks: .dots, controls: .filled, words: .spaced, rows: .opening, line: 0x262626, pill: 0x3C6076))
}
