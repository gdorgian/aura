// MARK: - A theme as a recipe
//
// A theme is one file in `ThemeKit/Themes` holding one of these, and one line in `NoopThemeRecipe.all`. A recipe only
// says how things look: colours, sizes and choices between parts the kit has. It holds plain values on purpose, so it
// can read no health data, open no file and reach no network. The cards of a page are `NoopThemeCards`'. Every value
// has a default taken from Aura's own look. `docs/fork/adding-a-theme.md` is the guide.

/// A colour as 0xRRGGBB.
typealias NoopKitColor = UInt32

struct NoopThemeRecipe: Hashable, Sendable {
    /// Stored in settings and backups: lower case, unique, and never changed once a build had it.
    let id: String
    let name: Name
    var page = Page()
    var card = Card()
    var tones = Tones()
    /// What is eaten, drunk and taken; nil keeps Aura's own colours.
    var intake: Intake? = nil
    var scores = Scores()
    /// The scores' colours for small words and dots, where a card of the theme writes them; nil uses `scores`.
    var words: Scores? = nil
    var stages = Stages()
    var ring = Ring()
    var figures = Figures.aura
    var titles = Titles.quiet
    var bars = Bars()
    var header = Header.open
    var trends = Trends.rows
    /// A square tile for a measure: flat, or lit in its own colour with the last months as a line across its foot.
    var tile = Tile.plain
    var vitals = Vitals.line
    var ages = Ages.lines
    /// How stress is coloured; nil keeps Aura's blue, green and amber.
    var stress: Stress? = nil
    var night = Night.strip
    /// The selected tab and the main button; nil keeps the page's own colour, as Aura does.
    var selected: NoopKitColor? = nil
    var tab = Tab.glass
    /// The pill of the selected tab, where `tab` is `named`; nil takes the card's `raised`.
    var tabPill: NoopKitColor? = nil
    /// The main button and the +, with white on it; nil fills them with `selected`.
    var button: NoopKitColor? = nil
    /// The tab bar; nil keeps Aura's glass.
    var bar: NoopKitColor? = nil
    /// The tab bar runs across the screen's foot with a line on top; without, it floats. Needs `bar`.
    var barWide = false
    /// The buttons at the top of a page are boxes with a glowing edge, in the colour of the selected tab, and so is a
    /// solid selected tab. Past Today's own the light is weaker.
    var lit = false
    /// The buttons at the top of a page are round and flat in this colour, with a thin rim; nil keeps Aura's glass.
    var controlFill: NoopKitColor? = nil
    /// Bars, bands and charts are made of single grains in these colours; nil draws them flat.
    var sand: Sand? = nil
    var settings = Settings()
    /// Whole ways of drawing, in `NoopKitChoices.swift`.
    var style = Style()

    /// The theme's name in each of the app's languages.
    struct Name: Hashable, Sendable {
        let en, de, es, ka, ru: String

        func text(_ language: String) -> String {
            switch language {
            case "de": de
            case "es": es
            case "ka": ka
            case "ru": ru
            default: en
            }
        }
    }

    /// The page behind the cards: a colour at the top for what the page is about, running into one dark foot.
    struct Page: Hashable, Sendable {
        var foot: NoopKitColor = 0x0A0C0B
        var today: NoopKitColor = 0x111615
        var sleep: NoopKitColor = 0x111615
        var recovery: NoopKitColor = 0x111615
        var strain: NoopKitColor = 0x111615
        var other: NoopKitColor = 0x111615
        /// A panel with round top corners from under the header down, for the cards to lie on; nil for none.
        var panel: NoopKitColor? = nil
        /// A still light from the middle of the top edge, gone a little above the middle of a header's rings.
        var light: NoopKitColor? = nil
        /// A panel from the top edge down to under a header that is a sentence, with round lower corners; nil for none.
        var top: Top? = nil
        /// A landscape behind the top of Today, in the light of the hour; nil has none. It gives way to the weather sky
        /// when the wearer turns that on.
        var scene: Scene? = nil
        /// Aura's red and blue where they are words on the page itself, for a page too light for them; nil keeps them.
        var red: NoopKitColor? = nil
        var blue: NoopKitColor? = nil
    }

    /// The panel at the top: its colour, and the still light from its lower right corner.
    struct Top: Hashable, Sendable {
        let fill, light: NoopKitColor
    }
    /// `mountains` puts still ridges behind the other pages too, and frosted glass over Today's own.
    enum Scene: String, Hashable, Sendable { case lake, mountains }

