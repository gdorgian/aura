extension NoopThemeRecipe {
    /// Mountains by the hour behind Today, slate cards, serif cream figures and scores that stand as a liquid in a glass.
    /// Mint is only ever something to press, or where you are.
    static let summit = NoopThemeRecipe(
        id: "summit",
        name: Name(en: "Summit", de: "Gipfel", es: "Cumbre", ka: "მწვერვალი", ru: "Вершина"),
        page: Page(foot: 0x121F26, today: 0x2A435A, sleep: 0x2A435A, recovery: 0x2A435A, strain: 0x2A435A, other: 0x2A435A, scene: .mountains,
                   red: 0xFF9489, blue: 0x59BDF2),
        card: Card(fill: 0x1D2931, raised: 0x273640, rim: 0.1, corner: 28, quiet: 0xB9C4CB, ink: 0xF7F1E6),
        tones: Tones(night: 0xB5A6FA, energy: 0xF5AD62, heart: 0xF693AB, breath: 0x62CBEA, move: 0x74A7FF, body: 0x62CBEA, neutral: 0xB9C4CB,
                     food: 0xF5AD62, weight: 0xD9CBB0),
        scores: Scores(low: 0xFF8078, medium: 0xF2C75C, high: 0x43D08F, sleep: 0xB5A6FA, strain: 0x74A7FF, signal: true),
        stages: Stages(awake: 0x8FA0AB, light: 0x9E95EC, rem: 0xD8D2FD, deep: 0x7C63E8),
        ring: Ring(style: .glass, page: 168, track: 0x31414C, range: 0x52636F),
        figures: .serif,
        trends: .tiles,
        tile: .lit,
        vitals: .nights,
        ages: .contours,
        stress: Stress(low: 0x43D08F, medium: 0xF2C75C, high: 0xFF8078),
        night: .joined,
        selected: 0x59EDAB,
        tab: .light,
        bar: 0x1D2931,
        settings: Settings(on: 0x43D08F, tinted: true),
        style: Style(controls: .colored))
}
