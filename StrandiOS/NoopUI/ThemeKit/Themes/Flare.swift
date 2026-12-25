extension NoopThemeRecipe {
    /// Graphite cards on black, rings of glowing threads, and a lake behind Today. Blue is only ever something to press.
    static let flare = NoopThemeRecipe(
        id: "flare",
        name: Name(en: "Flare", de: "Flare", es: "Flare", ka: "ფლეარი", ru: "Флэр"),
        page: Page(foot: 0x000000, today: 0x0A0D13, sleep: 0x000000, recovery: 0x000000, strain: 0x000000, other: 0x000000, scene: .lake),
        card: Card(fill: 0x161617, raised: 0x2C2C30, rim: 0, corner: 22, quiet: 0xAEAEB6),
        tones: Tones(night: 0x8474F6, energy: 0x30D158, heart: 0xFF4F78, breath: 0x41C8DE, move: 0xFF9138, body: 0xD8C3A0, neutral: 0xC8C8CE,
                     signal: 0x41C8DE),
        // Food is one orange; its three macros are steps of it.
        intake: Intake(water: 0x8FC4FF, food: 0xFF9138, protein: 0xFF9138, carbs: 0xFFC48F, fat: 0xD0743A, caffeine: 0xD8C3A0, supplements: 0xD8C3A0),
        // Green, yellow and red are how good it is, on every card.
        scores: Scores(low: 0xFF5247, medium: 0xF2CE1B, high: 0x30D158, sleep: 0x8474F6, strain: 0xFF9138, signal: true),
        words: Scores(low: 0xFF8A80, medium: 0xFFDD55, high: 0x7FE5B0, sleep: 0xB3A9FF, strain: 0xFFAC74),
        stages: Stages(awake: 0x9A9AA2, light: 0x9C96FF, rem: 0xC66BF5, deep: 0x605CE6),
        ring: Ring(style: .threads, page: 160, track: 0x303032, range: 0x8A5230, outer: false, white: true, scale: false),
        figures: .plain,
        titles: .signed,
        bars: Bars(height: 6, marker: 0, zone: 0x26343D),
        header: .panel,
        trends: .lines,
        ages: .ring,
        stress: Stress(low: 0x30D158, medium: 0xF2CE1B, high: 0xFF5247),
        night: .joined,
        selected: 0x4AA3FF,
        tab: .named,
        tabPill: 0x101013,
        button: 0x0A6BDB,
        bar: 0x2E2F33,
        settings: Settings(on: 0x30D158, tinted: true))
}
