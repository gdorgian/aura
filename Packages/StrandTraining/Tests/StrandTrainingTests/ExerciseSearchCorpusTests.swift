import XCTest
@testable import StrandTraining

/// Names people actually type or bring from other apps (Hevy and Strong write "Name (Equipment)"), each
/// with the words the right exercise's title must contain. Every line must land in the top three, so
/// the search works out of the box without anyone reporting a miss.
final class ExerciseSearchCorpusTests: XCTestCase {
    static let corpus: [(String, [String])] = [
        // Chest
        ("Bench Press (Barbell)", ["barbell", "bench", "press"]), ("bench press", ["bench", "press"]),
        ("flat bench", ["bench", "press"]), ("Bench Press (Dumbbell)", ["dumbbell", "bench", "press"]),
        ("db bench", ["dumbbell", "bench", "press"]), ("Incline Bench Press (Barbell)", ["incline", "barbell", "press"]),
        ("Incline Bench Press (Dumbbell)", ["incline", "dumbbell", "press"]), ("incline db press", ["incline", "dumbbell", "press"]),
        ("Decline Bench Press (Barbell)", ["decline", "press"]), ("Close Grip Bench Press", ["close", "grip", "bench"]),
        ("Chest Press (Machine)", ["chest", "press"]), ("Chest Fly (Dumbbell)", ["fly"]), ("Chest Fly (Machine)", ["fly"]),
        ("Butterfly (Pec Deck)", ["fly"]), ("pec fly", ["fly"]), ("Cable Fly Crossovers", ["cable"]),
        ("cable crossover", ["cable", "crossover"]), ("Chest Dip", ["chest", "dip"]), ("dips", ["dip"]),
        ("Push Up", ["push", "up"]), ("pushups", ["push", "up"]), ("Incline Push Ups", ["incline", "push"]),
        ("Decline Push Up", ["decline", "push"]), ("Diamond Push Up", ["diamond", "push"]), ("Floor Press (Barbell)", ["floor", "press"]),
        ("Svend Press", ["svend"]), ("Smith Machine Bench Press", ["smith", "bench"]),
        // Back
        ("Lat Pulldown (Cable)", ["lat", "pulldown"]), ("lat pulldown", ["lat", "pulldown"]),
        ("Lat Pulldown - Close Grip (Cable)", ["close", "pulldown"]), ("Lat Pulldown (Machine)", ["pulldown"]),
        ("Straight Arm Lat Pulldown (Cable)", ["straight", "arm", "pulldown"]), ("Pull Up", ["pull", "up"]),
        ("pullups", ["pull", "up"]), ("Chin Up", ["chin", "up"]), ("chins", ["chin"]), ("Assisted Pull Up", ["assisted", "pull"]),
        ("Seated Cable Row - V Grip (Cable)", ["seated", "row"]), ("Seated Row (Machine)", ["seated", "row"]),
        ("cable row", ["cable", "row"]), ("Bent Over Row (Barbell)", ["bent", "over", "row"]), ("barbell row", ["barbell", "row"]),
        ("Dumbbell Row", ["dumbbell", "row"]), ("one arm db row", ["dumbbell", "row"]), ("T Bar Row", ["t", "bar", "row"]),
        ("Pendlay Row (Barbell)", ["pendlay"]), ("Iso-Lateral Row (Machine)", ["row"]), ("Inverted Row", ["inverted", "row"]),
        ("Face Pull (Cable)", ["face", "pull"]), ("Reverse Fly (Dumbbell)", ["reverse", "fly"]),
        ("Rear Delt Reverse Fly (Machine)", ["rear", "fly"]), ("Back Extension (Hyperextension)", ["back", "extension"]),
        ("hyperextension", ["hyperextension"]), ("Good Morning (Barbell)", ["good", "morning"]),
        ("Shrug (Barbell)", ["barbell", "shrug"]), ("Shrug (Dumbbell)", ["dumbbell", "shrug"]), ("Rack Pull", ["rack", "pull"]),
        ("Pullover (Dumbbell)", ["pullover"]), ("Renegade Row", ["renegade"]), ("Meadows Row", ["meadows"]),
        // Shoulders
        ("Overhead Press (Barbell)", ["press"]), ("ohp", ["overhead", "press"]), ("military press", ["press"]),
        ("Shoulder Press (Dumbbell)", ["dumbbell", "press"]), ("Shoulder Press (Machine)", ["shoulder", "press"]),
        ("Seated Overhead Press (Dumbbell)", ["dumbbell", "press"]), ("Arnold Press (Dumbbell)", ["arnold"]),
        ("Lateral Raise (Dumbbell)", ["lateral", "raise"]), ("lat raises", ["lateral", "raise"]), ("side raises", ["lateral", "raise"]),
        ("Lateral Raise (Cable)", ["cable", "lateral"]), ("Front Raise (Dumbbell)", ["front", "raise"]),
        ("Upright Row (Barbell)", ["upright", "row"]), ("Push Press", ["push", "press"]), ("Landmine Press", ["landmine", "press"]),
        ("Handstand Push Up", ["handstand"]), ("Pike Push Up", ["pike"]), ("Y Raise", ["y", "raise"]),
        // Arms
        ("Bicep Curl (Barbell)", ["barbell", "curl"]), ("Bicep Curl (Dumbbell)", ["dumbbell", "curl"]), ("bicep curls", ["curl"]),
        ("EZ Bar Biceps Curl", ["ez", "curl"]), ("Hammer Curl (Dumbbell)", ["hammer", "curl"]), ("Preacher Curl (Barbell)", ["preacher"]),
        ("Preacher Curl (Machine)", ["preacher"]), ("Concentration Curl", ["concentration", "curl"]), ("Spider Curl", ["spider", "curl"]),
        ("Incline Curl (Dumbbell)", ["incline", "curl"]), ("Cable Curl", ["cable", "curl"]), ("Reverse Curl (Barbell)", ["reverse", "curl"]),
        ("Zottman Curl", ["zottman"]), ("Drag Curl", ["drag", "curl"]), ("Bayesian Curl", ["bayesian"]),
        ("Triceps Pushdown", ["pushdown"]), ("tricep rope pushdown", ["pushdown"]), ("Triceps Rope Pushdown", ["pushdown"]),
        ("Triceps Extension (Cable)", ["tricep", "extension"]), ("Overhead Triceps Extension (Dumbbell)", ["tricep", "extension"]),
        ("overhead tricep extension", ["tricep", "extension"]), ("Skullcrusher (Barbell)", ["skull"]), ("skull crushers", ["skull"]),
        ("Skullcrusher (Dumbbell)", ["skull"]), ("Triceps Kickback (Dumbbell)", ["kickback"]), ("Triceps Dip", ["dip"]),
        ("Bench Dip", ["bench", "dip"]), ("JM Press", ["jm", "press"]), ("Wrist Curl", ["wrist", "curl"]),
        ("Reverse Wrist Curl", ["wrist", "curl"]), ("Wrist Roller", ["wrist", "roller"]),
        // Legs
        ("Squat (Barbell)", ["squat"]), ("back squat", ["squat"]), ("squats", ["squat"]), ("Front Squat", ["front", "squat"]),
        ("Goblet Squat", ["goblet"]), ("Hack Squat (Machine)", ["hack", "squat"]), ("Pendulum Squat (Machine)", ["pendulum"]),
        ("Leg Press (Machine)", ["leg", "press"]), ("leg press", ["leg", "press"]), ("Bulgarian Split Squat", ["bulgarian"]),
        ("Split Squat (Dumbbell)", ["split", "squat"]), ("Lunge (Dumbbell)", ["lunge"]), ("Walking Lunge", ["walking", "lunge"]),
        ("Reverse Lunge", ["reverse", "lunge"]), ("Lateral Lunge", ["lunge"]), ("Curtsy Lunge", ["curtsy"]), ("Step Up", ["step", "up"]),
        ("Leg Extension (Machine)", ["leg", "extension"]), ("leg extensions", ["leg", "extension"]),
        ("Lying Leg Curl (Machine)", ["leg", "curl"]), ("Seated Leg Curl (Machine)", ["leg", "curl"]),
        ("hamstring curl", ["curl"]), ("Nordic Hamstring Curl", ["nordic"]), ("Romanian Deadlift (Barbell)", ["romanian", "deadlift"]),
        ("Romanian Deadlift (Dumbbell)", ["romanian", "deadlift"]), ("rdl", ["romanian", "deadlift"]),
        ("Stiff Leg Deadlift", ["stiff"]), ("Deadlift (Barbell)", ["deadlift"]), ("deadlifts", ["deadlift"]),
        ("Sumo Deadlift", ["sumo", "deadlift"]), ("Trap Bar Deadlift", ["trap", "bar"]), ("hex bar deadlift", ["trap", "bar"]),
        ("Hip Thrust (Barbell)", ["hip", "thrust"]), ("hip thrusts", ["hip", "thrust"]), ("Glute Bridge", ["glute", "bridge"]),
        ("Single Leg Glute Bridge", ["glute", "bridge"]), ("Glute Kickback (Machine)", ["kickback"]), ("Cable Pull Through", ["pull", "through"]),
        ("Hip Abduction (Machine)", ["abduction"]), ("Hip Adduction (Machine)", ["adduction"]), ("inner thigh", ["adduction"]),
        ("outer thigh", ["abduction"]), ("Standing Calf Raise (Machine)", ["calf"]), ("Seated Calf Raise", ["seated", "calf"]),
        ("calf raises", ["calf"]), ("Calf Press (Machine)", ["calf"]), ("Pistol Squat", ["pistol"]), ("Wall Sit", ["wall", "sit"]),
        ("Box Jump", ["box", "jump"]), ("Jump Squat", ["jump", "squat"]), ("Sissy Squat", ["sissy"]), ("Belt Squat", ["belt", "squat"]),
        ("Zercher Squat", ["zercher"]), ("Overhead Squat", ["overhead", "squat"]), ("Smith Machine Squat", ["smith", "squat"]),
        // Core
        ("Plank", ["plank"]), ("Side Plank", ["side", "plank"]), ("Crunch", ["crunch"]), ("Cable Crunch", ["cable", "crunch"]),
        ("Crunch (Machine)", ["crunch"]), ("Sit Up", ["sit", "up"]), ("situps", ["sit", "up"]), ("Hanging Leg Raise", ["hanging", "leg", "raise"]),
        ("Hanging Knee Raise", ["knee", "raise"]), ("Knee Raise Parallel Bars", ["knee", "raise"]), ("captains chair", ["captain"]),
        ("Leg Raise", ["leg", "raise"]), ("Russian Twist", ["russian", "twist"]), ("Ab Wheel", ["roll"]), ("ab roller", ["roll"]),
        ("Dead Bug", ["dead", "bug"]), ("Bird Dog", ["bird", "dog"]), ("Mountain Climber", ["mountain", "climber"]),
        ("Bicycle Crunch", ["bicycle", "crunch"]), ("V Up", ["v", "up"]), ("Hollow Hold", ["hollow"]), ("Toes to Bar", ["toe", "bar"]),
        ("L-Sit", ["l", "sit"]), ("Dragon Flag", ["dragon", "flag"]), ("Flutter Kicks", ["flutter"]), ("Pallof Press", ["pallof"]),
        ("Cable Woodchop", ["woodchop"]), ("Oblique Crunch", ["oblique", "crunch"]), ("Reverse Crunch", ["reverse", "crunch"]),
        ("Heel Touches", ["heel", "touch"]), ("Superman", ["superman"]), ("Side Bend (Dumbbell)", ["side", "bend"]),
        // Full body and conditioning
        ("Burpee", ["burpee"]), ("Jumping Jack", ["jumping", "jack"]), ("Kettlebell Swing", ["kettlebell", "swing"]),
        ("kb swings", ["kettlebell", "swing"]), ("Turkish Get Up", ["turkish"]), ("Farmers Walk", ["farmer"]), ("farmer carry", ["farmer"]),
        ("Thruster (Barbell)", ["thruster"]), ("Clean and Jerk", ["clean", "jerk"]), ("Power Clean", ["power", "clean"]),
        ("Hang Clean", ["hang", "clean"]), ("Snatch", ["snatch"]), ("Clean and Press", ["clean", "press"]),
        ("Sled Push", ["sled", "push"]), ("Wall Ball", ["wall", "ball"]), ("Battle Ropes", ["rope"]), ("Medicine Ball Slam", ["slam"]),
        ("Rope Climb", ["rope", "climb"]), ("Muscle Up", ["muscle", "up"]), ("Bear Crawl", ["bear", "crawl"]),
        ("High Knees", ["high", "knee"]), ("Jump Rope", ["jump", "rope"]), ("skipping", ["jump", "rope"]),
        // Cardio machines and sports
        ("Running", ["run"]), ("Treadmill", ["treadmill"]), ("Walking", ["walk"]), ("Cycling", ["bicycle"]),
        ("Stationary Bike", ["bike"]), ("spin bike", ["bike"]), ("Rowing Machine", ["rowing"]), ("rower", ["rowing"]),
        ("Elliptical Trainer", ["elliptical"]), ("Stair Machine", ["stair"]), ("stairmaster", ["stair"]), ("Swimming", ["swimming"]),
        ("Boxing", ["boxing"]), ("Assault Bike", ["bike"]), ("Air Bike", ["air", "bike"]),
        // Stretch and mobility
        ("Downward Dog", ["downward", "dog"]), ("Child's Pose", ["child"]), ("Cat Cow", ["cat"]), ("Pigeon Pose", ["pigeon"]),
        ("Hamstring Stretch", ["hamstring", "stretch"]), ("Hip Flexor Stretch", ["hip", "flexor"]), ("Foam Roll", ["foam"]),
    ]

    func testEveryEverydayNameLandsInTheTopThree() {
        let library = TrainingExerciseLibrary.all
        let names = Dictionary(uniqueKeysWithValues: library.map {
            ($0.id, [ExerciseSearch.Name($0.title)] + $0.aliases.map(ExerciseSearch.Name.init))
        })
        var misses: [String] = []
        for (text, words) in Self.corpus {
            guard let q = ExerciseSearch.query(text) else { misses.append(text); continue }
            let top = library.compactMap { e in ExerciseSearch.rank(e, names[e.id] ?? [], q).map { (e.title, $0) } }
                .sorted { $0.1 < $1.1 }.prefix(3).map(\.0)
            let want = words.map { ExerciseSearch.tokens($0).first ?? $0 }
            let hit = top.contains { title in
                let have = ExerciseSearch.tokens(title)
                return want.allSatisfy { w in have.contains { $0 == w || $0.hasPrefix(w) } }
            }
            if !hit { misses.append("\(text) -> \(top)") }
        }
        XCTAssertTrue(misses.isEmpty, "\(misses.count) of \(Self.corpus.count) missed:\n" + misses.joined(separator: "\n"))
    }
}
