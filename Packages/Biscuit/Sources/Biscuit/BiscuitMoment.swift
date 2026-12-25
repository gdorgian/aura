import Foundation

/// Something Biscuit does because of what is going on around it: a drink when the wearer logs water, a wet coat
/// in the rain, a ball when it is pulled down and let go. Drawn in code over the authored art, like `BiscuitPeek`:
/// `BiscuitMotion` moves the body and the eyes, `BiscuitProps` draws what is around it.
public enum BiscuitMoment: String, CaseIterable, Identifiable, Sendable {
    // Water
    /// A quick sip through a straw, for a small log.
    case sip
    /// Empties the glass, for a big one.
    case drink
    /// Its own little cup, steaming.
    case coffee
    /// The day's water goal: drops leap up around it and it shines.
    case splash
    // Weather
    /// Caught by the rain: it gets soaked and shakes itself dry.
    case rain
    /// The first drops surprise it, then its umbrella opens.
    case umbrella
    /// Snow settles on its head and one flake lands on its nose, until it sneezes.
    case snow
    /// Shivers, its breath in the air.
    case cold
    /// Leans into the wind and keeps its hat on.
    case wind
    /// Melts a little behind its sunglasses, by a fan.
    case heat
    /// Lightning: ducks, then peeks out.
    case thunder
    /// Peers through the fog drifting past.
    case fog
    /// The first sun after rain, and a rainbow.
    case clear
    // Its day
    /// The first stretch of the morning.
    case stretch
    /// Tucked under a blanket. Stays until it is ended.
    case tucked
    /// Slow breaths with its eyes closed.
    case breathe
    // Training and wins
    /// Out of breath in a sweatband, slower with every breath.
    case pant
    /// Looks up at a medal, then stands tall with a rosette of its own.
    case proud
    /// Confetti and a party hat.
    case party
    // Company
    /// Leans in close and gives a heart.
    case comfort
    /// Keeps a ball up on its head.
    case ball
    /// Stroked: hearts, for as long as the stroking lasts.
    case purr

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }

    /// How long it moves.
    public var seconds: Double {
        switch self {
        case .sip: 2.6
        case .drink: 4.4
        case .coffee: 4.2
        case .splash: 2.8
        case .rain: 5.6
        case .umbrella: 3.6
        case .snow: 6.2
        case .cold: 4.6
        case .wind: 4.8
        case .heat: 6
        case .thunder: 4.6
        case .fog: 5.4
        case .clear: 4.6
        case .stretch: 3.9
        case .tucked: 1.1
        case .breathe: 9.6
        case .pant: 9
        case .proud: 3.6
        case .party: 3.8
        case .comfort: 4.4
        case .ball: 4.4
        case .purr: 2.4
        }
    }

    /// It keeps its last pose afterwards, until something ends it.
    public var holds: Bool { self == .tucked }

    /// What it goes on wearing afterwards, while the app says so (`BiscuitController.look`).
    var leaves: BiscuitLook? {
        switch self {
        case .umbrella: .umbrella
        case .pant: .sweatband
        case .proud: .rosette
        case .heat: .shades
        case .splash: .fresh
        default: nil
        }
    }

    /// The one frame that tells the whole moment, for Reduce Motion.
    var still: Double {
        switch self {
        case .sip: 1.1
        case .drink: 1.3
        case .coffee: 1.5
        case .splash: 0.9
        case .rain: 2.9
        case .umbrella, .tucked, .pant, .proud: seconds
        case .snow: 3.4
        case .cold: 1.4
        case .wind: 1.6
        case .heat: 2.6
        case .thunder: 0.5
        case .fog: 2.4
        case .clear: 2.6
        case .stretch: 1.7
        case .breathe: 2.2
        case .party: 1.2
        case .comfort: 1.8
        case .ball: 1.6
        case .purr: 1.2
        }
    }

    /// When the ball meets its head, for the app's haptics.
    public static let ballBeats: [Double] = [0.45, 1.13, 1.81, 2.49]

    /// The face at `t`; nil leaves the mood the app set.
    func mood(at t: Double) -> BiscuitMood? {
        switch self {
        case .sip: t < 0.6 ? .curious : t < 1.7 ? .calm : .happy
        case .drink: t < 0.9 ? .curious : t < 2.6 ? .calm : .happy
        case .coffee: t < 0.8 ? .curious : t < 2.6 ? .calm : t < 3.2 ? .surprised : .happy
        case .splash: .delighted
        case .rain: t < 0.7 ? .curious : t < 4.5 ? .focused : .happy
        case .umbrella: t < 0.35 ? .curious : t < 1 ? .surprised : t < 2.8 ? .happy : nil
        case .snow: t < 4.3 ? .curious : t < 4.8 ? .surprised : .happy
        case .cold: t < 3.7 ? .scared : .neutral
        case .wind: t < 3.8 ? .focused : .neutral
        case .heat: t < 4.8 ? .neutral : .happy
        case .thunder: t < 1.9 ? .scared : t < 3.6 ? .curious : .neutral
        case .fog: .curious
        case .clear: t < 1 ? .curious : .delighted
        case .stretch: t < 2.6 ? .calm : .happy
        case .tucked: nil
        case .breathe: .calm
        case .pant: t < 7 ? .happy : .proud
        case .proud: t < 1.2 ? .curious : .proud
        case .party: .delighted
        case .comfort: t < 0.7 ? .curious : t < 3.7 ? .calm : .neutral
        case .ball: t < 3 ? .curious : .delighted
        case .purr: .affectionate
        }
    }
}

