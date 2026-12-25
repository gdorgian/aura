extension NoopThemeRecipe {
    /// Warm near black, white narrow figures, and bars that fill up to a ring. Orange is only ever something to press.
    static let clay = NoopThemeRecipe(
        id: "clay",
        name: Name(en: "Clay", de: "Ton", es: "Arcilla", ka: "თიხა", ru: "Глина"),
        page: Page(foot: 0x0B0A09, today: 0x0B0A09, sleep: 0x0B0A09, recovery: 0x0B0A09, strain: 0x0B0A09, other: 0x0B0A09),
        card: Card(fill: 0x121110, raised: 0x2E2C2A, rim: 0.1, corner: 24, quiet: 0xA19D99),
        // Water, the heart and a plain reading stay the colour of bone.
        tones: Tones(night: 0xA4A3F1, energy: 0x88D1A4, heart: 0xE6DDD0, breath: 0xE6DDD0, move: 0x7CBCFF, body: 0xE6DDD0, neutral: 0xC8C5C2),
        scores: Scores(low: 0xEE5F5B, medium: 0xF2C27E, high: 0x28C989, sleep: 0xA4A3F1, strain: 0x4AA3FF),
        stages: Stages(awake: 0x9A9590, light: 0xA4A3F1, rem: 0xD9D8FC, deep: 0x7371DE),
        ring: Ring(width: 0.074, large: 0.946, page: 200, track: 0x1E1D1C, range: 0x35597F, outer: false, white: true, scale: false, bar: 6),
        figures: .condensed,
        titles: .page,
        bars: Bars(height: 12, marker: 28, ringed: true, halo: 38, filled: true, inline: true, normal: 0x88D1A4),
        ages: .figure,
        stress: Stress(low: 0x7FB7E8, medium: 0xF2C27E, high: 0xF08A5C),
        night: .tracks,
        selected: 0xFB7336,
        tab: .named,
        bar: 0x121110,
        settings: Settings(on: 0x28C989))
}
