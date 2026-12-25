extension NoopThemeRecipe {
    /// Slate cards on near black, a green light from the top edge and thick rings that glow.
    static let volt = NoopThemeRecipe(
        id: "volt",
        name: Name(en: "Volt", de: "Volt", es: "Volt", ka: "ვოლტი", ru: "Вольт"),
        page: Page(foot: 0x090C10, today: 0x090C10, sleep: 0x090C10, recovery: 0x090C10, strain: 0x090C10, other: 0x090C10, light: 0x1EE084),
        card: Card(fill: 0x1A2028, raised: 0x262E38, rim: 0.13, corner: 12, quiet: 0x9AA6B3),
        // Orange is strain and what feeds it, green recovery; a plain reading says nothing and stays pale.
        tones: Tones(night: 0x9A86FF, energy: 0x1EE084, heart: 0xDCE6F0, breath: 0xDCE6F0, move: 0xFF8A1E, body: 0x4C9DFF, neutral: 0xDCE6F0,
                     coach: 0x3FD6EA),
        // Green, yellow and red are how good it is, on every card.
        scores: Scores(low: 0xFF5C66, medium: 0xFFD541, high: 0x1EE084, sleep: 0x9A86FF, strain: 0xFF8A1E, signal: true),
        stages: Stages(awake: 0x8D99A6, light: 0x6F62CC, rem: 0xCFC5FF, deep: 0x9A86FF),
        ring: Ring(width: 0.1, large: 0.88, page: 236, track: 0x2D3641, range: 0x8A5A2C, glow: 1, reach: 1, label: true, inside: true, bar: 5),
        figures: .bold,
        titles: .white,
        bars: Bars(height: 7, marker: 0, zone: 0x1C4636),
        ages: .ring,
        night: .lanes,
        selected: 0x1EE084,
        tab: .solid,
        bar: 0x11161C,
        barWide: true,
        lit: true,
        settings: Settings(on: 0x1EE084))
}