    struct Card: Hashable, Sendable {
        /// Dark: the words on it keep Aura's light greys.
        var fill: NoopKitColor = 0x141817
        /// A round button, a small box or a pill on the card.
        var raised: NoopKitColor = 0x212625
        /// How white the line around it is, 0…1; 0 draws none.
        var rim = 0.06
        var corner = 22.0
        /// How strongly the score's colour comes in on a page's header card, 0…1; 0 leaves it flat.
        var wash = 0.0
        /// The smallest words.
        var quiet: NoopKitColor = 0x7F8A85
        /// The figures and the names of pages and sections; nil keeps Aura's white.
        var ink: NoopKitColor? = nil
        /// Cards have no ground: their words and charts lie on the page and begin at its margin. The few that ask for
        /// something (Svea, an experiment, after training) keep theirs.
        var open = false
    }

    /// What a card is about, in colour. It never says good or bad.
    struct Tones: Hashable, Sendable {
        var night: NoopKitColor = 0x9AA7E0
        var energy: NoopKitColor = 0xF2B45C
        var heart: NoopKitColor = 0xFF9B94
        var breath: NoopKitColor = 0x86E3BC
        var move: NoopKitColor = 0xF0A43C
        var body: NoopKitColor = 0x93D0F5
        var neutral: NoopKitColor = 0xC9D0D6
        /// Food, which is `move` without, and the body's weight and make-up, which are `body`.
        var food: NoopKitColor? = nil
        var weight: NoopKitColor? = nil
        /// Tints the coach's note on Today, and draws its line; nil keeps it a card as the others.
        var coach: NoopKitColor? = nil
        /// Heart rate variability, breathing and blood oxygen; nil gives each its topic's colour.
        var signal: NoopKitColor? = nil
        /// Which figures wear their card's tone; the others are white.
        var figures = Toned.none
    }

    struct Intake: Hashable, Sendable {
        var water, food, protein, carbs, fat, caffeine, supplements: NoopKitColor
    }

    /// The scores. The kit always writes Low, Medium or High beside recovery, so no colour has to say it alone.
    struct Scores: Hashable, Sendable {
        var low: NoopKitColor = 0xF57A72
        var medium: NoopKitColor = 0xF7D86A
        var high: NoopKitColor = 0x5BF0A6
        var sleep: NoopKitColor = 0x9C8CFF
        var strain: NoopKitColor = 0xF0A43C
        /// They are a green, a yellow and a red, if not Aura's own, so the app's texts may name them by colour.
        var signal = false

        /// Recovery is not green, yellow and red here, so the app's texts name its bands by word.
        var ownBands: Bool {
            let aura = Scores()
            return !signal && (low, medium, high) != (aura.low, aura.medium, aura.high)
        }
    }

    struct Stages: Hashable, Sendable {
        var awake: NoopKitColor = 0xA9AFAC
        var light: NoopKitColor = 0x9AA7E0
        var rem: NoopKitColor = 0x4FB8E8
        var deep: NoopKitColor = 0x5D6BC4
    }

    /// Rings, bars and range bars.
    struct Ring: Hashable, Sendable {
        var style = Style.line
        /// The line's thickness as a part of the ring's width: 0.05 is thin, 0.12 thick.
        var width = 0.08
        /// The large ring's thickness, as a part of what `width` gives.
        var large = 0.8
        /// Across the one large ring of a score page.
        var page = 234.0
        var track: NoopKitColor = 0x2A2F2D
        /// The usual range on a bar, and strain's target on the small ring.
        var range: NoopKitColor = 0x6C7570
        /// How strong the light around the line is, 0…1; 0 draws none.
        var glow = 0.0
        /// How far that light goes, in thicknesses of the line.
        var reach = 1.0
        /// Strain's target in a small box at its ring's foot; as plain words without.
        var label = false
        /// The score's name and its fact stand in the ring, all in the score's colour; under it without.
        var inside = false
        /// Strain's target on the large ring is a thin arc of its own around it; without, a stretch of the track, as on the small one.
        var outer = true
        /// The figure in a ring is white; in the score's colour without.
        var white = false
        /// Under the large ring of recovery and strain, the reading on its scale.
        var scale = true
        /// The corners of the bars in a chart.
        var bar = 4.0

        /// A line filled up to the score, or a whole ring of glowing threads that lie close at a low score and wave at a
        /// high one. Threads take no width, track or light: the score's colour is all they need.
        /// Or a round glass with a liquid level, in place of every ring that says how full something is: strain's target
        /// is a mark on its rim, and the day before is only spoken.
        enum Style: Hashable, Sendable { case line, threads, glass }
        var glass: Bool { style == .glass }
    }

