import SwiftUI

/// Aura's own icon for each Settings page and for the rows on them, in the language of `NoopCanonicalGlyph`: a 24 pt
/// grid, one 1.7 pt line, round ends and joins, nothing filled. Every drawing is about 18 pt at its longest, so all
/// read at one size. The raw value is passed as a tile's `symbol`, as `NoopSettingsTile.biscuitFace` is.
enum NoopSettingsGlyph: String, CaseIterable, Shape {
    case devices = "aura.settings.devices"
    case sleep = "aura.settings.sleep"
    case fitness = "aura.settings.fitness"
    case scores = "aura.settings.scores"
    case strap = "aura.settings.strap"
    case alerts = "aura.settings.alerts"
    case svea = "aura.settings.svea"
    case data = "aura.settings.data"
    case look = "aura.settings.look"
    case battery = "aura.settings.battery"
    case updates = "aura.settings.updates"
    case lab = "aura.settings.lab"
    case later = "aura.settings.later"
    case about = "aura.settings.about"

    // The rows. One drawing stands for one meaning wherever it shows, and never for two on one page.
    case heart = "aura.row.heart"
    case maxHeart = "aura.row.maxHeart"
    case zones = "aura.row.zones"
    case pulse = "aura.row.pulse"
    case buzz = "aura.row.buzz"
    case broadcast = "aura.row.broadcast"
    case strapOff = "aura.row.strapOff"
    case strapOn = "aura.row.strapOn"
    case fitbit = "aura.row.fitbit"
    case swap = "aura.row.swap"
    case sources = "aura.row.sources"
    case automation = "aura.row.automation"
    case tap = "aura.row.tap"
    case shoe = "aura.row.shoe"
    case ride = "aura.row.ride"
    case lift = "aura.row.lift"
    case kettlebell = "aura.row.kettlebell"
    case workoutLog = "aura.row.workoutLog"
    case route = "aura.row.route"
    case find = "aura.row.find"
    case target = "aura.row.target"
    case flame = "aura.row.flame"
    case trophy = "aura.row.trophy"
    case medal = "aura.row.medal"
    case flag = "aura.row.flag"
    case gauge = "aura.row.gauge"
    case curve = "aura.row.curve"
    case bars = "aura.row.bars"
    case body = "aura.row.body"
    case bed = "aura.row.bed"
    case quiet = "aura.row.quiet"
    case focus = "aura.row.focus"
    case stages = "aura.row.stages"
    case sunrise = "aura.row.sunrise"
    case dayEnds = "aura.row.dayEnds"
    case alarm = "aura.row.alarm"
    case clock = "aura.row.clock"
    case timer = "aura.row.timer"
    case hourglass = "aura.row.hourglass"
    case calendar = "aura.row.calendar"
    case sync = "aura.row.sync"
    case restore = "aura.row.restore"
    case pause = "aura.row.pause"
    case record = "aura.row.record"
    case leaf = "aura.row.leaf"
    case batteryLow = "aura.row.batteryLow"
    case bolt = "aura.row.bolt"
    case sun = "aura.row.sun"
    case phone = "aura.row.phone"
    case lockScreen = "aura.row.lockScreen"
    case tabBar = "aura.row.tabBar"
    case food = "aura.row.food"
    case water = "aura.row.water"
    case cup = "aura.row.cup"
    case scale = "aura.row.scale"
    case pills = "aura.row.pills"
    case medicine = "aura.row.medicine"
    case stethoscope = "aura.row.stethoscope"
    case lungs = "aura.row.lungs"
    case wind = "aura.row.wind"
    case weather = "aura.row.weather"
    case cloud = "aura.row.cloud"
    case mountains = "aura.row.mountains"
    case place = "aura.row.place"
    case globe = "aura.row.globe"
    case temperature = "aura.row.temperature"
    case skinTemperature = "aura.row.skinTemperature"
    case warm = "aura.row.warm"
    case ruler = "aura.row.ruler"
    case appIcon = "aura.row.appIcon"
    case widgets = "aura.row.widgets"
    case motion = "aura.row.motion"
    case palette = "aura.row.palette"
    case write = "aura.row.write"
    case chat = "aura.row.chat"
    case speech = "aura.row.speech"
    case reader = "aura.row.reader"
    case key = "aura.row.key"
    case shield = "aura.row.shield"
    case memory = "aura.row.memory"
    case hidden = "aura.row.hidden"
    case summary = "aura.row.summary"
    case wand = "aura.row.wand"
    case backup = "aura.row.backup"
    case storage = "aura.row.storage"
    case backupNow = "aura.row.backupNow"
    case bringIn = "aura.row.bringIn"
    case share = "aura.row.share"
    case external = "aura.row.external"
    case table = "aura.row.table"
    case document = "aura.row.document"
    case list = "aura.row.list"
    case folder = "aura.row.folder"
    case archive = "aura.row.archive"
    case copy = "aura.row.copy"
    case trash = "aura.row.trash"
    case add = "aura.row.add"
    case nothing = "aura.row.nothing"
    case silence = "aura.row.silence"
    case sound = "aura.row.sound"
    case voice = "aura.row.voice"
    case chip = "aura.row.chip"
    case smile = "aura.row.smile"
    case gift = "aura.row.gift"
    case guides = "aura.row.guides"
    case gear = "aura.row.gear"
    case bulb = "aura.row.bulb"
    case bug = "aura.row.bug"
    case beta = "aura.row.beta"

