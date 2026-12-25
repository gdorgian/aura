# Adding a theme

A theme changes how Aura looks: the cards, rings, bars, figures and page colours. On a page the wearer never arranged it
may also start with other cards; a page they arranged keeps its own. A theme is **one recipe file and one line in a list**. You edit no page and no shared part, unless your design needs
a part the kit does not have or brings a card of its own.

## Before you start

You need a Mac with Xcode 27 and [Homebrew](https://brew.sh), and a GitHub account. You need no strap, no iPhone, no paid Apple account and no keys: Aura
runs in the simulator with made-up days.

1. On GitHub, fork [gdorgian/aura](https://github.com/gdorgian/aura).
2. Get your copy and make a branch for the theme:

```sh
brew install xcodegen
git clone https://github.com/<your GitHub name>/aura.git
cd aura
git switch -c my-theme
Tools/setup.sh
```

`Tools/setup.sh` downloads llama.cpp, which the app needs to build, and writes `Strand.xcodeproj`.

## Steps

1. Make `StrandiOS/NoopUI/ThemeKit/Themes/<Name>.swift` with a recipe in it.
2. Add it at the end of `NoopThemeRecipe.all` in `StrandiOS/NoopUI/ThemeKit/NoopThemeRecipes.swift`: a comma after the last
   theme, then `.example` on a line of its own, with the name of your recipe.
3. Run `Tools/setup.sh` again, which adds the new file to the Xcode project.
4. [Look at it with made-up days](#see-your-theme), then run [the checks](#the-checks).

The picker, its preview, Today's header and every page follow by themselves.

## How deep a theme goes

You choose. Both kinds are welcome, and one is not better than the other.

- **A part of Aura:** new colours, another ring, other cards. Every value you leave out keeps Aura's look, so a theme with
  five lines is complete.
- **All of Aura:** its own header, rings, charts, cards, figures and backgrounds on every page. Such a theme often needs new
  parts or cards of its own, as Neon, Glance and Flare do.

In both, what you change must fit what you left: open every page once, and look for a colour or a corner that stands alone.

## A complete example

This already works on every page. All that is left out is Aura's own look. Put your own name in place of "example".

```swift
extension NoopThemeRecipe {
    static let example = NoopThemeRecipe(
        id: "example",
        name: Name(en: "Example", de: "Beispiel", es: "Ejemplo", ka: "მაგალითი", ru: "Пример"))
}
```

Then change what your design needs. The values stand in the order of
`ThemeKit/NoopThemeRecipe.swift`, with a comma between them; Xcode says so if two are swapped:

```swift
extension NoopThemeRecipe {
    static let example = NoopThemeRecipe(
        id: "example",
        name: Name(en: "Example", de: "Beispiel", es: "Ejemplo", ka: "მაგალითი", ru: "Пример"),
        page: Page(foot: 0x10141C, today: 0x1B2436, panel: 0x121722),
        card: Card(fill: 0x1A2130, raised: 0x283145, rim: 0, corner: 18, quiet: 0x9AA5BA),
        ring: Ring(width: 0.06),
        figures: .narrow,
        titles: .sentence)
}
```

## See your theme

1. Open `Strand.xcodeproj` and choose the **NOOPiOS** scheme and an iPhone simulator at the top of the window.
2. Choose Product > Scheme > Edit Scheme > Run > Arguments. Under Arguments Passed On Launch add three lines:
   `--demo-seed`, `-noop.theme example` with your id, and `--noop-sky clear-noon`.
3. Press Run.

Aura opens without the welcome, with made-up days in it and your theme on. Change a value and press Run again to see it.

- The made-up days go only into an empty app. If you ran Aura in this simulator before, delete it there first.
- While `-noop.theme` is there, a theme picked in Settings does not show. Remove the line to try the picker.
- `Tools/setup.sh` writes the scheme anew, so add the three lines again after it.

## What a recipe can say

`ThemeKit/NoopThemeRecipe.swift` lists every value, with its default. Colours are `0xRRGGBB`.

| Value | What it draws |
|---|---|
| `page` | The colour at the top of Today, Sleep, Recovery, Strain and the other pages, the dark foot, a panel under the header, a still light from the top edge (`light`), a panel behind a header that is a sentence (`top`: its colour and the light in it), and a landscape behind Today (`scene: .lake`), or mountains, with ridges on the other pages and frosted cards on Today (`scene: .mountains`). A scene follows the clock and gives way to the weather sky when the wearer turns that on |
| `card` | Fill, buttons on a card (`raised`), line (`rim`), corner, smallest words (`quiet`), the score's colour on a header card (`wash`), the letters of figures and titles (`ink`). `open` cards have no ground: only cards that ask something keep it |
| `tones` | One colour per topic, which figures wear it, and a tint for the coach's note. `energy` is recovery's, `move` strain's, `breath` stress and water; with `signal` heart rate variability, breathing and blood oxygen share one colour. `food` and `weight` give cards about them a colour of their own |
| `intake` | Water, food, the three macros, caffeine and supplements; without it Aura's own colours |
| `scores` | Low, medium and high recovery, sleep, strain; `signal` says the three are a green, a yellow and a red |
| `words` | The same five for small words and dots on the theme's own cards; without it they take `scores` |
| `stages` | Awake, light, REM and deep sleep |
| `ring` | Thickness (`width`, and `large` for a page's ring), size on a page (`page`), track, usual range, light (`glow` is its strength, `reach` its width), target in a box (`label`) or as an outer arc (`outer`), name inside (`inside`), white figure (`white`), the scale under a page's ring (`scale`), corners of chart bars (`bar`). `style: .threads` draws glowing threads instead, which wave more the higher the score; it needs only the score's colour. `style: .glass` draws every score as a liquid in a round glass |
| `figures`, `titles` | The letters of figures, the look of card titles. `titles: .page` also changes the page names and puts wide cards' titles above their cards. `figures: .serif` also sets the names of pages and sections |
| `bars` | A bar with a range: height, mark (0 for none, `ringed`, a paler disc under it with `halo`), `filled` up to the mark or not, end numbers beside it (`inline`), the colour inside your range (`normal`), Vitals' normal zone as a box (`zone`) |
| `header`, `trends`, `night` | Rings on the open page, on cards or on one sheet of glass (`panel`), or a sentence about the day over bars (`sentence`, needs `sand`); Trends in rows, tiles or tiles with a line; the night as a strip, lanes, tracks, lanes joined by a thin line, or a stream (needs `sand`) |
| `ages` | Trends' header: two lines, a ring, one large figure over the pace of aging, or a figure over a curved band (`band`, needs `sand`), or a figure inside contour lines (`contours`) |
| `tile`, `vitals` | Marker tiles lit in their colour with a line at the foot; vitals as sixty nights of dots |
| `stress` | The colours of low, medium and high stress |
| `selected`, `tab`, `bar` | The colour and shape of the selected tab; the tab bar and its width (`barWide`). `tab: .light` names every tab and lights the open one. `selected` also colours the main buttons, so give it a colour no reading wears; `button` fills those buttons with a colour of its own, under white. `tabPill` is the disc behind a `named` tab |
| `sand` | Bars, charts and scales poured from grains, with a pale and a deep shade for each meaning. Nil draws the kit's plain ones |
| `controlFill` | The fill of the round buttons at the top; nil for glass. `tab: .apart` puts the last tab in a circle of its own |
| `lit`, `settings` | A glowing edge on the buttons at the top; switches and icon squares in Settings |
| `style` | Whole ways of drawing. `marks`: solid charts, or fields of fine dots. `controls`: glass, dark round buttons with a white segment, or day pill, second buttons and segments in the colour of the selected tab (`.colored`). `words`: small labels, or wide thin capitals over a section. `rows`: a tap on a measure opens its sheet, or the row itself. `line` and `pill`: the line inside a card, the block behind a workout's strain in the Timeline |

Rules for the values:

- The `id` is stored in settings and backups. Use lower case, and never change it once a build had it. A build that does
  not know an id draws Aura. Maintainers note the id in the tests when the theme ships.
- A topic's colour only says what a card is about. Good and bad are said by the scores and by words.
- The cards are dark, because Aura's light greys stay on them. Small words need a contrast of 4.5:1 on the card.
- No picture files, no fonts, no code. If your design needs a part the kit does not have (a new ring style, say), open a
  separate pull request for that part first.

## The checks

`xcrun simctl list devices available` shows the names of your simulators.

```sh
Tools/setup.sh
xcodebuild test -project Strand.xcodeproj -scheme NOOPiOS \
  -destination 'platform=iOS Simulator,name=<your simulator>' CODE_SIGNING_ALLOWED=NO \
  -only-testing:NOOPiOSTests/ThemeRecipeTests -only-testing:NOOPiOSTests/ThemeTests
```

`ThemeRecipeTests` runs over every recipe in the list. It checks the id, the five names, the contrast, that low, medium and
high look different with red-green blindness too, and that the preview draws.

## A card of your own

A theme may bring a card. This is code, so it is reviewed as code, more slowly than a recipe.

- The card lives in its own file in `ThemeKit/Cards/` and is drawn from the kit's parts (`NoopKitSurface`, `NoopKitTitle`,
  `NoopKitRing`, `NoopKitBar`, `NoopKitBand`). `NoopStoodOutCard.swift` is the example. It must work without your recipe.
- It is given readings Aura already shows. It opens no database, file or network. A new calculation is a separate pull
  request.
- Cover the empty state, too few nights, and the normal state. New texts go into `Localizable.xcstrings` in English,
  German, Spanish, Georgian and Russian.
- Add its section to `NoopThemeCards.all` with `theme:` set to your id, a `case` in Today's `todaySection`, and its place in
  `NoopPageLayout.standardOrders`. Without `theme:` the card belongs to every theme. The id is saved in layouts, so choose it
  once. Do not begin it with `sleep`, `night`, `shape`, `water`, `vitals`, `rings` or `hero`: those have a meaning.
- Add the id to `NoopGlowTopic.of` and `NeonTopic.of` too, or the card has the neutral topic.
- A count in a sentence needs plural forms in all five languages, and each form must hold the number.
- A page the wearer has arranged is never changed: there the card only waits in Add section. In another theme it is hidden and
  keeps its place.

## The cards a page starts with

A theme may give a page its own starting order: show, leave out or move cards. Add it to `NoopThemeCards.starts` under your
id and the page's id. Without a line there every page keeps Aura's cards.

- It is only read, and only for a page the wearer never arranged. It is never saved, so the next theme has the usual cards.
- An edit starts from what is on screen and is saved as any other. Cards your order left out are offered in the next theme.
- List the whole page. On Today, `breathe` stands for your header.
- Leave a card out only where your header already says the same. `said` names such a card with the reading in the strain
  place: when the wearer puts another reading there, the card is back.

## Sand

`ThemeKit/Sand` draws grains into a picture once for each value, size and colour, away from the main thread, and keeps the
last ones in a limited cache. Use its views (`NoopSandBar`, `NoopSandImage`, `NoopSandWide`), never a drawing of grains on
every frame. The seed is a fixed number, so the same reading always has the same grains.

## The pictures

Run Aura as in [See your theme](#see-your-theme) and press Command-S in the simulator on every page your theme changes. The
pictures land on your desktop. For the empty state, delete Aura from the simulator, untick `--demo-seed`, run it again and
skip through the welcome; it needs no strap. [BUILD.md](../BUILD.md#launch-arguments) has the other
arguments, and one that saves a picture of every page by itself.

## The pull request

Send only your two files, not others that Xcode changed:

```sh
git add StrandiOS/NoopUI/ThemeKit/Themes/<Name>.swift StrandiOS/NoopUI/ThemeKit/NoopThemeRecipes.swift
git commit -m "Theme: <Name>"
git push -u origin my-theme
```

Then open this address with your GitHub name in it. It brings the form for themes:

```
https://github.com/gdorgian/aura/compare/main...<your GitHub name>:aura:my-theme?expand=1&template=theme.md
```

- One theme, and nothing else. GitHub checks that you touched only your recipe, its line, and the order of cards or the card it brings.
- Pictures of the pages your theme changes, with data. Where it changes how an empty page looks, one of that too.
- One sentence on the idea.
- The design must be your own work. No other app's name, logo, icons, wording or art, in the code or in the pictures.