/// Something it keeps on or beside it between moments: a still drawing, so holding it costs nothing.
public enum BiscuitLook: String, CaseIterable, Sendable {
    /// Under its open umbrella while it rains.
    case umbrella
    /// The umbrella folded at its side: rain is on its way.
    case umbrellaReady
    /// Sunglasses in the heat.
    case shades
    /// The sweatband of a finished workout.
    case sweatband
    /// The rosette of a new medal.
    case rosette
    /// An empty glass it looks at: the water log is behind.
    case glass
    /// A shine on its coat: the water log is on track.
    case fresh

    /// The moment under way has the same thing, or no room for this one.
    func yields(to moment: BiscuitMoment) -> Bool {
        if moment.leaves == self { return true }
        switch moment {
        case .sip, .drink, .coffee: return self != .sweatband && self != .rosette
        case .rain, .umbrella, .snow, .cold, .wind, .heat, .thunder, .fog, .clear, .splash, .party, .tucked, .ball: return true
        default: return false
        }
    }
}

/// Where a moment has put the body, the eyes and the coat, against rest.
struct BiscuitMotion {
    var x = 0.0, y = 0.0, tilt = 0.0
    /// The base stays planted: the body grows and sags from the ground.
    var scaleX = 1.0, scaleY = 1.0
    var gazeX = 0.0, gazeY = 0.0
    /// Both eyes toward the nose.
    var cross = 0.0
    var lid = 1.0
    /// 0 dry, 1 soaked: the coat goes darker.
    var wet = 0.0
    /// How far its hat is blown over.
    var hat = 0.0

