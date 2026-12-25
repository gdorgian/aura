// MARK: - The days on a chip (25 Dec 2026)

/// The ring of days, shared by the chip, the dial that becomes it and the widgets: one line for each day free, evenly from the top,
/// 365 at most. From the second year on the lines stay, and stones on the circle inside them count the years: a small
/// one for each year, a large one for ten.
nonisolated struct NoopChipBand {
    let lines: Int
    /// The stones from the top on, `true` for ten years.
    let stones: [Bool]

    init(lines: Int, years: Int) {
        self.lines = lines
        stones = years < 2 ? [] : Array(repeating: true, count: years / 10) + Array(repeating: false, count: years % 10)
    }

    /// Where line `i` stands, in turns from the top. The first line stands after one day, so the last one closes the ring.
    func turn(_ i: Int) -> Double { Double(i + 1) / Double(max(1, lines)) }
    func stoneTurn(_ i: Int) -> Double { Double(i) / Double(max(1, stones.count)) }

    /// So many lines read as lines only with a rhythm: every fifth stands tall, the four between it are its outer part.
    var dense: Bool { lines > 200 }
    func isTall(_ i: Int) -> Bool { !dense || (i + 1) % 5 == 0 }
    /// Where a short line begins, in shares of a tall one.
    static let short = 0.45

    /// The band on a chip in shares of its picture's half side, and on the dial in shares of the dial's.
    static let chip = 0.686...0.774, dial = 0.62...0.83
    /// How much of a year's band the moment cuts before its ring closes.
    static let open = 0.97
    /// The circle the stones stand on, in shares of the band's inner edge.
    static let circle = 0.977
}