    /// The drawing at `size` points, in the foreground style around it.
    func drawn(size: CGFloat) -> some View {
        stroke(style: StrokeStyle(lineWidth: 1.7 * size / 24, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        return drawing.applying(CGAffineTransform(translationX: rect.midX - 12 * scale, y: rect.midY - 12 * scale)
            .scaledBy(x: scale, y: scale))
    }

    private var drawing: Path {
        var p = Path()
        func line(_ points: (CGFloat, CGFloat)...) {
            p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        }
        func curve(_ x: CGFloat, _ y: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
            p.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
        }
        func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) {
            p.addRoundedRect(in: CGRect(x: x, y: y, width: width, height: height),
                             cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        }
        func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
            p.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        }
        /// A dot as wide as the line.
        func dot(_ x: CGFloat, _ y: CGFloat) { line((x, y), (x + 0.01, y)) }

        func move(_ x: CGFloat, _ y: CGFloat) { p.move(to: CGPoint(x: x, y: y)) }
        func to(_ x: CGFloat, _ y: CGFloat) { p.addLine(to: CGPoint(x: x, y: y)) }
        /// Part of a circle, clockwise from one angle to a larger one: 0 is right, 90 is down.
        func arc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ from: Double, _ until: Double, joined: Bool = false) {
            let start = from * .pi / 180
            if !joined { move(x + radius * cos(start), y + radius * sin(start)) }
            p.addArc(center: CGPoint(x: x, y: y), radius: radius, startAngle: .degrees(from), endAngle: .degrees(until), clockwise: false)
        }
        /// Draws `body` turned about the middle, or smaller about a point.
        func placed(_ transform: CGAffineTransform, _ body: () -> Void) {
            let before = p
            p = Path()
            body()
            let drawn = p.applying(transform)
            p = before
            p.addPath(drawn)
        }
        func turned(_ degrees: CGFloat, _ body: () -> Void) {
            placed(CGAffineTransform(translationX: 12, y: 12).rotated(by: degrees * .pi / 180).translatedBy(x: -12, y: -12), body)
        }
        func small(_ scale: CGFloat, _ x: CGFloat, _ y: CGFloat, _ body: () -> Void) {
            placed(CGAffineTransform(translationX: x, y: y).scaledBy(x: scale, y: scale).translatedBy(x: -12, y: -12), body)
        }
        /// `body`, and its mirror image across the middle.
        func mirrored(_ body: () -> Void) {
            body()
            placed(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 24, ty: 0), body)
        }
        func ring() { circle(12, 12, 8.6) }
        func crescent() {
            move(20.3, 14.2)
            curve(12, 20.4, 19.2, 17.8, 15.9, 20.4)
            curve(3.6, 12, 7.3, 20.4, 3.6, 16.7)
            curve(9.8, 3.7, 3.6, 8.1, 6.2, 4.8)
            curve(20.3, 14.2, 6.6, 10.4, 13.6, 17.4)
            p.closeSubpath()
        }
        func heart() {
            move(12, 20.2)
            curve(3.4, 9.4, 8, 17, 3.4, 13.8)
            curve(8, 4.8, 3.4, 6.8, 5.4, 4.8)
            curve(12, 7.1, 9.7, 4.8, 11.1, 5.6)
            curve(16, 4.8, 12.9, 5.6, 14.3, 4.8)
            curve(20.6, 9.4, 18.6, 4.8, 20.6, 6.8)
            curve(12, 20.2, 20.6, 13.8, 16, 17)
            p.closeSubpath()
        }
        func thermometer() {
            arc(8.8, 6, 2.6, 180, 360)
            to(11.4, 13.5)
            arc(8.8, 16.4, 3.9, -48, 228, joined: true)
            to(6.2, 6)
            line((8.8, 14.8), (8.8, 16.4))
        }
        func cloud() {
            move(7.4, 18.4)
            curve(6.6, 10.6, 1.8, 18.4, 1.6, 11.2)
            curve(15.8, 9.4, 7.8, 5, 14, 4.2)
            curve(17, 18.4, 22.2, 9.4, 22.4, 18.4)
            p.closeSubpath()
        }
        /// A sheet of paper with its corner folded.
        func paper() {
            move(13.4, 3.4)
            to(7.6, 3.4)
            curve(5, 6, 6.2, 3.4, 5, 4.6)
            to(5, 18)
            curve(7.6, 20.6, 5, 19.4, 6.2, 20.6)
            to(16.4, 20.6)
            curve(19, 18, 17.8, 20.6, 19, 19.4)
            to(19, 9)
            p.closeSubpath()
            line((13.4, 3.4), (13.4, 9), (19, 9))
        }
        /// A box with its top open, for an arrow in or out.
        func tray() {
            move(8, 9.6)
            to(7, 9.6)
            curve(4.4, 12.2, 5.6, 9.6, 4.4, 10.8)
            to(4.4, 18)
            curve(7, 20.6, 4.4, 19.4, 5.6, 20.6)
            to(17, 20.6)
            curve(19.6, 18, 18.4, 20.6, 19.6, 19.4)
            to(19.6, 12.2)
            curve(17, 9.6, 19.6, 10.8, 18.4, 9.6)
            to(16, 9.6)
        }
        func check(_ x: CGFloat, _ y: CGFloat) { line((x - 3.2, y), (x - 0.8, y + 2.4), (x + 3.4, y - 2.2)) }
        switch self {
        case .devices: // A phone with a band in front of it.
            p.move(to: CGPoint(x: 9.2, y: 20.4))
            p.addLine(to: CGPoint(x: 6.2, y: 20.4))
            curve(3.6, 17.8, 4.7, 20.4, 3.6, 19.3)
            p.addLine(to: CGPoint(x: 3.6, y: 6.2))
            curve(6.2, 3.6, 3.6, 4.7, 4.7, 3.6)
            p.addLine(to: CGPoint(x: 12, y: 3.6))
            curve(14.4, 5.2, 13.2, 3.6, 14.1, 4.2)
            box(12.4, 11.2, 8, 6.4, 2.2)
            line((14.8, 8.4), (18, 8.4))
            line((14.8, 20.4), (18, 20.4))
        case .sleep: // A crescent.
            crescent()
        case .fitness: // A dumbbell, held at a slant.
            line((8.9, 15.1), (15.1, 8.9))
            line((5.2, 11.4), (12.6, 18.8))
            line((11.4, 5.2), (18.8, 12.6))
            line((3.6, 15.6), (8.4, 20.4))
            line((15.6, 3.6), (20.4, 8.4))
        case .scores: // A line that climbs over its axes.
            p.move(to: CGPoint(x: 3.8, y: 3.8))
            p.addLine(to: CGPoint(x: 3.8, y: 17.8))
            curve(6.2, 20.2, 3.8, 19.2, 4.8, 20.2)
            p.addLine(to: CGPoint(x: 20.2, y: 20.2))
            line((7.8, 14.6), (11.4, 10.4), (14.4, 13), (20, 6.4))
            line((15.8, 6), (20.2, 6), (20.2, 10.4))
        case .strap: // A closed band, its sensor in front.
            p.move(to: CGPoint(x: 8, y: 11.8))
            curve(3.2, 8.4, 5.1, 11.2, 3.2, 9.9)
            curve(12, 4.4, 3.2, 6.2, 7.1, 4.4)
            curve(20.8, 8.4, 16.9, 4.4, 20.8, 6.2)
            curve(16, 11.8, 20.8, 9.9, 18.9, 11.2)
            p.move(to: CGPoint(x: 3.2, y: 8.4))
            p.addLine(to: CGPoint(x: 3.2, y: 13.6))
            curve(8, 17, 3.2, 15.2, 5.1, 16.4)
            p.move(to: CGPoint(x: 20.8, y: 8.4))
            p.addLine(to: CGPoint(x: 20.8, y: 13.6))
            curve(16, 17, 20.8, 15.2, 18.9, 16.4)
            box(8, 11, 8, 8, 2.2)
        case .alerts: // A bell and its clapper.
            p.move(to: CGPoint(x: 12, y: 3.4))
            curve(17.8, 9.4, 15.4, 3.4, 17.8, 6)
            curve(19.8, 16.8, 17.8, 13.2, 18.6, 15)
            p.addLine(to: CGPoint(x: 4.2, y: 16.8))
            curve(6.2, 9.4, 5.4, 15, 6.2, 13.2)
            curve(12, 3.4, 6.2, 6, 8.6, 3.4)
            p.closeSubpath()
            p.move(to: CGPoint(x: 9.6, y: 20))
            curve(14.4, 20, 10.8, 21.2, 13.2, 21.2)
        case .svea: // A spark, and a small one answering.
            p.move(to: CGPoint(x: 10, y: 5.4))
            curve(17, 13, 10.8, 10.4, 12.4, 12.2)
            curve(10, 20.6, 12.4, 13.8, 10.8, 15.6)
            curve(3, 13, 9.2, 15.6, 7.6, 13.8)
            curve(10, 5.4, 7.6, 12.2, 9.2, 10.4)
            p.closeSubpath()
            line((18.4, 3.4), (18.4, 8))
            line((16.1, 5.7), (20.7, 5.7))
        case .data: // A stack of records.
            p.addEllipse(in: CGRect(x: 5, y: 3.6, width: 14, height: 5))
            p.move(to: CGPoint(x: 5, y: 6.1))
            p.addLine(to: CGPoint(x: 5, y: 17.9))
            curve(12, 20.4, 5, 19.3, 8.1, 20.4)
            curve(19, 17.9, 15.9, 20.4, 19, 19.3)
            p.addLine(to: CGPoint(x: 19, y: 6.1))
            p.move(to: CGPoint(x: 5, y: 12))
            curve(12, 14.5, 5, 13.4, 8.1, 14.5)
            curve(19, 12, 15.9, 14.5, 19, 13.4)
        case .look: // A brush, its tip loaded.
            p.move(to: CGPoint(x: 9.8, y: 11.8))
            p.addLine(to: CGPoint(x: 17.4, y: 4.2))
            curve(19.8, 6.6, 19, 2.6, 21.4, 5)
            p.addLine(to: CGPoint(x: 12.2, y: 14.2))
            p.move(to: CGPoint(x: 8.8, y: 12))
            curve(12, 15.2, 10.6, 12, 12, 13.4)
            curve(3.6, 20, 12, 19, 8, 20.8)
            curve(8.8, 12, 6.2, 18, 4.4, 12)
            p.closeSubpath()
        case .battery: // A battery, charged.
            box(2.8, 6.4, 15.8, 11.2, 3)
            line((21.2, 10.4), (21.2, 13.6))
            line((6.8, 10.4), (6.8, 13.6))
            line((10.7, 10.4), (10.7, 13.6))
            line((14.6, 10.4), (14.6, 13.6))
        case .updates: // An arrow that lands in its tray.
            line((12, 3.6), (12, 14.8))
            line((7.6, 10.6), (12, 15), (16.4, 10.6))
            p.move(to: CGPoint(x: 3.8, y: 15.6))
            p.addLine(to: CGPoint(x: 3.8, y: 17.8))
            curve(6.4, 20.4, 3.8, 19.3, 4.9, 20.4)
            p.addLine(to: CGPoint(x: 17.6, y: 20.4))
            curve(20.2, 17.8, 19.1, 20.4, 20.2, 19.3)
            p.addLine(to: CGPoint(x: 20.2, y: 15.6))
        case .lab: // A prompt that waits.
            box(3.4, 4.6, 17.2, 14.8, 3)
            line((7.4, 9.2), (10.2, 12), (7.4, 14.8))
            line((12.8, 14.8), (16.4, 14.8))
        case .later: // A road from here to a flag.
            circle(5.6, 18.2, 2.2)
            p.move(to: CGPoint(x: 7.8, y: 18.2))
            p.addLine(to: CGPoint(x: 17, y: 18.2))
            curve(17, 12, 21.2, 18.2, 21.2, 12)
            line((17, 12), (8.4, 12), (8.4, 3.6), (16.4, 6.2), (8.4, 8.8))
        case .about: // The letter i in a ring.
            circle(12, 12, 8.6)
            line((12, 11.4), (12, 16))
            dot(12, 8)
        case .heart: // A heart.
            heart()
        case .maxHeart: // A heart at its top.
            heart()
            line((12, 15), (12, 9.8))
            line((9.4, 11.8), (12, 9.4), (14.6, 11.8))
        case .zones: // A heart in its ring.
            ring()
            small(0.5, 12, 12.2) { heart() }
        case .pulse: // One beat on a trace.
            line((3, 12), (7, 12), (9.6, 4.6), (14.2, 19.4), (16.8, 12), (21, 12))
        case .buzz: // A sensor that shakes.
            box(8, 6, 8, 12, 2.6)
            mirrored {
                line((5, 8.8), (5, 15.2))
                line((2.4, 10.8), (2.4, 13.2))
            }
        case .broadcast: // Waves out of one point.
            dot(12, 12)
            arc(12, 12, 4.4, -48, 48)
            arc(12, 12, 4.4, 132, 228)
            arc(12, 12, 8.8, -48, 48)
            arc(12, 12, 8.8, 132, 228)
        case .strapOff: // An open band.
            box(8.2, 14.8, 7.6, 5.8, 2)
            mirrored {
                move(8.2, 17.6)
                curve(4.8, 4.2, 3.8, 16.4, 2, 9.6)
            }
            line((9.9, 6.4), (14.1, 10.6))
            line((14.1, 6.4), (9.9, 10.6))
        case .strapOn: // A closed band.
            box(8.2, 14.8, 7.6, 5.8, 2)
            move(8.2, 17.6)
            curve(4, 11, 5.6, 16.6, 4, 14)
            curve(12, 3.4, 4, 6.6, 7.6, 3.4)
            curve(20, 11, 16.4, 3.4, 20, 6.6)
            curve(15.8, 17.6, 20, 14, 18.4, 16.6)
            check(12, 9.4)
        case .fitbit: // A slim band with its tracker.
            box(7.2, 6.8, 9.6, 10.4, 3.4)
            line((9.2, 6.8), (9.8, 3.2), (14.2, 3.2), (14.8, 6.8))
            line((9.2, 17.2), (9.8, 20.8), (14.2, 20.8), (14.8, 17.2))
        case .swap: // One way and the other.
            line((4, 7.8), (20, 7.8))
            line((16.6, 4.4), (20, 7.8), (16.6, 11.2))
            line((20, 16.2), (4, 16.2))
            line((7.4, 12.8), (4, 16.2), (7.4, 19.6))
        case .sources: // Up and down: which one comes first.
            line((7.8, 20), (7.8, 4))
            line((4.4, 7.4), (7.8, 4), (11.2, 7.4))
            line((16.2, 4), (16.2, 20))
            line((12.8, 16.6), (16.2, 20), (19.6, 16.6))
        case .automation: // One step that starts the next.
            box(3.4, 3.4, 7, 7, 2)
            box(13.6, 13.6, 7, 7, 2)
            move(6.9, 10.4)
            to(6.9, 14.7)
            curve(9.3, 17.1, 6.9, 16.1, 7.9, 17.1)
            to(13.6, 17.1)
        case .tap: // A finger, and the tap around it.
            arc(11, 9, 5.4, 160, 380)
            move(9.1, 14.6)
            to(9.1, 9.2)
            curve(12.9, 9.2, 9.1, 6.6, 12.9, 6.6)
            to(12.9, 12.6)
            to(16.6, 13.5)
            curve(18.6, 16, 18, 13.9, 18.7, 14.6)
            curve(13.2, 20.8, 18.5, 19, 16.6, 20.8)
            curve(8.8, 18.6, 11, 20.8, 10, 20.2)
            to(6.4, 15.4)
            curve(9.1, 13.8, 5.4, 13.8, 7.6, 12.4)
        case .shoe: // A running shoe.
            move(3.4, 6.8)
            curve(8.6, 6.4, 4.8, 8.6, 7.2, 8.6)
            to(12, 10.4)
            curve(20.6, 15.2, 15.2, 12.2, 20.6, 11.6)
            curve(18.4, 17.6, 20.6, 16.8, 19.8, 17.6)
            to(5.6, 17.6)
            curve(3.4, 15.4, 4.2, 17.6, 3.4, 16.8)
            p.closeSubpath()
            line((11.4, 10.2), (9.8, 12.4))
            line((14.6, 12.2), (13, 14.2))
        case .ride: // A bicycle.
            circle(5.8, 15.6, 3.6)
            circle(18.2, 15.6, 3.6)
            line((5.8, 15.6), (9, 9.6), (16, 9.6), (12, 15.6), (8.2, 6.4))
            line((18.2, 15.6), (14.8, 5.6), (17.4, 5.6))
            line((6.6, 6.4), (9.8, 6.4))
        case .lift: // A loaded bar.
            line((2.8, 12), (21.2, 12))
            mirrored {
                line((8.2, 5.4), (8.2, 18.6))
                line((5, 8.2), (5, 15.8))
            }
        case .kettlebell: // A kettlebell.
            circle(12, 14.8, 5.8)
            move(8.2, 10.4)
            curve(9.4, 3.4, 6.2, 5.4, 6.8, 3.4)
            to(14.6, 3.4)
            curve(15.8, 10.4, 17.2, 3.4, 17.8, 5.4)
        case .workoutLog: // A training log on its board.
            move(8.6, 5.2)
            to(7.6, 5.2)
            curve(5, 7.8, 6.2, 5.2, 5, 6.4)
            to(5, 18.2)
            curve(7.6, 20.8, 5, 19.6, 6.2, 20.8)
            to(16.4, 20.8)
            curve(19, 18.2, 17.8, 20.8, 19, 19.6)
            to(19, 7.8)
            curve(16.4, 5.2, 19, 6.4, 17.8, 5.2)
            to(15.4, 5.2)
            box(8.6, 3.2, 6.8, 4, 1.4)
            line((9, 14), (15, 14))
            line((9, 11.4), (9, 16.6))
            line((15, 11.4), (15, 16.6))
        case .route: // From one place to another.
            circle(6, 18.2, 2.4)
            circle(18, 5.8, 2.4)
            move(8.4, 18.2)
            to(16, 18.2)
            curve(16, 12, 20.4, 18.2, 20.4, 12)
            to(8, 12)
            curve(8, 5.8, 3.6, 12, 3.6, 5.8)
            to(15.6, 5.8)
        case .find: // A lens over a beat.
            circle(10.6, 10.6, 7.2)
            line((15.8, 15.8), (20.6, 20.6))
            line((7, 11), (8.6, 11), (10, 8), (11.8, 13.2), (12.8, 11), (14.2, 11))
        case .target: // Rings and the middle.
            ring()
            circle(12, 12, 4.4)
            dot(12, 12)
        case .flame: // A flame.
            move(12.6, 3.2)
            curve(18.8, 14, 13.4, 7.6, 18.8, 8.8)
            curve(12, 20.8, 18.8, 18, 15.8, 20.8)
            curve(5.2, 14, 8.2, 20.8, 5.2, 18)
            curve(8, 8.8, 5.2, 11.6, 6.6, 10)
            curve(10.4, 11.4, 8.4, 10.4, 9.4, 11.4)
            curve(12.6, 3.2, 12.6, 9.6, 11, 6)
            p.closeSubpath()
        case .trophy: // A cup with two handles.
            move(7.2, 3.8)
            to(16.8, 3.8)
            to(16.8, 9)
            curve(12, 14.6, 16.8, 12.4, 14.8, 14.6)
            curve(7.2, 9, 9.2, 14.6, 7.2, 12.4)
            p.closeSubpath()
            mirrored {
                move(7.2, 6)
                to(3.6, 6)
                curve(7.6, 11.2, 3.6, 9, 5, 11)
            }
            line((12, 14.6), (12, 20.2))
            line((8, 20.2), (16, 20.2))
        case .medal: // A medal on its ribbon.
            circle(12, 14.8, 5.8)
            mirrored { line((7, 3.4), (9.6, 9.5)) }
            line((7, 3.4), (17, 3.4))
            line((11.2, 13.4), (12.4, 12.6), (12.4, 17))
        case .flag: // A flag.
            line((5.4, 3.4), (5.4, 20.6))
            move(5.4, 4.8)
            curve(12.4, 5, 7.6, 3.6, 10, 3.8)
            curve(19.4, 5, 14.8, 6.2, 17.2, 6.2)
            to(19.4, 13.6)
            curve(12.4, 13.6, 17.2, 14.8, 14.8, 14.8)
            curve(5.4, 13.4, 10, 12.4, 7.6, 12.2)
        case .gauge: // A dial and its needle.
            arc(12, 13.6, 8.8, 152, 388)
            circle(12, 13.6, 1.7)
            line((13.2, 12.4), (16, 9.2))
        case .curve: // A line that bends upward over its axes.
            move(3.8, 3.8)
            to(3.8, 17.8)
            curve(6.2, 20.2, 3.8, 19.2, 4.8, 20.2)
            to(20.2, 20.2)
            move(7.8, 16)
            curve(19.4, 4.6, 14.6, 15.6, 18.4, 11.6)
        case .bars: // Three bars.
            box(3.4, 12, 4.6, 8.6, 1.6)
            box(9.7, 3.4, 4.6, 17.2, 1.6)
            box(16, 8, 4.6, 12.6, 1.6)
        case .body: // A waist, drawn in.
            mirrored {
                move(7.4, 3.4)
                curve(9, 12, 7.4, 7, 9, 8.6)
                curve(6.4, 20.6, 9, 15.4, 6.4, 16.8)
                line((3, 9.4), (5.6, 12), (3, 14.6))
            }
        case .bed: // A bed, made.
            line((3.2, 5.6), (3.2, 19))
            line((3.2, 16), (20.8, 16))
            move(20.8, 19)
            to(20.8, 12.6)
            curve(17.6, 9.4, 20.8, 10.8, 19.4, 9.4)
            to(11.2, 9.4)
            to(11.2, 16)
            circle(7.2, 11.8, 1.8)
        case .quiet: // A crescent, asleep.
            crescent()
            line((15.8, 3.8), (20, 3.8), (15.8, 8.8), (20, 8.8))
        case .focus: // A crescent in a ring: a Focus.
            circle(12, 12, 9)
            small(0.5, 12, 12) { crescent() }
        case .stages: // A night's stages, step by step.
            line((3.2, 6), (7.6, 6), (7.6, 18), (12, 18), (12, 10), (16.4, 10), (16.4, 14.4), (20.8, 14.4))
        case .sunrise: // The sun over the horizon.
            line((3, 17), (21, 17))
            line((8.4, 20.6), (15.6, 20.6))
            arc(12, 17, 4.8, 180, 360)
            line((12, 5.6), (12, 8.4))
            mirrored { line((4.3, 9.3), (6.2, 11.2)) }
        case .dayEnds: // The sun going down.
            line((3, 17), (21, 17))
            line((8.4, 20.6), (15.6, 20.6))
            arc(12, 17, 4.8, 180, 360)
            line((12, 3.2), (12, 8.8))
            line((9.4, 6.4), (12, 9), (14.6, 6.4))
        case .alarm: // An alarm clock.
            circle(12, 13, 7.4)
            line((12, 9), (12, 13), (14.6, 14.8))
            mirrored {
                line((3.2, 6.4), (6.4, 3.6))
                line((6.6, 18.6), (4.8, 20.6))
            }
        case .clock: // A clock.
            ring()
            line((12, 7), (12, 12), (15.4, 14))
        case .timer: // A stopwatch.
            circle(12, 13.4, 7.4)
            line((9.4, 3.2), (14.6, 3.2))
            line((12, 3.2), (12, 6))
            line((12, 13.4), (15, 10.4))
        case .hourglass: // Sand running.
            line((5.8, 3.4), (18.2, 3.4))
            line((5.8, 20.6), (18.2, 20.6))
            mirrored {
                move(7.4, 3.4)
                to(7.4, 6.4)
                curve(12, 12, 7.4, 9.6, 12, 9.6)
                curve(7.4, 17.6, 12, 14.4, 7.4, 14.4)
                to(7.4, 20.6)
            }
        case .calendar: // A page of the calendar.
            box(3.6, 5, 16.8, 15.6, 3)
            line((3.6, 10), (20.4, 10))
            line((8, 3), (8, 6.8))
            line((16, 3), (16, 6.8))
            dot(8.2, 15)
            dot(12, 15)
        case .sync: // Two arrows, round and round.
            arc(12, 12, 8.2, 180, 318)
            to(20.2, 8.4)
            line((20.2, 3.8), (20.2, 8.4), (15.6, 8.4))
            arc(12, 12, 8.2, 0, 138)
            to(3.8, 15.6)
            line((3.8, 20.2), (3.8, 15.6), (8.4, 15.6))
        case .restore: // The clock turned back.
            move(3.8, 8.4)
            arc(12, 12, 8.4, 222, 540, joined: true)
            line((3.8, 3.8), (3.8, 8.4), (8.4, 8.4))
            line((12, 7.6), (12, 12), (15, 13.8))
        case .pause: // Two bars in a ring.
            ring()
            line((9.8, 9), (9.8, 15))
            line((14.2, 9), (14.2, 15))
        case .record: // A record button.
            ring()
            circle(12, 12, 3.4)
        case .leaf: // A leaf.
            move(6.8, 17.2)
            curve(20, 4, 1.4, 8.6, 9.4, 4)
            curve(6.8, 17.2, 20.4, 15.2, 13.6, 21.6)
            line((3.6, 20.4), (13, 11))
        case .batteryLow: // A battery, nearly empty.
            box(2.8, 6.4, 15.8, 11.2, 3)
            line((21.2, 10.4), (21.2, 13.6))
            line((6.8, 10.4), (6.8, 13.6))
        case .bolt: // A charge.
            move(13.6, 3.2)
            to(5, 13.6)
            to(11.4, 13.6)
            to(10.4, 20.8)
            to(19, 10.4)
            to(12.6, 10.4)
            p.closeSubpath()
        case .sun: // The sun: a screen that stays lit.
            circle(12, 12, 3.8)
            for turn in stride(from: CGFloat(0), to: 360, by: 45) {
                turned(turn) { line((12, 3), (12, 4.8)) }
            }
        case .phone: // A phone.
            box(6, 2.8, 12, 18.4, 3.2)
            line((10.6, 17.6), (13.4, 17.6))
        case .lockScreen: // A phone, locked.
            move(8.6, 20.4)
            to(6.2, 20.4)
            curve(3.6, 17.8, 4.7, 20.4, 3.6, 19.3)
            to(3.6, 6.2)
            curve(6.2, 3.6, 3.6, 4.7, 4.7, 3.6)
            to(11.6, 3.6)
            curve(14.2, 6.2, 13.1, 3.6, 14.2, 4.7)
            box(11.8, 13.6, 8.8, 7, 2)
            move(13.8, 13.6)
            to(13.8, 11.8)
            curve(18.6, 11.8, 13.8, 8.6, 18.6, 8.6)
            to(18.6, 13.6)
        case .tabBar: // The bar at the foot of the screen, going down.
            box(3.6, 3.6, 16.8, 16.8, 4)
            line((3.6, 15.4), (20.4, 15.4))
            line((9.2, 8.2), (12, 11), (14.8, 8.2))
        case .food: // A fork and a knife.
            move(4.2, 3.6)
            to(4.2, 7.8)
            curve(7.6, 11.2, 4.2, 9.7, 5.7, 11.2)
            curve(11, 7.8, 9.5, 11.2, 11, 9.7)
            to(11, 3.6)
            line((7.6, 3.6), (7.6, 20.4))
            move(19, 20.4)
            to(19, 3.6)
            curve(15, 13.4, 16, 4.8, 15, 8.6)
            to(19, 13.4)
        case .water: // A drop.
            move(12, 3.2)
            curve(18.6, 14, 14.2, 6.2, 18.6, 9.8)
            curve(12, 20.6, 18.6, 17.8, 15.8, 20.6)
            curve(5.4, 14, 8.2, 20.6, 5.4, 17.8)
            curve(12, 3.2, 5.4, 9.8, 9.8, 6.2)
            p.closeSubpath()
        case .cup: // A cup of coffee.
            move(3.8, 9)
            to(16.4, 9)
            to(16.4, 15)
            curve(11.6, 19.8, 16.4, 17.8, 14.4, 19.8)
            to(8.6, 19.8)
            curve(3.8, 15, 5.8, 19.8, 3.8, 17.8)
            p.closeSubpath()
            move(16.4, 10.6)
            curve(16.2, 16.4, 21.8, 9.8, 21.6, 16.6)
            line((8, 3.6), (8, 5.6))
            line((12.2, 3.6), (12.2, 5.6))
        case .scale: // A bathroom scale.
            box(3.6, 3.6, 16.8, 16.8, 4)
            arc(12, 13.4, 5.6, 205, 335)
            line((12, 13), (13.8, 10.6))
        case .pills: // A capsule.
            turned(-45) {
                box(2.8, 7.8, 18.4, 8.4, 4.2)
                line((12, 7.8), (12, 16.2))
            }
        case .medicine: // A bottle of medicine.
            box(7.4, 3, 9.2, 4.2, 1.4)
            box(5.6, 7.2, 12.8, 13.8, 3)
            line((12, 11.4), (12, 16.8))
            line((9.3, 14.1), (14.7, 14.1))
        case .stethoscope: // A doctor's stethoscope.
            line((6.4, 3.8), (4.6, 3.8), (4.6, 8.4))
            move(4.6, 8.4)
            curve(9.2, 13, 4.6, 11, 6.6, 13)
            curve(13.8, 8.4, 11.8, 13, 13.8, 11)
            line((13.8, 8.4), (13.8, 3.8), (12, 3.8))
            move(9.2, 13)
            to(9.2, 15.8)
            curve(13.8, 20.4, 9.2, 18.6, 11.2, 20.4)
            curve(18.4, 15.8, 16.4, 20.4, 18.4, 18.6)
            to(18.4, 13.6)
            circle(18.4, 11.4, 2.2)
        case .lungs: // Two lungs.
            line((12, 3.4), (12, 10.4))
            mirrored {
                line((12, 10.4), (9.4, 12.4))
                move(9.4, 8.2)
                curve(3.2, 17.6, 7.6, 5.2, 3.2, 12.4)
                curve(6.2, 19.8, 3.2, 20, 4.6, 20.4)
                curve(9.4, 16.2, 8.4, 19, 9.4, 18.8)
                p.closeSubpath()
            }
        case .wind: // Air, moving.
            arc(9.8, 6.4, 2.6, 190, 450)
            to(3.2, 9)
            arc(17.2, 9.2, 3.2, 200, 450)
            to(3.2, 12.4)
            move(3.2, 15.8)
            to(12.6, 15.8)
            arc(12.6, 18.2, 2.4, 270, 520, joined: true)
        case .weather: // The sun behind a cloud.
            small(0.84, 10.4, 14.2) { cloud() }
            arc(16.2, 8.6, 3.6, 215, 395)
            line((16.2, 2.6), (16.2, 2.61))
            line((20.6, 4.2), (20.61, 4.2))
        case .cloud: // A cloud.
            cloud()
        case .mountains: // Two peaks.
            line((2.8, 19), (9.2, 6), (15.6, 19), (2.8, 19))
            line((13.4, 14.2), (16.4, 9.8), (21.2, 19), (15.6, 19))
        case .place: // A pin on the map.
            move(12, 20.8)
            curve(5, 10.2, 8.2, 17.4, 5, 13.8)
            curve(12, 3.2, 5, 6.2, 8, 3.2)
            curve(19, 10.2, 16, 3.2, 19, 6.2)
            curve(12, 20.8, 19, 13.8, 15.8, 17.4)
            p.closeSubpath()
            circle(12, 10.2, 2.5)
        case .globe: // The world.
            ring()
            p.addEllipse(in: CGRect(x: 8, y: 3.4, width: 8, height: 17.2))
            line((3.4, 12), (20.6, 12))
        case .temperature: // A thermometer, in degrees.
            thermometer()
            circle(17.2, 6, 2.4)
        case .skinTemperature: // A thermometer, more or less than normal.
            thermometer()
            line((17.4, 4), (17.4, 9.2))
            line((14.8, 6.6), (20, 6.6))
            line((14.8, 13.4), (20, 13.4))
        case .warm: // A thermometer, and heat rising.
            thermometer()
            for x in [CGFloat(15.8), 20] {
                move(x, 13)
                curve(x, 8.6, x - 2, 11.4, x + 2, 10.2)
                curve(x, 4.2, x - 2, 7, x + 2, 5.8)
            }
        case .ruler: // A ruler.
            turned(-45) {
                box(2.6, 7.8, 18.8, 8.4, 2)
                line((7.4, 7.8), (7.4, 11))
                line((12, 7.8), (12, 12))
                line((16.6, 7.8), (16.6, 11))
            }
        case .appIcon: // An app on the Home Screen, with its badge.
            move(13, 4.6)
            to(8.2, 4.6)
            curve(3.6, 9.2, 5.4, 4.6, 3.6, 6.4)
            to(3.6, 15.8)
            curve(8.2, 20.4, 3.6, 18.6, 5.4, 20.4)
            to(14.8, 20.4)
            curve(19.4, 15.8, 17.6, 20.4, 19.4, 18.6)
            to(19.4, 11)
            circle(18.4, 5.6, 2.6)
        case .widgets: // Three widgets.
            box(3.4, 3.4, 7.2, 7.2, 2.2)
            box(13.4, 3.4, 7.2, 7.2, 2.2)
            box(3.4, 13.4, 17.2, 7.2, 2.2)
        case .motion: // A ring that stands still.
            circle(12, 12, 3.6)
            for start in stride(from: 0.0, to: 360, by: 45) { arc(12, 12, 8.8, start - 8, start + 8) }
        case .palette: // A palette of colours.
            move(12, 20.6)
            curve(3.4, 12, 7.2, 20.6, 3.4, 16.8)
            curve(12, 3.4, 3.4, 7.2, 7.2, 3.4)
            curve(20.6, 10.8, 16.8, 3.4, 20.6, 6.6)
            curve(16.6, 14.6, 20.6, 13.2, 19, 14.6)
            to(15.2, 14.6)
            curve(13.8, 17.6, 13, 14.6, 12.6, 16.2)
            curve(12, 20.6, 14.8, 19, 14, 20.6)
            p.closeSubpath()
            dot(7.8, 12.8)
            dot(9.6, 8.2)
            dot(14.6, 7.8)
        case .write: // A pencil on paper.
            move(11, 4.6)
            to(6.6, 4.6)
            curve(3.8, 7.4, 5, 4.6, 3.8, 5.8)
            to(3.8, 17.4)
            curve(6.6, 20.2, 3.8, 19, 5, 20.2)
            to(16.6, 20.2)
            curve(19.4, 17.4, 18.2, 20.2, 19.4, 19)
            to(19.4, 13)
            move(9, 15)
            to(9.6, 11.8)
            to(17.4, 4)
            curve(20, 6.6, 18.6, 2.8, 21.2, 5.4)
            to(12.2, 14.4)
            p.closeSubpath()
        case .chat: // Two people talking.
            move(6, 3.8)
            to(12.8, 3.8)
            curve(15.8, 6.8, 14.5, 3.8, 15.8, 5.1)
            to(15.8, 9.6)
            curve(12.8, 12.6, 15.8, 11.3, 14.5, 12.6)
            to(8.2, 12.6)
            to(4.8, 15.4)
            to(4.8, 12.2)
            curve(3, 9.6, 3.6, 11.8, 3, 10.8)
            to(3, 6.8)
            curve(6, 3.8, 3, 5.1, 4.3, 3.8)
            move(19, 9.2)
            curve(21, 12, 20.2, 9.7, 21, 10.8)
            to(21, 14.8)
            curve(19.2, 17.4, 21, 16, 20.4, 17)
            to(19.2, 20.4)
            to(15.8, 17.6)
            to(11.6, 17.6)
            curve(9.2, 16.2, 10.6, 17.6, 9.8, 17.1)
        case .speech: // Words in a bubble.
            move(6.6, 4)
            to(17.4, 4)
            curve(20.6, 7.2, 19.2, 4, 20.6, 5.4)
            to(20.6, 13.2)
            curve(17.4, 16.4, 20.6, 15, 19.2, 16.4)
            to(11.6, 16.4)
            to(7, 20.4)
            to(7, 16.4)
            curve(3.4, 13.2, 5, 16.4, 3.4, 15.2)
            to(3.4, 7.2)
            curve(6.6, 4, 3.4, 5.4, 4.8, 4)
            line((7.8, 8.4), (16.2, 8.4))
            line((7.8, 12), (13, 12))
        case .reader: // Text in a frame that reads it.
            mirrored {
                move(3.4, 8)
                to(3.4, 6.2)
                curve(6.2, 3.4, 3.4, 4.6, 4.6, 3.4)
                to(8, 3.4)
                move(3.4, 16)
                to(3.4, 17.8)
                curve(6.2, 20.6, 3.4, 19.4, 4.6, 20.6)
                to(8, 20.6)
            }
            line((8, 10), (16, 10))
            line((8, 14), (13, 14))
        case .key: // A key.
            circle(8, 16, 4.6)
            line((11.2, 12.8), (20.2, 3.8))
            line((16.4, 7.6), (19.4, 10.6))
        case .shield: // A shield that holds.
            move(12, 3.2)
            to(19.4, 5.8)
            to(19.4, 11.4)
            curve(12, 20.8, 19.4, 16, 16.2, 19.4)
            curve(4.6, 11.4, 7.8, 19.4, 4.6, 16)
            to(4.6, 5.8)
            p.closeSubpath()
            check(12, 11.8)
        case .memory: // A brain.
            line((12, 5.8), (12, 18.2))
            mirrored {
                move(12, 5.8)
                curve(6.8, 6, 11.8, 2.4, 7, 2.6)
                curve(4.4, 11, 4, 6.4, 3, 9)
                curve(5.8, 17, 2.2, 13, 3, 16.6)
                curve(12, 18.2, 6.4, 21.4, 11.8, 21.4)
                move(8.8, 9.6)
                curve(12, 12, 8.8, 11.2, 10.2, 12)
            }
        case .hidden: // An eye, crossed out.
            line((4, 4), (20, 20))
            move(10.4, 5.8)
            curve(21, 12, 15.4, 5, 19.2, 8.2)
            curve(18.6, 15, 20.4, 13, 19.6, 14.1)
            move(14.4, 17.9)
            curve(3, 12, 9.4, 19.4, 5.2, 16.4)
            curve(6.4, 8.2, 3.8, 10.6, 4.9, 9.2)
        case .summary: // Lines of text, and one more.
            line((4, 5.6), (20, 5.6))
            line((4, 11), (20, 11))
            line((4, 16.4), (10, 16.4))
            line((16.8, 14.6), (16.8, 20.4))
            line((13.9, 17.5), (19.7, 17.5))
        case .wand: // A wand and its sparks.
            turned(-45) {
                box(1.6, 10.1, 14.4, 3.8, 1.4)
                line((11.8, 10.1), (11.8, 13.9))
            }
            line((12.2, 3.2), (12.2, 5.2))
            line((20.8, 11.8), (18.8, 11.8))
            line((20, 4), (18.2, 5.8))
        case .backup: // A drive on the desk.
            box(3.4, 12.6, 17.2, 7.4, 2.4)
            move(3.8, 13.6)
            to(6, 6.2)
            curve(8.4, 4.4, 6.4, 5, 7.2, 4.4)
            to(15.6, 4.4)
            curve(18, 6.2, 16.8, 4.4, 17.6, 5)
            to(20.2, 13.6)
            dot(16.6, 16.3)
        case .storage: // A memory card.
            move(10.4, 3.4)
            to(16.4, 3.4)
            curve(19, 6, 17.8, 3.4, 19, 4.6)
            to(19, 18)
            curve(16.4, 20.6, 19, 19.4, 17.8, 20.6)
            to(7.6, 20.6)
            curve(5, 18, 6.2, 20.6, 5, 19.4)
            to(5, 8.8)
            p.closeSubpath()
            line((11.2, 7.4), (11.2, 10.2))
            line((14.8, 7.4), (14.8, 10.2))
        case .backupNow: // A file on its way up.
            paper()
            line((12, 17.4), (12, 12))
            line((9.4, 14.2), (12, 11.6), (14.6, 14.2))
        case .bringIn: // An arrow into the box.
            tray()
            line((12, 3.2), (12, 14.8))
            line((8.6, 11.4), (12, 14.8), (15.4, 11.4))
        case .share: // An arrow out of the box.
            tray()
            line((12, 14.8), (12, 3.2))
            line((8.6, 6.6), (12, 3.2), (15.4, 6.6))
        case .external: // Out to another place.
            move(10.2, 4.8)
            to(6.6, 4.8)
            curve(3.8, 7.6, 5, 4.8, 3.8, 6)
            to(3.8, 17.4)
            curve(6.6, 20.2, 3.8, 19, 5, 20.2)
            to(16.4, 20.2)
            curve(19.2, 17.4, 18, 20.2, 19.2, 19)
            to(19.2, 13.8)
            line((11.6, 12.4), (20.2, 3.8))
            line((14.6, 3.8), (20.2, 3.8), (20.2, 9.4))
        case .table: // Rows and columns.
            box(3.4, 4.2, 17.2, 15.6, 3)
            line((3.4, 9.4), (20.6, 9.4))
            line((3.4, 14.6), (20.6, 14.6))
            line((9.6, 9.4), (9.6, 19.8))
        case .document: // A page to read.
            paper()
            line((8.8, 13), (15.2, 13))
            line((8.8, 16.6), (12.8, 16.6))
        case .list: // One under the other.
            for y in [CGFloat(6), 12, 18] {
                dot(4.4, y)
                line((8.8, y), (20.4, y))
            }
        case .folder: // A folder.
            move(3.4, 7.4)
            curve(6, 4.8, 3.4, 6, 4.6, 4.8)
            to(9.2, 4.8)
            to(11.8, 7.6)
            to(18, 7.6)
            curve(20.6, 10.2, 19.4, 7.6, 20.6, 8.8)
            to(20.6, 16.8)
            curve(18, 19.4, 20.6, 18.2, 19.4, 19.4)
            to(6, 19.4)
            curve(3.4, 16.8, 4.6, 19.4, 3.4, 18.2)
            p.closeSubpath()
        case .archive: // A box with its lid on.
            box(3.2, 4, 17.6, 5.2, 1.8)
            move(5, 9.2)
            to(5, 17.4)
            curve(7.8, 20.2, 5, 19, 6.2, 20.2)
            to(16.2, 20.2)
            curve(19, 17.4, 17.8, 20.2, 19, 19)
            to(19, 9.2)
            line((10, 13.2), (14, 13.2))
        case .copy: // One sheet over another.
            box(8.6, 8.6, 12, 12, 3)
            move(5.2, 15.4)
            curve(3.4, 12.8, 4.1, 15, 3.4, 14)
            to(3.4, 6.4)
            curve(6.4, 3.4, 3.4, 4.7, 4.7, 3.4)
            to(12.8, 3.4)
            curve(15.4, 5.2, 14, 3.4, 15, 4.1)
        case .trash: // A bin.
            line((4, 6.4), (20, 6.4))
            line((9, 6.4), (9.6, 3.6), (14.4, 3.6), (15, 6.4))
            move(5.8, 6.4)
            to(6.6, 18.2)
            curve(9, 20.6, 6.7, 19.6, 7.6, 20.6)
            to(15, 20.6)
            curve(17.4, 18.2, 16.4, 20.6, 17.3, 19.6)
            to(18.2, 6.4)
            line((10, 10.8), (10, 16.2))
            line((14, 10.8), (14, 16.2))
        case .add: // A plus in a ring.
            ring()
            line((12, 8), (12, 16))
            line((8, 12), (16, 12))
        case .nothing: // A ring, crossed out.
            ring()
            line((5.9, 5.9), (18.1, 18.1))
        case .silence: // A bell, crossed out.
            line((3.8, 3.8), (20.2, 20.2))
            move(9, 4.1)
            curve(17.8, 9.4, 13.4, 2, 17.8, 5)
            curve(18.7, 14.2, 17.8, 11.6, 18.1, 13)
            move(6.2, 9.4)
            curve(4.2, 16.8, 6.1, 13.4, 5.4, 15)
            to(15.8, 16.8)
            move(9.6, 20)
            curve(14.4, 20, 10.8, 21.2, 13.2, 21.2)
        case .sound: // A speaker, playing.
            line((11.4, 4.8), (7.2, 8.6), (3.4, 8.6), (3.4, 15.4), (7.2, 15.4), (11.4, 19.2), (11.4, 4.8))
            arc(11.6, 12, 4.2, -45, 45)
            arc(11.6, 12, 8.6, -45, 45)
        case .voice: // The shape of a voice.
            line((4, 10.4), (4, 13.6))
            line((8, 6.6), (8, 17.4))
            line((12, 3.6), (12, 20.4))
            line((16, 8), (16, 16))
            line((20, 10.4), (20, 13.6))
        case .chip: // A processor.
            box(5.8, 5.8, 12.4, 12.4, 2.8)
            box(9.5, 9.5, 5, 5, 1.2)
            for turn in [CGFloat(0), 90, 180, 270] {
                turned(turn) {
                    line((9.2, 2.8), (9.2, 5.8))
                    line((14.8, 2.8), (14.8, 5.8))
                }
            }
        case .smile: // A smile.
            ring()
            dot(9, 9.8)
            dot(15, 9.8)
            move(8, 14)
            curve(16, 14, 9.6, 17.2, 14.4, 17.2)
        case .gift: // Something new, wrapped.
            box(3.2, 7.8, 17.6, 4.6, 1.6)
            move(5, 12.4)
            to(5, 17.8)
            curve(7.8, 20.6, 5, 19.4, 6.2, 20.6)
            to(16.2, 20.6)
            curve(19, 17.8, 17.8, 20.6, 19, 19.4)
            to(19, 12.4)
            line((12, 7.8), (12, 20.6))
            mirrored {
                move(12, 7.8)
                curve(7.6, 3.4, 11.4, 5.2, 10, 3.2)
                curve(8, 7.8, 5.4, 3.6, 5.2, 7.6)
            }
        case .guides: // An open book.
            line((12, 6.6), (12, 20))
            mirrored {
                move(12, 6.6)
                curve(3.2, 4.8, 9.8, 4.8, 6.6, 4.4)
                to(3.2, 17.6)
                curve(12, 20, 6.6, 17.2, 9.8, 17.8)
            }
        case .gear: // A gear.
            circle(12, 12, 3)
            for tooth in 0 ..< 6 {
                for (radius, offset) in [(CGFloat(6.5), -19.0), (8.9, -12), (8.9, 12), (6.5, 19)] {
                    let angle = (Double(tooth) * 60 + offset) * .pi / 180
                    let point = CGPoint(x: 12 + radius * cos(angle), y: 12 + radius * sin(angle))
                    if tooth == 0, offset == -19 { p.move(to: point) } else { p.addLine(to: point) }
                }
            }
            p.closeSubpath()
        case .bulb: // An idea.
            arc(12, 9.4, 6.2, 128, 412)
            to(15, 17)
            to(9, 17)
            p.closeSubpath()
            line((10, 20.6), (14, 20.6))
        case .bug: // A bug.
            box(7.4, 8.6, 9.2, 12, 4.6)
            move(9, 8.8)
            curve(15, 8.8, 9, 4.6, 15, 4.6)
            mirrored {
                line((7.4, 14.6), (3.4, 14.6))
                line((7.6, 11.4), (4.2, 8.8))
                line((7.8, 17.8), (4.4, 20.2))
                line((9.6, 5.8), (8, 3.4))
            }
        case .beta: // A flask, half full.
            line((7.4, 3.4), (16.6, 3.4))
            move(9.2, 3.4)
            to(9.2, 9)
            to(4.5, 17.2)
            curve(6.6, 20.6, 3.6, 18.8, 4.8, 20.6)
            to(17.4, 20.6)
            curve(19.5, 17.2, 19.2, 20.6, 20.4, 18.8)
            to(14.8, 9)
            to(14.8, 3.4)
            line((6.6, 14.6), (17.4, 14.6))
        }
        return p
    }
}