    static func smooth(_ x: Double) -> Double { let x = min(1, max(0, x)); return x * x * (3 - 2 * x) }
    /// 0 to 1 between `a` and `b`.
    static func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double { smooth((t - a) / (b - a)) }
    /// Up over a…b, held, down over c…d.
    static func hold(_ t: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double { ramp(t, a, b) * (1 - ramp(t, c, d)) }
    /// A knock at `at` that rings out: 1 at once, then back and forth to rest.
    static func ring(_ t: Double, at: Double, rate: Double = 2.6, decay: Double = 5.5) -> Double {
        t < at ? 0 : exp(-(t - at) * decay) * cos((t - at) * rate * 2 * .pi) * min(1, (t - at) / 0.05)
    }

    /// Breaths taken by `t` after a workout: 2.3 a second at first, one every two seconds at the end.
    static func pantBreaths(_ t: Double) -> Double {
        let t = min(t, BiscuitMoment.pant.seconds)
        return 2.3 * t - (2.3 - 0.5) * t * t / (2 * BiscuitMoment.pant.seconds)
    }

    init() {}

    init(_ moment: BiscuitMoment, at t: Double) {
        typealias M = BiscuitMotion
        switch moment {
        case .sip:
            let lean = M.hold(t, 0.15, 0.55, 1.5, 1.95)
            x = 5 * lean; tilt = 0.08 * lean
            gazeX = 8 * M.hold(t, 0.05, 0.25, 0.6, 0.75); gazeY = 6 * M.hold(t, 0.05, 0.25, 0.6, 0.75)
            lid = 1 - 0.55 * M.hold(t, 0.6, 0.75, 1.4, 1.6)
            for gulp in [0.95, 1.3] {
                let p = M.hold(t, gulp - 0.12, gulp, gulp, gulp + 0.22)
                scaleX += 0.02 * p; scaleY -= 0.025 * p
            }
        case .coffee:
            let lean = M.hold(t, 0.2, 0.75, 2.2, 2.6)
            x = 4 * lean; tilt = 0.08 * lean
            gazeX = 8 * M.hold(t, 0.05, 0.3, 0.8, 1.0); gazeY = 7 * M.hold(t, 0.05, 0.3, 0.8, 1.0)
            lid = 1 - 0.5 * M.hold(t, 0.9, 1.1, 2.2, 2.4)
            for gulp in [1.2, 1.75] {
                let p = M.hold(t, gulp - 0.14, gulp, gulp, gulp + 0.26)
                scaleX += 0.02 * p; scaleY -= 0.03 * p
            }
            let awake = M.ring(t, at: 2.65)
            scaleY += 0.09 * awake; scaleX -= 0.05 * awake
        case .splash:
            let crouch = M.hold(t, 0, 0.2, 0.25, 0.42), hop = M.hold(t, 0.28, 0.6, 0.6, 0.95)
            y = -24 * hop; scaleY = 1 - 0.14 * crouch + 0.08 * hop; scaleX = 1 + 0.09 * crouch - 0.05 * hop
            let land = M.ring(t, at: 0.95)
            scaleY -= 0.11 * land; scaleX += 0.08 * land
            tilt = 0.07 * sin((t - 1.2) * 7) * M.hold(t, 1.2, 1.4, 2.2, 2.6)
        case .drink:
            let lean = M.hold(t, 0.2, 0.75, 2.55, 3.1)
            x = 5 * lean; tilt = 0.09 * lean
            gazeX = 9 * M.hold(t, 0.05, 0.3, 0.95, 1.1); gazeY = 7 * M.hold(t, 0.05, 0.3, 0.95, 1.1)
            lid = 1 - 0.55 * M.hold(t, 0.95, 1.1, 2.4, 2.6)
            let full = M.hold(t, 1.0, 2.5, 3.0, 4.2)
            scaleX = 1 + 0.06 * full; scaleY = 1 + 0.02 * full
            for gulp in [1.15, 1.55, 1.95, 2.35] {
                let p = M.hold(t, gulp - 0.12, gulp, gulp, gulp + 0.22)
                scaleX += 0.03 * p; scaleY -= 0.035 * p
            }
            // A small hiccup of thanks.
            let hic = M.hold(t, 3.05, 3.17, 3.17, 3.42)
            y = -7 * hic; scaleY += 0.05 * hic
        case .rain:
            gazeY = -9 * M.hold(t, 0.1, 0.35, 0.8, 1.1)
            let huddle = M.hold(t, 0.9, 1.5, 3.3, 3.55)
            scaleX = 1 + 0.03 * huddle; scaleY = 1 - 0.06 * huddle
            wet = M.hold(t, 0.8, 2.6, 3.7, 4.6)
            shake(t, from: 3.5, to: 4.5)
        case .umbrella:
            gazeY = -9 * M.hold(t, 0.1, 0.3, 0.7, 1.0) - 5 * M.hold(t, 1.5, 1.8, 2.4, 2.8)
            let duck = M.hold(t, 0.4, 0.6, 0.8, 1.05)
            scaleY = 1 - 0.1 * duck; scaleX = 1 + 0.06 * duck
            let pop = M.ring(t, at: 1.05)
            scaleY += 0.07 * pop; scaleX -= 0.04 * pop
            tilt = 0.03 * sin((t - 1.4) * 4) * M.hold(t, 1.4, 1.7, 2.4, 3)
        case .cold:
            let shiver = M.hold(t, 0.2, 0.5, 3.4, 3.8) * (0.55 + 0.45 * abs(sin(t * 1.9)))
            x = 1.8 * sin(t * 44) * shiver
            scaleX = 1 - 0.05 * M.hold(t, 0.2, 0.7, 3.4, 3.9); scaleY = 1 - 0.05 * M.hold(t, 0.2, 0.7, 3.4, 3.9)
        case .wind:
            let gust = M.hold(t, 0.2, 0.8, 3.2, 3.9)
            tilt = (0.17 + 0.035 * sin(t * 9)) * gust
            x = -7 * gust + 1.5 * sin(t * 13) * gust
            scaleX = 1 - 0.04 * gust
            gazeX = -7 * gust
            lid = 1 - 0.3 * gust
            hat = (0.13 + 0.05 * sin(t * 15)) * gust
        case .thunder:
            let flinch = M.hold(t, 0.32, 0.42, 1.5, 2.0), again = M.hold(t, 2.62, 2.72, 2.95, 3.4)
            scaleY = 1 - 0.3 * flinch - 0.14 * again; scaleX = 1 + 0.16 * flinch + 0.07 * again
            x = 2 * sin(t * 48) * M.hold(t, 0.42, 0.5, 1.3, 1.7)
            gazeX = 8 * M.hold(t, 1.9, 2.1, 2.5, 2.7) - 8 * M.hold(t, 3.3, 3.5, 3.9, 4.2)
            gazeY = -6 * M.hold(t, 1.9, 2.1, 3.9, 4.2)
        case .fog:
            gazeX = -9 * M.hold(t, 0.4, 0.8, 1.7, 2.0) + 9 * M.hold(t, 2.0, 2.4, 3.5, 3.9)
            x = 0.5 * gazeX; tilt = 0.006 * gazeX
            lid = 1 - 0.35 * M.hold(t, 0.4, 0.8, 3.5, 3.9)
        case .clear:
            gazeY = -9 * M.hold(t, 0.1, 0.4, 0.9, 1.1)
            let up = M.hold(t, 0.9, 1.4, 3.4, 4)
            scaleY = 1 + 0.05 * up; scaleX = 1 - 0.02 * up
            tilt = 0.05 * sin((t - 1.4) * 3.4) * M.hold(t, 1.4, 1.8, 3.2, 3.8)
        case .breathe:
            // In for four seconds and out for four and a half, once and a bit more softly again.
            let breath = 0.5 - 0.5 * cos(2 * .pi * t / 4.8)
            scaleY = 1 + 0.10 * breath - 0.02; scaleX = 1 + 0.045 * breath - 0.01
            lid = 1 - 0.5 * M.hold(t, 0.1, 0.8, 8.6, 9.4)
        case .party:
            let beat = abs(sin(t * 5.2)) * M.hold(t, 0.1, 0.4, 2.8, 3.5)
            y = -13 * beat; scaleY = 1 + 0.05 * beat; scaleX = 1 - 0.02 * beat
            tilt = 0.09 * sin(t * 5.2) * M.hold(t, 0.1, 0.4, 2.8, 3.5)
        case .comfort:
            let near = M.hold(t, 0.1, 0.8, 3.4, 4.2)
            scaleX = 1 + 0.07 * near; scaleY = 1 + 0.05 * near
            tilt = 0.05 * sin(t * 1.7) * near
        case .snow:
            gazeY = -9 * M.hold(t, 0.1, 0.4, 1.7, 2.0)
            cross = 7 * M.hold(t, 2.3, 2.6, 4.0, 4.2)
            gazeY += 7 * M.hold(t, 2.3, 2.6, 4.0, 4.2)
            // Shivers, winds up, sneezes.
            x = 1.1 * sin(t * 46) * M.hold(t, 3.0, 3.3, 3.9, 4.1)
            let wind = M.hold(t, 3.9, 4.25, 4.27, 4.33)
            scaleY = 1 + 0.09 * wind; scaleX = 1 - 0.05 * wind
            tilt = -0.07 * wind
            lid = 1 - 0.85 * M.hold(t, 4.0, 4.2, 4.5, 4.7)
            let sneeze = M.ring(t, at: 4.33)
            scaleY -= 0.17 * sneeze; scaleX += 0.12 * sneeze
        case .heat:
            let sag = M.hold(t, 0.4, 1.7, 4.4, 4.9)
            scaleX = 1 + 0.15 * sag; scaleY = 1 - 0.17 * sag
            tilt = 0.035 * sin(t * 1.6) * sag
            let up = M.ring(t, at: 4.9)
            scaleY += 0.05 * up; scaleX -= 0.03 * up
        case .stretch:
            let crouch = M.hold(t, 0, 0.35, 0.45, 0.8)
            let up = M.hold(t, 0.5, 1.25, 2.2, 2.42)
            scaleY = 1 - 0.09 * crouch + 0.22 * up; scaleX = 1 + 0.06 * crouch - 0.14 * up
            x = 0.9 * sin(t * 52) * M.hold(t, 1.2, 1.5, 2.0, 2.2)
            tilt = 0.05 * sin((t - 0.6) * 1.9) * up
            lid = 1 - 0.8 * M.hold(t, 0.1, 0.35, 2.35, 2.6)
            let down = M.ring(t, at: 2.42)
            scaleY -= 0.10 * down; scaleX += 0.08 * down
        case .tucked:
            scaleX = 1 + 0.05 * M.ramp(t, 0.1, 0.8); scaleY = 1 - 0.07 * M.ramp(t, 0.1, 0.8)
        case .ball:
            let ball = BiscuitProps.ball(at: t)
            x = 0.55 * ball.x * M.hold(t, 0.1, 0.5, 2.6, 3.1)
            gazeX = max(-10, min(10, ball.x * 0.28)) * M.hold(t, 0, 0.2, 3.0, 3.3)
            gazeY = -9 * M.hold(t, 0, 0.15, 2.7, 3.0) + 6 * M.hold(t, 2.8, 3.0, 3.1, 3.3)
            tilt = 0.0022 * ball.x * M.hold(t, 0.1, 0.5, 2.6, 3.1)
            for beat in BiscuitMoment.ballBeats {
                let hit = M.ring(t, at: beat, rate: 2.4, decay: 7)
                scaleY -= 0.11 * hit; scaleX += 0.07 * hit
            }
            let joy = M.hold(t, 3.3, 3.5, 3.5, 3.85)
            y = -10 * joy; scaleY += 0.05 * joy
        case .pant:
            let tired = M.ramp(t, 0, 0.3) * (1 - M.ramp(t, 4.5, 8.6))
            let breath = 0.5 - 0.5 * cos(2 * .pi * M.pantBreaths(t))
            let fade = 1 - M.ramp(t, 8.2, 9)
            let depth = (0.02 + 0.06 * tired) * fade
            scaleY = 1 - 0.05 * tired + depth * breath; scaleX = 1 + 0.04 * tired - 0.4 * depth * breath
            y = 0
            tilt = 0.012 * sin(t * 2.1) * tired
        case .proud:
            gazeY = -11 * M.hold(t, 0.05, 0.3, 1.1, 1.3)
            let swell = M.hold(t, 1.2, 1.6, 3.2, 3.6)
            scaleX = 1 + 0.03 * swell; scaleY = 1 + 0.03 * swell
            let pop = M.ring(t, at: 1.35)
            scaleY += 0.06 * pop; scaleX -= 0.03 * pop
            tilt = 0.05 * M.hold(t, 2.0, 2.3, 2.7, 3.1)
        case .purr:
            tilt = 0.03 * sin(t * 2.6)
            scaleX = 1 + 0.012 * sin(t * 40) ; scaleY = 1
        }
    }

    /// Shaking itself, as a wet animal does: fast, side to side, starting and stopping softly.
    private mutating func shake(_ t: Double, from a: Double, to b: Double) {
        let e = Self.hold(t, a, a + 0.15, b - 0.35, b)
        tilt += 0.13 * sin((t - a) * 30) * e
        x += 5 * sin((t - a) * 30 - 0.6) * e
        scaleX += 0.05 * e
        lid = min(lid, 1 - 0.8 * e)
    }

    func apply(mix: Double, scene: BiscuitScene, to objects: inout [VectorObject]) {
        guard mix > 0, let names = scene.bindings.nameToObject["Noop Aura"] else { return }
        func add(_ node: String, _ key: String, _ value: Double) {
            if let id = names[node] { objects[id].values[key, default: 0] += value * mix }
        }
        func scale(_ node: String, _ key: String, _ value: Double) {
            if let id = names[node] { objects[id].values[key, default: 1] *= 1 + (value - 1) * mix }
        }
        add("Aura gaze", "x", gazeX); add("Aura gaze", "y", gazeY)
        add("Aura eye left", "x", cross); add("Aura eye right", "x", -cross)
        scale("Aura lids", "scaleY", max(0.06, lid))
        if hat != 0 { for node in ["crown", "nightcap", "coach", "cap", "witch", "santa", "headphones"] { add("Outfit " + node, "rotation", hat) } }
        add("Reaction", "x", x); add("Reaction", "y", y + 75 * (1 - scaleY)); add("Reaction", "rotation", tilt)
        scale("Reaction", "scaleX", scaleX); scale("Reaction", "scaleY", scaleY)
    }
}