    /// The letters of a figure: Aura's own, the system's narrow and heavy ones, those heavier still with large units, Aura's
    /// small ones set bold, Aura's own thin and each at its own width, the system's plain ones, or its round ones with small
    /// grey units, or the system's serif, which the names of pages and sections wear too.
    enum Figures: Hashable, Sendable { case aura, narrow, condensed, bold, thin, plain, rounded, serif }
    /// A card's title: small capitals in grey, in the card's tone or in white, or a white line as a sentence. `page` is
    /// that line in round letters: a page's name wears them too, and a wide card's title stands above the card.
    /// `signed` is a plain grey line after the card's icon on a tinted disc, under bold page names.
    enum Titles: Hashable, Sendable { case quiet, toned, white, sentence, page, signed }
    /// A bar with a mark at the reading. As it is: a slim grey line, its usual range lighter, and a white dot.
    struct Bars: Hashable, Sendable {
        var height = 6.0
        /// Across the mark; larger than the bar. 0 for no mark: the colour up to the reading, a paler stretch for the range.
        var marker = 12.0
        /// The mark is a ring in the reading's colour.
        var ringed = false
        /// Across a paler disc under the mark, in the reading's colour; 0 for none.
        var halo = 0.0
        /// The reading's colour up to the mark and a dim tint of it after, in place of the range.
        var filled = false
        /// The two ends' numbers beside the bar; under it without. A bar for a reading with a usual range then runs from
        /// your own low to your own high, on tiles, rows and Vitals.
        var inline = false
        /// Such a bar while the reading is inside your range; past it, it is the scores' middle colour. Nil keeps the topic's.
        var normal: NoopKitColor? = nil
        /// Vitals draws your normal zone as a box in this colour; nil keeps a lighter stretch of the line.
        var zone: NoopKitColor? = nil
    }
    /// Which figures wear their card's tone: none, those at the end of a row, or all.
    enum Toned: Hashable, Sendable { case none, rows, all }
    /// The selected tab: Aura's tinted glass, a solid block with a dark icon, the icon alone, or with every tab's name under
    /// its icon a grey pill (`named`) or a dark inset beside a grey + (`inset`); or a dark pill with the + in a circle of its own
    /// beside the bar (`apart`); or with a light behind it and a short line under its name (`light`).
    enum Tab: Hashable, Sendable {
        case glass, solid, plain, named, inset, apart, light
        /// The names stand under the icons.
        var writes: Bool { self == .named || self == .inset || self == .light }
    }
    /// The colours grains are drawn in, from the start of a bar to its end.
    struct Sand: Hashable, Sendable {
        var low: Shade
        var medium: Shade
        var high: Shade
        var sleep: Shade
        var strain: Shade
        var food: Shade
        /// A reading that says neither good nor bad.
        var plain: Shade
        /// Younger than your age, and a blood result in range.
        var fresh: Shade
    }
    struct Shade: Hashable, Sendable {
        let from, to: NoopKitColor
    }
    struct Settings: Hashable, Sendable {
        /// A switch that is on; nil keeps Aura's green.
        var on: NoopKitColor? = nil
        /// A row's small square is tinted in its icon's colour.
        var tinted = false
    }
    /// A page's header: rings on the open page or on cards; or a sentence that says the day, over bars. With `panel` Today's
    /// three rings share one sheet of dark glass.
    enum Header: Hashable, Sendable { case open, cards, panel, sentence }
    /// The Trends list: a card across the page for each measure, or square ones two by two, with a bar or with the line
    /// of the last weeks.
    enum Trends: Hashable, Sendable { case rows, tiles, lines }
    /// Trends' header: body age and the pace of aging on two lines, on a ring open at the foot with your own age at its
    /// top, as one large figure over the bar of the pace, or as that figure over a curved band with your own age in its
    /// middle (needs `sand`), or as one large figure inside contour lines.
    enum Ages: Hashable, Sendable { case lines, ring, figure, band, contours }
    enum Tile: Hashable, Sendable { case plain, lit }
    /// A vital sign on its page: the night on a line, or the last sixty nights as dots over your normal zone.
    enum Vitals: Hashable, Sendable { case line, nights }
    struct Stress: Hashable, Sendable {
        let low, medium, high: NoopKitColor
    }
    /// The night's stages: one strip, a row for each stage, such rows each on a round track of its own or joined by a
    /// thin line from stage to stage, or a stream of grains that sinks as sleep deepens (needs `sand`).
    enum Night: Hashable, Sendable { case strip, lanes, tracks, joined, stream }

    /// Aura's own look in the kit's parts: what a theme's card wears once every theme has it.
    static let aura = NoopThemeRecipe(id: "aura", name: Name(en: "Aura", de: "Aura", es: "Aura", ka: "Aura", ru: "Aura"))

    /// Its header on Today.
    var headerID: String { "rings-" + id }
    static func header(_ section: String) -> NoopThemeRecipe? { all.first { $0.headerID == section } }
    static func named(_ id: String) -> NoopThemeRecipe? { all.first { $0.id == id } }
}
