import Foundation

/// Exercises Noop Aura adds beside the bundled ExerciseDB catalogue: common gym movements that catalogue
/// lacks (suspension trainer, sled, battle rope, hip-thrust and lunge variants, conditioning machines,
/// core holds). Authored here from the movement itself — name, muscles, equipment, how it is measured —
/// so it carries no third-party text, instructions or media.
///
/// Ids are `aura:<slug>` and never change once shipped: a logged set refers to the exercise by id.
public enum AuraExerciseCatalog {
    /// Bumped when an entry changes in a way stored copies should pick up.
    public static let contentVersion = 1

    public static let exercises: [TrainingExercise] = coreAndAbs + chest + back + shoulders + arms + legs
        + conditioning + clipAdditions + climbing

    // MARK: Core

    private static let coreAndAbs: [TrainingExercise] = [
        e("ab-wheel-rollout", "Ab Wheel Rollout", .bodyweightReps, "abdominals", ["obliques", "lats"], ["ab-wheel"]),
        e("suspension-rollout", "Suspension Rollout", .bodyweightReps, "abdominals", ["lats", "front_delts"], ["suspension-trainer"]),
        e("landmine-anti-rotation", "Landmine Anti-Rotation", .weightReps, "obliques", ["abdominals", "front_delts"], ["barbell"]),
        e("arch-hold", "Arch Hold", .duration, "lower_back", ["glutes", "upper_back"], ["bodyweight"],
          aliases: ["Superman Hold"]),
        e("reverse-plank", "Reverse Plank", .duration, "glutes", ["hamstrings", "lower_back"], ["bodyweight"],
          aliases: ["Back Plank"]),
        e("bicycle-crunch", "Bicycle Crunch", .bodyweightReps, "obliques", ["abdominals", "hip_flexors"], ["bodyweight"],
          aliases: ["Bicycle Crunches"]),
        e("bird-dog", "Bird Dog", .bodyweightReps, "lower_back", ["glutes", "abdominals"], ["bodyweight"]),
        e("cable-core-rotation", "Cable Core Rotation", .weightReps, "obliques", ["abdominals"], ["cable"]),
        e("cable-pallof-press", "Cable Pallof Press", .weightReps, "obliques", ["abdominals"], ["cable"],
          aliases: ["Pallof Press"]),
        e("cable-woodchop", "Cable Woodchop", .weightReps, "obliques", ["abdominals", "front_delts"], ["cable"],
          aliases: ["Wood Chop"]),
        e("dumbbell-woodchop", "Dumbbell Woodchop", .weightReps, "obliques", ["abdominals", "front_delts"], ["dumbbell"]),
        e("suspension-crunch", "Suspension Crunch", .bodyweightReps, "abdominals", ["hip_flexors"], ["suspension-trainer"],
          aliases: ["TRX Crunch"]),
        e("suspension-oblique-crunch", "Suspension Oblique Crunch", .bodyweightReps, "obliques", ["abdominals"], ["suspension-trainer"]),
        e("suspension-pike", "Suspension Pike", .bodyweightReps, "abdominals", ["hip_flexors", "front_delts"], ["suspension-trainer"]),
        e("suspension-plank", "Suspension Plank", .duration, "abdominals", ["obliques", "front_delts"], ["suspension-trainer"]),
        e("suspension-side-plank", "Suspension Side Plank", .duration, "obliques", ["abdominals"], ["suspension-trainer"],
          unilateral: true),
        e("dragon-flag", "Dragon Flag", .bodyweightReps, "lower_abs", ["hip_flexors", "obliques"], ["bench"]),
        e("plank-pull-through", "Dumbbell Plank Pull-Through", .weightReps, "abdominals", ["obliques", "front_delts"], ["dumbbell"]),
        e("heel-touches", "Heel Touches", .bodyweightReps, "obliques", ["abdominals"], ["bodyweight"]),
        e("high-plank", "High Plank", .duration, "abdominals", ["front_delts", "serratus"], ["bodyweight"],
          aliases: ["Straight-Arm Plank"]),
        e("hollow-hold", "Hollow Hold", .duration, "abdominals", ["hip_flexors"], ["bodyweight"],
          aliases: ["Hollow Body Hold"]),
        e("parallel-bar-knee-raise", "Parallel Bar Knee Raise", .bodyweightReps, "lower_abs", ["hip_flexors"], ["dip-bar"],
          aliases: ["Captain's Chair Knee Raise"]),
        e("parallel-bar-l-sit", "L-Sit Hold", .duration, "abdominals", ["hip_flexors", "triceps"], ["dip-bar"]),
        e("lying-knee-raise", "Lying Knee Raise", .bodyweightReps, "lower_abs", ["hip_flexors"], ["bodyweight"]),
        e("pilates-hundred", "Pilates Hundred", .duration, "abdominals", ["hip_flexors"], ["bodyweight"],
          aliases: ["The Hundred"]),
        e("plank-arm-reach", "Plank Arm Reach", .duration, "abdominals", ["obliques", "front_delts"], ["bodyweight"]),
        e("stability-ball-plank", "Stability Ball Plank", .duration, "abdominals", ["obliques"], ["stability-ball"]),
        e("copenhagen-plank", "Copenhagen Plank", .duration, "adductors", ["obliques", "abdominals"], ["bench"],
          unilateral: true),
        e("plank-jack", "Plank Jack", .duration, "abdominals", ["abductors", "front_delts"], ["bodyweight"]),
        e("plank-leg-raise", "Plank Leg Raise", .duration, "abdominals", ["glutes"], ["bodyweight"]),
        e("plank-rotation", "Plank Rotation", .bodyweightReps, "obliques", ["abdominals", "front_delts"], ["bodyweight"]),
        e("leg-circles", "Leg Circles", .bodyweightReps, "lower_abs", ["hip_flexors"], ["bodyweight"]),
        e("scissor-kicks", "Scissor Kicks", .bodyweightReps, "lower_abs", ["hip_flexors"], ["bodyweight"],
          aliases: ["Flutter Kicks"]),
        e("seated-leg-tuck", "Seated Leg Tuck", .bodyweightReps, "lower_abs", ["hip_flexors"], ["bodyweight"]),
        e("band-side-bend", "Band Side Bend", .weightReps, "obliques", [], ["band"]),
        e("toes-to-bar", "Toes to Bar", .bodyweightReps, "lower_abs", ["hip_flexors", "lats"], ["pull-up-bar"]),
        e("butt-up", "Butt-Up", .bodyweightReps, "abdominals", ["front_delts"], ["bodyweight"]),
        e("torso-rotation-machine", "Torso Rotation Machine", .weightReps, "obliques", ["abdominals"], ["machine"]),
        e("suitcase-carry", "Suitcase Carry", .distanceDuration, "obliques", ["forearms", "traps"], ["dumbbell"],
          unilateral: true),
    ]

    // MARK: Chest

    private static let chest: [TrainingExercise] = [
        e("band-chest-fly", "Band Chest Fly", .weightReps, "chest", ["front_delts"], ["band"]),
        e("stability-ball-dumbbell-press", "Stability Ball Dumbbell Press", .weightReps, "chest", ["triceps", "front_delts"],
          ["dumbbell", "stability-ball"]),
        e("suspension-chest-press", "Suspension Chest Press", .bodyweightReps, "chest", ["triceps", "front_delts", "abdominals"],
          ["suspension-trainer"], aliases: ["TRX Chest Press", "TRX Push-Up"]),
        e("suspension-single-arm-chest-press", "Suspension Single-Arm Chest Press", .bodyweightReps, "chest",
          ["triceps", "obliques"], ["suspension-trainer"], unilateral: true),
        e("suspension-fly", "Suspension Fly", .bodyweightReps, "chest", ["front_delts"], ["suspension-trainer"]),
        e("kneeling-cable-crossover", "Kneeling Cable Crossover", .weightReps, "chest", ["front_delts"], ["cable"]),
        e("flat-bench-cable-fly", "Flat Bench Cable Fly", .weightReps, "chest", ["front_delts"], ["cable", "bench"]),
        e("feet-up-bench-press", "Feet-Up Bench Press", .weightReps, "chest", ["triceps", "front_delts"], ["barbell", "bench"]),
        e("iso-lateral-incline-press", "Iso-Lateral Incline Chest Press", .weightReps, "upper_chest", ["triceps", "front_delts"],
          ["machine"]),
        e("pec-deck", "Pec Deck Fly", .weightReps, "chest", ["front_delts"], ["machine"],
          aliases: ["Pec Deck", "Machine Fly", "Butterfly Machine"]),
        e("plate-squeeze-press", "Plate Squeeze Press", .weightReps, "chest", ["triceps", "front_delts"], ["plate"],
          aliases: ["Svend Press"]),
        e("pseudo-planche-push-up", "Pseudo Planche Push-Up", .bodyweightReps, "chest", ["front_delts", "triceps"], ["bodyweight"]),
        e("suspension-pike-push-up", "Suspension Pike Push-Up", .bodyweightReps, "front_delts", ["triceps", "abdominals"],
          ["suspension-trainer"]),
        e("suspension-dip", "Suspension Dip", .bodyweightReps, "triceps", ["chest", "front_delts"], ["suspension-trainer"]),
        e("planche-hold", "Planche Hold", .duration, "front_delts", ["chest", "abdominals"], ["bodyweight"]),
    ]

    // MARK: Back

    private static let back: [TrainingExercise] = [
        e("band-archer-row", "Band Archer Row", .weightReps, "upper_back", ["lats", "rear_delts"], ["band"]),
        e("chest-supported-y-raise", "Chest-Supported Dumbbell Y Raise", .weightReps, "traps", ["rear_delts", "side_delts"],
          ["dumbbell", "bench"]),
        e("dead-hang", "Dead Hang", .duration, "forearms", ["lats"], ["pull-up-bar"]),
        e("band-face-pull", "Band Face Pull", .weightReps, "rear_delts", ["upper_back", "rotator_cuff"], ["band"]),
        e("band-high-row", "Band High Row", .weightReps, "upper_back", ["rear_delts", "lats"], ["band"]),
        e("suspension-row", "Suspension Row", .bodyweightReps, "upper_back", ["lats", "biceps"], ["suspension-trainer"],
          aliases: ["TRX Row", "Inverted Row (Suspension)"]),
        e("suspension-squat-row", "Suspension Squat to Row", .bodyweightReps, "upper_back", ["quadriceps", "biceps"],
          ["suspension-trainer"]),
        e("suspension-power-pull", "Suspension Power Pull", .bodyweightReps, "upper_back", ["obliques", "biceps"],
          ["suspension-trainer"], unilateral: true),
        e("reverse-grip-lat-pulldown", "Reverse-Grip Lat Pulldown", .weightReps, "lats", ["biceps", "upper_back"], ["cable"],
          aliases: ["Underhand Lat Pulldown"]),
        e("wide-grip-lat-pulldown", "Wide-Grip Lat Pulldown", .weightReps, "lats", ["upper_back", "biceps"], ["cable"]),
        e("close-grip-lat-pulldown", "Close-Grip Lat Pulldown", .weightReps, "lats", ["biceps", "upper_back"], ["cable"],
          aliases: ["V-Bar Pulldown"]),
        e("machine-lat-pulldown", "Machine Lat Pulldown", .weightReps, "lats", ["biceps", "upper_back"], ["machine"]),
        e("cross-cable-lat-pulldown", "Cross Cable Lat Pulldown", .weightReps, "lats", ["upper_back"], ["cable"]),
        e("band-pull-apart", "Band Pull-Apart", .weightReps, "rear_delts", ["upper_back", "rhomboids"], ["band"]),
        e("cable-rear-delt-fly", "Cable Rear Delt Fly", .weightReps, "rear_delts", ["upper_back"], ["cable"]),
        e("reverse-pec-deck", "Reverse Pec Deck", .weightReps, "rear_delts", ["upper_back", "rhomboids"], ["machine"],
          aliases: ["Rear Delt Machine Fly"]),
        e("single-arm-reverse-pec-deck", "Single-Arm Reverse Pec Deck", .weightReps, "rear_delts", ["upper_back"], ["machine"],
          unilateral: true),
        e("band-romanian-deadlift", "Band Romanian Deadlift", .weightReps, "hamstrings", ["glutes", "lower_back"], ["band"]),
        e("single-arm-kettlebell-deadlift", "Single-Arm Kettlebell Deadlift", .weightReps, "hamstrings", ["glutes", "forearms"],
          ["kettlebell"], unilateral: true),
        e("jefferson-curl", "Jefferson Curl", .weightReps, "lower_back", ["hamstrings"], ["kettlebell"]),
        e("behind-the-back-barbell-shrug", "Behind-the-Back Barbell Shrug", .weightReps, "traps", [], ["barbell"]),
        e("smith-behind-the-back-shrug", "Smith Machine Behind-the-Back Shrug", .weightReps, "traps", [], ["smith-machine"]),
        e("calf-machine-shrug", "Calf Machine Shrug", .weightReps, "traps", [], ["machine"]),
        e("clean-pull", "Clean Pull", .weightReps, "traps", ["hamstrings", "glutes"], ["barbell"]),
        e("sled-pull", "Sled Pull", .distanceDuration, "upper_back", ["hamstrings", "biceps"], ["sled"],
          aliases: ["Sled Drag"]),
    ]

    // MARK: Shoulders

    private static let shoulders: [TrainingExercise] = [
        e("incline-barbell-shoulder-press", "Incline Barbell Shoulder Press", .weightReps, "front_delts",
          ["upper_chest", "triceps"], ["barbell", "bench"]),
        e("behind-the-neck-push-press", "Behind-the-Neck Push Press", .weightReps, "front_delts",
          ["side_delts", "triceps", "quadriceps"], ["barbell"]),
        e("push-jerk", "Push Jerk", .weightReps, "front_delts", ["triceps", "quadriceps"], ["barbell"]),
        e("split-jerk", "Split Jerk", .weightReps, "front_delts", ["triceps", "quadriceps", "glutes"], ["barbell"]),
        e("smith-overhead-press", "Smith Machine Overhead Press", .weightReps, "front_delts", ["triceps", "side_delts"],
          ["smith-machine"]),
        e("plate-overhead-raise", "Plate Overhead Raise", .weightReps, "front_delts", ["side_delts", "traps"], ["plate"]),
        e("plate-lateral-raise", "Plate Lateral Raise", .weightReps, "side_delts", ["traps"], ["plate"]),
        e("cable-y-raise", "Cable Y Raise", .weightReps, "side_delts", ["traps", "rear_delts"], ["cable"]),
        e("kettlebell-halo", "Kettlebell Halo", .weightReps, "front_delts", ["side_delts", "rear_delts", "abdominals"],
          ["kettlebell"]),
        e("landmine-squat-to-press", "Landmine Squat to Press", .weightReps, "front_delts", ["quadriceps", "glutes", "triceps"],
          ["barbell"]),
        e("dumbbell-devil-press", "Dumbbell Devil Press", .weightReps, "front_delts", ["glutes", "hamstrings", "chest"],
          ["dumbbell"]),
        e("dumbbell-clean-and-jerk", "Dumbbell Clean and Jerk", .weightReps, "front_delts", ["quadriceps", "glutes", "traps"],
          ["dumbbell"]),
        e("wall-walk", "Wall Walk", .bodyweightReps, "front_delts", ["triceps", "abdominals"], ["bodyweight"]),
        e("lying-neck-flexion", "Lying Neck Flexion", .bodyweightReps, "neck", [], ["bodyweight"]),
    ]

    // MARK: Arms

    private static let arms: [TrainingExercise] = [
        e("low-cable-curl", "Low Cable Curl", .weightReps, "biceps", ["forearms"], ["cable"]),
        e("close-grip-ez-bar-curl", "Close-Grip EZ-Bar Curl", .weightReps, "biceps", ["forearms"], ["ez-bar"]),
        e("suspension-biceps-curl", "Suspension Biceps Curl", .bodyweightReps, "biceps", ["forearms"], ["suspension-trainer"]),
        e("barbell-french-press", "Barbell French Press", .weightReps, "triceps", [], ["barbell"]),
        e("dumbbell-skull-crusher", "Dumbbell Skull Crusher", .weightReps, "triceps", [], ["dumbbell", "bench"]),
        e("ez-bar-skull-crusher", "EZ-Bar Skull Crusher", .weightReps, "triceps", [], ["ez-bar", "bench"]),
        e("suspension-triceps-extension", "Suspension Triceps Extension", .bodyweightReps, "triceps", [], ["suspension-trainer"]),
        e("wrist-roller", "Wrist Roller", .weightReps, "forearms", [], ["plate"]),
        e("seated-barbell-wrist-extension", "Seated Barbell Wrist Extension", .weightReps, "forearms", [], ["barbell", "bench"]),
    ]

    // MARK: Legs

    private static let legs: [TrainingExercise] = [
        e("banded-lateral-walk", "Banded Lateral Walk", .weightReps, "abductors", ["glutes"], ["band"],
          aliases: ["Monster Walk"]),
        e("banded-clamshell", "Banded Clamshell", .weightReps, "abductors", ["glutes"], ["band"], unilateral: true),
        e("fire-hydrant", "Fire Hydrant", .bodyweightReps, "abductors", ["glutes"], ["bodyweight"], unilateral: true),
        e("band-glute-kickback", "Band Glute Kickback", .weightReps, "glutes", ["hamstrings"], ["band"], unilateral: true),
        e("glute-kickback-machine", "Glute Kickback Machine", .weightReps, "glutes", ["hamstrings"], ["machine"],
          unilateral: true, aliases: ["Butt Blaster"]),
        e("barbell-box-squat", "Barbell Box Squat", .weightReps, "quadriceps", ["glutes", "hamstrings"],
          ["barbell", "box", "squat-rack"]),
        e("barbell-sumo-squat", "Barbell Sumo Squat", .weightReps, "quadriceps", ["adductors", "glutes"], ["barbell"]),
        e("kettlebell-sumo-squat", "Kettlebell Sumo Squat", .weightReps, "quadriceps", ["adductors", "glutes"], ["kettlebell"]),
        e("sumo-squat", "Sumo Squat", .bodyweightReps, "quadriceps", ["adductors", "glutes"], ["bodyweight"],
          aliases: ["Plié Squat"]),
        e("landmine-squat", "Landmine Squat", .weightReps, "quadriceps", ["glutes", "abdominals"], ["barbell"]),
        e("belt-squat", "Belt Squat", .weightReps, "quadriceps", ["glutes"], ["machine"]),
        e("pendulum-squat", "Pendulum Squat", .weightReps, "quadriceps", ["glutes"], ["machine"]),
        e("smith-narrow-squat", "Smith Machine Narrow-Stance Squat", .weightReps, "quadriceps", ["glutes"], ["smith-machine"]),
        e("zombie-squat", "Zombie Squat", .weightReps, "quadriceps", ["abdominals", "glutes"], ["barbell", "squat-rack"]),
        e("close-stance-dumbbell-squat", "Close-Stance Dumbbell Squat", .weightReps, "quadriceps", ["glutes"], ["dumbbell"]),
        e("sandbag-squat", "Sandbag Squat", .weightReps, "quadriceps", ["glutes", "upper_back"], ["sandbag"]),
        e("shrimp-squat", "Shrimp Squat", .bodyweightReps, "quadriceps", ["glutes"], ["bodyweight"], unilateral: true),
        e("suspension-squat", "Suspension Squat", .bodyweightReps, "quadriceps", ["glutes"], ["suspension-trainer"]),
        e("squat-hold", "Squat Hold", .duration, "quadriceps", ["glutes"], ["bodyweight"], aliases: ["Wall Sit"]),
        e("tiptoe-squat", "Tiptoe Squat", .bodyweightReps, "quadriceps", ["calves"], ["bodyweight"]),
        e("zercher-carry", "Zercher Carry", .distanceDuration, "abdominals", ["upper_back", "biceps", "quadriceps"], ["barbell"]),
        e("single-leg-glute-bridge", "Single-Leg Glute Bridge", .bodyweightReps, "glutes", ["hamstrings"], ["bodyweight"],
          unilateral: true),
        e("single-leg-hip-thrust", "Single-Leg Hip Thrust", .bodyweightReps, "glutes", ["hamstrings"], ["bench"],
          unilateral: true),
        e("dumbbell-single-leg-glute-bridge", "Dumbbell Single-Leg Glute Bridge", .weightReps, "glutes", ["hamstrings"],
          ["dumbbell"], unilateral: true),
        e("dumbbell-single-leg-hip-thrust", "Dumbbell Single-Leg Hip Thrust", .weightReps, "glutes", ["hamstrings"],
          ["dumbbell", "bench"], unilateral: true),
        e("dumbbell-hip-thrust", "Dumbbell Hip Thrust", .weightReps, "glutes", ["hamstrings"], ["dumbbell", "bench"]),
        e("hip-thrust-machine", "Hip Thrust Machine", .weightReps, "glutes", ["hamstrings"], ["machine"]),
        e("single-leg-hip-thrust-machine", "Single-Leg Hip Thrust Machine", .weightReps, "glutes", ["hamstrings"], ["machine"],
          unilateral: true),
        e("smith-hip-thrust", "Smith Machine Hip Thrust", .weightReps, "glutes", ["hamstrings"], ["smith-machine", "bench"]),
        e("dumbbell-frog-pump", "Dumbbell Frog Pump", .weightReps, "glutes", ["adductors"], ["dumbbell"]),
        e("suspension-glute-bridge", "Suspension Glute Bridge", .bodyweightReps, "glutes", ["hamstrings"], ["suspension-trainer"]),
        e("bridge-walkout", "Bridge Walkout", .bodyweightReps, "hamstrings", ["glutes"], ["bodyweight"]),
        e("hamstring-slide", "Hamstring Slide", .bodyweightReps, "hamstrings", ["glutes"], ["bodyweight"],
          aliases: ["Slider Leg Curl"]),
        e("band-bulgarian-split-squat", "Band Bulgarian Split Squat", .weightReps, "quadriceps", ["glutes", "hamstrings"],
          ["band", "bench"], unilateral: true),
        e("barbell-bulgarian-split-squat", "Barbell Bulgarian Split Squat", .weightReps, "quadriceps", ["glutes", "hamstrings"],
          ["barbell", "bench"], unilateral: true),
        e("reverse-lunge", "Reverse Lunge", .bodyweightReps, "quadriceps", ["glutes", "hamstrings"], ["bodyweight"]),
        e("kettlebell-reverse-lunge", "Kettlebell Reverse Lunge", .weightReps, "quadriceps", ["glutes", "hamstrings"],
          ["kettlebell"]),
        e("suspension-reverse-lunge", "Suspension Reverse Lunge", .bodyweightReps, "quadriceps", ["glutes"],
          ["suspension-trainer"], unilateral: true),
        e("side-lunge", "Side Lunge", .bodyweightReps, "quadriceps", ["adductors", "glutes"], ["bodyweight"],
          aliases: ["Lateral Lunge"]),
        e("cable-side-lunge", "Cable Side Lunge", .weightReps, "quadriceps", ["adductors", "glutes"], ["cable"]),
        e("kettlebell-side-lunge", "Kettlebell Side Lunge", .weightReps, "quadriceps", ["adductors", "glutes"], ["kettlebell"]),
        e("suspension-side-lunge", "Suspension Side Lunge", .bodyweightReps, "quadriceps", ["adductors", "glutes"],
          ["suspension-trainer"]),
        e("lateral-squat", "Lateral Squat", .bodyweightReps, "adductors", ["quadriceps", "glutes"], ["bodyweight"]),
        e("band-lunge", "Band Lunge", .weightReps, "quadriceps", ["glutes"], ["band"]),
        e("cable-lunge", "Cable Lunge", .weightReps, "quadriceps", ["glutes"], ["cable"]),
        e("landmine-lunge", "Landmine Lunge", .weightReps, "quadriceps", ["glutes"], ["barbell"]),
        e("sandbag-lunge", "Sandbag Lunge", .weightReps, "quadriceps", ["glutes", "abdominals"], ["sandbag"]),
        e("suspension-lunge", "Suspension Lunge", .bodyweightReps, "quadriceps", ["glutes"], ["suspension-trainer"]),
        e("double-kettlebell-lunge", "Double Kettlebell Lunge", .weightReps, "quadriceps", ["glutes"], ["kettlebell"]),
        e("dumbbell-front-rack-lunge", "Dumbbell Front-Rack Lunge", .weightReps, "quadriceps", ["glutes", "abdominals"],
          ["dumbbell"]),
        e("kettlebell-lunge-and-press", "Kettlebell Lunge and Press", .weightReps, "quadriceps", ["front_delts", "glutes"],
          ["kettlebell"], unilateral: true),
        e("cable-step-up", "Cable Step-Up", .weightReps, "quadriceps", ["glutes"], ["cable", "box"], unilateral: true),
        e("kettlebell-deck-squat", "Kettlebell Deck Squat", .weightReps, "quadriceps", ["glutes", "abdominals"], ["kettlebell"]),
        e("narrow-stance-leg-press", "Narrow-Stance Leg Press", .weightReps, "quadriceps", ["glutes"], ["machine"]),
        e("wide-stance-leg-press", "Wide-Stance Leg Press", .weightReps, "quadriceps", ["glutes", "adductors"], ["machine"]),
        e("band-calf-press", "Band Calf Press", .weightReps, "calves", [], ["band"]),
        e("dumbbell-thruster", "Dumbbell Thruster", .weightReps, "quadriceps", ["front_delts", "triceps", "glutes"], ["dumbbell"]),
        e("landmine-thruster", "Landmine Thruster", .weightReps, "quadriceps", ["front_delts", "triceps"], ["barbell"]),
        e("hang-power-clean", "Hang Power Clean", .weightReps, "glutes", ["hamstrings", "traps", "quadriceps"], ["barbell"]),
        e("split-clean", "Split Clean", .weightReps, "glutes", ["quadriceps", "traps"], ["barbell"]),
        e("sled-push", "Sled Push", .distanceDuration, "quadriceps", ["glutes", "calves", "chest"], ["sled"],
          aliases: ["Prowler Push"]),
        e("downward-dog", "Downward Dog", .duration, "hamstrings", ["calves", "front_delts"], ["bodyweight"]),
    ]

    // MARK: Conditioning

    private static let conditioning: [TrainingExercise] = [
        e("burpee-box-jump", "Burpee Box Jump", .bodyweightReps, "quadriceps", ["glutes", "chest"], ["box"]),
        e("burpee-box-jump-over", "Burpee Box Jump-Over", .bodyweightReps, "quadriceps", ["glutes", "chest"], ["box"]),
        e("burpee-broad-jump", "Burpee Broad Jump", .bodyweightReps, "quadriceps", ["glutes", "chest"], ["bodyweight"]),
        e("bar-facing-burpee", "Bar-Facing Burpee", .bodyweightReps, "quadriceps", ["glutes", "chest"], ["bodyweight"],
          aliases: ["Burpee Over Bar"]),
        e("box-jump", "Box Jump", .bodyweightReps, "quadriceps", ["glutes", "calves"], ["box"]),
        e("lateral-box-jump", "Lateral Box Jump", .bodyweightReps, "quadriceps", ["glutes", "calves"], ["box"]),
        e("frog-jump", "Frog Jump", .bodyweightReps, "quadriceps", ["glutes", "calves"], ["bodyweight"]),
        e("frogger", "Frogger", .bodyweightReps, "quadriceps", ["glutes", "hip_flexors"], ["bodyweight"]),
        e("jumping-lunge", "Jumping Lunge", .bodyweightReps, "quadriceps", ["glutes", "calves"], ["bodyweight"]),
        e("jumping-jacks", "Jumping Jacks", .duration, "calves", ["abductors", "side_delts"], ["bodyweight"]),
        e("high-knee-skip", "High Knee Skip", .duration, "hip_flexors", ["calves", "quadriceps"], ["bodyweight"]),
        e("butt-kicks", "Butt Kicks", .duration, "hamstrings", ["calves"], ["bodyweight"]),
        e("groiners", "Groiners", .bodyweightReps, "hip_flexors", ["adductors", "abdominals"], ["bodyweight"]),
        e("crab-walk", "Crab Walk", .duration, "triceps", ["glutes", "front_delts"], ["bodyweight"]),
        e("double-unders", "Double Unders", .bodyweightReps, "calves", ["quadriceps", "forearms"], ["jump-rope"]),
        e("battle-rope-waves", "Battle Rope Waves", .duration, "front_delts", ["forearms", "abdominals"], ["rope"],
          aliases: ["Battle Ropes"]),
        e("battle-rope-slams", "Battle Rope Slams", .duration, "lats", ["front_delts", "abdominals"], ["rope"]),
        e("battle-rope-circles", "Battle Rope Circles", .duration, "front_delts", ["rear_delts", "forearms"], ["rope"]),
        e("battle-rope-hip-toss", "Battle Rope Hip Toss", .duration, "obliques", ["front_delts", "abdominals"], ["rope"]),
        e("sledgehammer-slam", "Sledgehammer Slam", .repetitions, "obliques", ["lats", "front_delts", "abdominals"],
          ["hammer", "tire"]),
        e("assault-bike", "Assault Bike", .duration, "quadriceps", ["hamstrings", "front_delts"], ["machine"],
          aliases: ["Air Bike", "Echo Bike"]),
        e("skierg", "SkiErg", .duration, "lats", ["triceps", "abdominals"], ["machine"], aliases: ["Ski Erg"]),
        e("rowing-machine", "Rowing Machine", .distanceDuration, "upper_back", ["quadriceps", "lats", "biceps"], ["machine"],
          aliases: ["Rower", "Erg"]),
        e("stair-climber", "Stair Climber", .duration, "quadriceps", ["glutes", "calves"], ["machine"],
          aliases: ["StairMaster", "Stepmill"]),
        e("rucking", "Rucking", .distanceDuration, "quadriceps", ["glutes", "calves", "upper_back"], ["weight-belt"],
          aliases: ["Weighted Walk"]),
    ]

    // MARK: From the high-quality clip set

    /// Movements Gym visual's high-quality clip set shows that neither catalogue had. Each was named from its
    /// clip, so the clip and the entry always show the same movement.
    private static let clipAdditions: [TrainingExercise] = [
        e("band-single-arm-curl", "Band Single-Arm Biceps Curl", .weightReps, "biceps", ["forearms"], ["band"], unilateral: true),
        e("barbell-kneeling-squat", "Barbell Kneeling Squat", .weightReps, "glutes", ["hamstrings"], ["barbell", "squat-rack"]),
        e("barbell-single-leg-calf-raise", "Barbell Single-Leg Calf Raise", .weightReps, "calves", [], ["barbell"], unilateral: true),
        e("barbell-split-snatch", "Barbell Split Snatch", .weightReps, "glutes", ["quadriceps", "front_delts", "traps"], ["barbell"]),
        e("barbell-wrist-rotation", "Barbell Wrist Rotation", .weightReps, "forearms", [], ["barbell", "bench"]),
        e("battle-rope-ski-step", "Battle Rope Ski Step", .duration, "front_delts", ["quadriceps", "glutes"], ["rope"]),
        e("bayesian-cable-curl", "Bayesian Cable Curl", .weightReps, "biceps", ["forearms"], ["cable"]),
        e("bench-dip", "Bench Dip", .bodyweightReps, "triceps", ["chest", "front_delts"], ["bench"]),
        e("cable-squat", "Cable Squat", .weightReps, "quadriceps", ["glutes"], ["cable"]),
        e("cable-standing-pullover", "Cable Standing Pullover", .weightReps, "lats", ["triceps", "abdominals"], ["cable"]),
        e("cross-arm-front-squat", "Cross-Arm Barbell Front Squat", .weightReps, "quadriceps", ["glutes", "abdominals"], ["barbell", "squat-rack"]),
        e("double-kettlebell-squat-and-press", "Double Kettlebell Squat and Press", .weightReps, "quadriceps", ["glutes", "front_delts", "triceps"], ["kettlebell"]),
        e("dumbbell-hex-press", "Dumbbell Hex Press", .weightReps, "chest", ["triceps", "front_delts"], ["dumbbell", "bench"]),
        e("dumbbell-plie-squat", "Dumbbell Plie Squat", .weightReps, "adductors", ["quadriceps", "glutes"], ["dumbbell"]),
        e("frenchie-pull-up", "Frenchie Pull-Up", .bodyweightReps, "lats", ["biceps", "upper_back"], ["pull-up-bar"]),
        e("ghd-sit-up", "GHD Sit-Up", .bodyweightReps, "abdominals", ["hip_flexors"], ["bench"]),
        e("glute-kickback", "Glute Kickback", .bodyweightReps, "glutes", ["hamstrings"], ["bodyweight"]),
        e("inverted-crunch", "Inverted Hanging Crunch", .bodyweightReps, "abdominals", ["hip_flexors"], ["bodyweight"]),
        e("kettlebell-arm-bar", "Kettlebell Arm Bar", .duration, "rotator_cuff", ["front_delts", "obliques"], ["kettlebell"]),
        e("kettlebell-around-the-world", "Kettlebell Around the World", .weightReps, "obliques", ["abdominals", "forearms"], ["kettlebell"]),
        e("kettlebell-single-arm-overhead-press", "Kettlebell Single-Arm Overhead Press", .weightReps, "front_delts", ["triceps", "side_delts"], ["kettlebell"], unilateral: true),
        e("kettlebell-straight-arm-sit-up", "Kettlebell Straight-Arm Sit-Up", .weightReps, "abdominals", ["hip_flexors", "front_delts"], ["kettlebell"]),
        e("kettlebell-tactical-lunge", "Kettlebell Tactical Lunge", .weightReps, "quadriceps", ["glutes", "obliques"], ["kettlebell"]),
        e("kipping-pull-up", "Kipping Pull-Up", .bodyweightReps, "lats", ["biceps", "abdominals", "hip_flexors"], ["pull-up-bar"]),
        e("l-sit-pull-up", "L-Sit Pull-Up", .bodyweightReps, "lats", ["biceps", "abdominals", "hip_flexors"], ["pull-up-bar"]),
        e("landmine-meadows-row", "Landmine Meadows Row", .weightReps, "lats", ["upper_back", "biceps", "rear_delts"], ["barbell"], unilateral: true),
        e("landmine-single-arm-clean-and-press", "Landmine Single-Arm Clean and Press", .weightReps, "front_delts", ["glutes", "quadriceps", "triceps"], ["barbell"], unilateral: true),
        e("legless-rope-climb", "Legless Rope Climb", .bodyweightReps, "lats", ["biceps", "forearms", "abdominals"], ["rope"]),
        e("low-sled-push", "Low Sled Push", .distanceDuration, "quadriceps", ["glutes", "calves"], ["sled"]),
        e("machine-single-leg-calf-raise", "Machine Single-Leg Calf Raise", .weightReps, "calves", [], ["machine"], unilateral: true),
        e("mobility", "Mobility", .duration, "hip_flexors", ["upper_back", "glutes"], ["bodyweight"]),
        e("one-arm-pull-up", "One-Arm Pull-Up", .bodyweightReps, "lats", ["biceps", "forearms"], ["pull-up-bar"], unilateral: true),
        e("one-arm-push-up", "One-Arm Push-Up", .bodyweightReps, "chest", ["triceps", "front_delts", "obliques"], ["bodyweight"], unilateral: true),
        e("plate-loaded-single-arm-pulldown", "Plate-Loaded Single-Arm Pulldown", .weightReps, "lats", ["biceps", "upper_back"], ["machine"], unilateral: true),
        e("plie-squat", "Plie Squat", .bodyweightReps, "adductors", ["quadriceps", "glutes"], ["bodyweight"]),
        e("reverse-nordic-curl", "Reverse Nordic Curl", .bodyweightReps, "quadriceps", ["hip_flexors"], ["bodyweight"]),
        e("reverse-grip-concentration-curl", "Reverse-Grip Concentration Curl", .weightReps, "forearms", ["biceps"], ["dumbbell", "bench"], unilateral: true),
        e("ring-muscle-up", "Ring Muscle-Up", .bodyweightReps, "lats", ["chest", "triceps", "biceps"], ["rings"]),
        e("ring-push-up", "Ring Push-Up", .bodyweightReps, "chest", ["triceps", "front_delts", "abdominals"], ["rings"]),
        e("sandbag-glute-bridge", "Sandbag Glute Bridge", .weightReps, "glutes", ["hamstrings"], ["sandbag"]),
        e("sandbag-good-morning", "Sandbag Good Morning", .weightReps, "hamstrings", ["glutes", "lower_back"], ["sandbag"]),
        e("sandbag-walking-lunge", "Sandbag Walking Lunge", .weightReps, "quadriceps", ["glutes", "hamstrings"], ["sandbag"]),
        e("seated-battle-rope-hip-toss", "Seated Battle Rope Hip Toss", .duration, "obliques", ["abdominals", "front_delts"], ["rope"]),
        e("seated-bent-over-rear-delt-raise", "Seated Bent-Over Rear Delt Raise", .weightReps, "rear_delts", ["upper_back"], ["dumbbell", "bench"]),
        e("single-arm-cable-crossover", "Single-Arm Cable Crossover", .weightReps, "chest", ["front_delts"], ["cable"], unilateral: true),
        e("single-arm-kettlebell-overhead-carry", "Single-Arm Kettlebell Overhead Carry", .distanceDuration, "front_delts", ["obliques", "upper_back"], ["kettlebell"], unilateral: true),
        e("single-leg-kettlebell-clean", "Single-Leg Kettlebell Clean", .weightReps, "glutes", ["hamstrings", "front_delts"], ["kettlebell"], unilateral: true),
        e("smith-romanian-deadlift", "Smith Machine Romanian Deadlift", .weightReps, "hamstrings", ["glutes", "lower_back"], ["smith-machine"]),
        e("spider-crawl", "Spider Crawl", .duration, "abdominals", ["front_delts", "hip_flexors"], ["bodyweight"]),
        e("staggered-single-arm-cable-curl", "Staggered-Stance Single-Arm Cable Curl", .weightReps, "biceps", ["forearms"], ["cable"], unilateral: true),
        e("standing-glute-kickback-machine", "Standing Glute Kickback Machine", .weightReps, "glutes", ["hamstrings"], ["machine"]),
        e("standing-oblique-crunch", "Standing Oblique Crunch", .bodyweightReps, "obliques", ["abdominals"], ["bodyweight"]),
        e("standing-single-arm-cable-row", "Standing Single-Arm Cable Row", .weightReps, "upper_back", ["lats", "biceps"], ["cable"], unilateral: true),
        e("stationary-bike", "Stationary Bike", .duration, "quadriceps", ["hamstrings", "calves"], ["machine"]),
        e("straight-bar-seated-cable-row", "Straight-Bar Seated Cable Row", .weightReps, "upper_back", ["lats", "biceps"], ["cable"]),
        e("stretching", "Stretching", .duration, "hamstrings", ["hip_flexors", "lower_back"], ["bodyweight"]),
        e("suspension-close-grip-push-up", "Suspension Close-Grip Push-Up", .bodyweightReps, "triceps", ["chest", "front_delts"], ["suspension-trainer"]),
        e("suspension-high-row", "Suspension High Row", .bodyweightReps, "rear_delts", ["upper_back", "biceps"], ["suspension-trainer"]),
        e("suspension-hip-drop", "Suspension Hip Drop", .bodyweightReps, "obliques", ["abductors", "glutes"], ["suspension-trainer"]),
        e("suspension-internal-rotation", "Suspension Internal Shoulder Rotation", .bodyweightReps, "rotator_cuff", ["chest"], ["suspension-trainer"]),
        e("suspension-one-arm-push-up", "Suspension One-Arm Push-Up", .bodyweightReps, "chest", ["triceps", "obliques"], ["suspension-trainer"], unilateral: true),
        e("suspension-pistol-squat", "Suspension Pistol Squat", .bodyweightReps, "quadriceps", ["glutes", "hamstrings"], ["suspension-trainer"], unilateral: true),
        e("suspension-punch", "Suspension Punch", .bodyweightReps, "chest", ["front_delts", "obliques"], ["suspension-trainer"]),
        e("suspension-single-arm-row", "Suspension Single-Arm Row", .bodyweightReps, "upper_back", ["lats", "biceps", "obliques"], ["suspension-trainer"], unilateral: true),
        e("t-bar-row", "T-Bar Row", .weightReps, "upper_back", ["lats", "biceps", "rear_delts"], ["barbell"]),
        e("typewriter-pull-up", "Typewriter Pull-Up", .bodyweightReps, "lats", ["biceps", "upper_back"], ["pull-up-bar"]),
        e("lying-single-leg-knee-extension", "Lying Single-Leg Knee Extension", .bodyweightReps, "hamstrings", ["quadriceps"], ["bodyweight"], unilateral: true),
        e("shadow-boxing", "Shadow Boxing", .duration, "front_delts", ["obliques", "triceps", "calves"], ["bodyweight"], aliases: ["Boxing"]),
        e("single-leg-seated-leg-press", "Single-Leg Seated Leg Press", .weightReps, "quadriceps", ["glutes", "hamstrings"], ["machine"], unilateral: true),
        e("spiderman-plank", "Spiderman Plank", .bodyweightReps, "abdominals", ["obliques", "hip_flexors"], ["bodyweight"]),
        e("wall-sit", "Wall Sit", .duration, "quadriceps", ["glutes"], ["bodyweight"]),
    ]

    // MARK: Climbing

    private static let warmFingers = "Warm up your fingers first, and stop if one hurts."
    private static let activeHang = "Keep your shoulders active and your elbows a little bent."

    /// Finger strength, campus board and wall drills. No picture or clip: the body map stands in for one.
    private static let climbing: [TrainingExercise] = [
        e("feet-on-edge-hang", "Feet-On Edge Hang", .duration, "forearms", ["lats"], ["hangboard"],
          steps: ["Stand on a low box or keep your toes on the floor under the board.",
                  "Hold an edge and lean your weight onto your fingers a little at a time.",
                  activeHang]),
        e("hangboard-repeaters", "Hangboard Repeaters", .duration, "forearms", ["lats"], ["hangboard"],
          steps: [warmFingers,
                  "Hang for a few seconds, let go for a few, and keep that rhythm for the whole set.",
                  activeHang]),
        e("hangboard-max-hang", "Hangboard Max Hang", .duration, "forearms", ["lats"], ["hangboard"],
          steps: [warmFingers,
                  "Pick an edge you can hold for about ten seconds and hang with good form.",
                  "Come off before your fingers open, then rest for a few minutes."]),
        e("small-edge-hang", "Small Edge Hang", .duration, "forearms", ["lats"], ["hangboard"],
          steps: [warmFingers,
                  "Move to a smaller edge only when the last one feels easy.",
                  activeHang]),
        e("three-finger-drag-hang", "Three-Finger Drag Hang", .duration, "forearms", ["lats"], ["hangboard"],
          steps: [warmFingers,
                  "Hold the edge with three open fingers and leave the little finger off.",
                  activeHang]),
        e("sloper-hang", "Sloper Hang", .duration, "forearms", ["lats", "upper_back"], ["hangboard"],
          steps: ["Lay your whole palm and fingers on the rounded hold.",
                  "Hang low under the hold and press down through the hand.",
                  activeHang]),
        e("hangboard-pinch-hang", "Hangboard Pinch Hang", .duration, "forearms", ["lats"], ["hangboard"],
          steps: [warmFingers,
                  "Squeeze the hold between your thumb and fingers.",
                  activeHang]),
        e("one-arm-edge-hang", "One-Arm Edge Hang", .duration, "forearms", ["lats", "rear_delts"], ["hangboard"], unilateral: true,
          steps: [warmFingers,
                  "Hang from one hand and use the other on a strap or band for as much help as you need.",
                  "Do both sides, starting with the weaker one."]),
        e("edge-shoulder-pull", "Edge Shoulder Pull", .bodyweightReps, "upper_back", ["forearms", "lats"], ["hangboard"],
          steps: ["Hang from a good edge with straight arms.",
                  "Pull your shoulders down away from your ears without bending your elbows.",
                  "Let them rise again slowly."]),
        e("edge-pull-up", "Edge Pull-Up", .bodyweightReps, "lats", ["forearms", "biceps"], ["hangboard"],
          steps: [warmFingers,
                  "Hang from a good edge and pull until your chin is level with your hands.",
                  "Lower yourself with control."]),
        e("lock-off-hold", "Lock-Off Hold", .duration, "lats", ["biceps", "forearms"], ["pull-up-bar"], unilateral: true,
          steps: ["Pull up with both hands, then shift your weight to one arm.",
                  "Hold your chin above that hand and keep your body still.",
                  "Do both sides, starting with the weaker one."]),
        e("block-edge-lift", "Block Edge Lift", .weightReps, "forearms", ["upper_back"], ["plate"], unilateral: true,
          steps: ["Hang the weight from a small wooden edge on a strap.",
                  "Hold the edge with your fingertips and stand up tall.",
                  "Put the weight down before your fingers open."]),
        e("pinch-block-lift", "Pinch Block Lift", .weightReps, "forearms", ["upper_back"], ["plate"], unilateral: true,
          steps: ["Hang the weight from a wooden block on a strap.",
                  "Squeeze the block between your thumb and fingers and stand up tall.",
                  "Put the weight down before your fingers open."]),
        e("campus-board-touches", "Campus Board Touches", .bodyweightReps, "forearms", ["lats", "biceps"], ["climbing-wall"],
          steps: [warmFingers,
                  "Hang from a low rung, reach up to touch a higher one, and come back.",
                  "Switch the reaching hand each time."]),
        e("campus-board-ladder", "Campus Board Ladder", .bodyweightReps, "forearms", ["lats", "biceps", "abdominals"], ["climbing-wall"],
          steps: [warmFingers,
                  "Climb the rungs hand over hand with your feet off the wall.",
                  "Climb down with control or step off onto the mat."]),
        e("bouldering-session", "Bouldering Session", .duration, "forearms", ["lats", "upper_back", "abdominals"], ["climbing-wall"],
          steps: ["Start with easy problems and build up.",
                  "Rest between tries so each one is a good one.",
                  "Climb down when you can, and land on both feet."]),
        e("limit-bouldering", "Limit Bouldering", .duration, "forearms", ["lats", "biceps", "abdominals"], ["climbing-wall"],
          steps: [warmFingers,
                  "Work on one or two problems that are just too hard for you today.",
                  "Rest for a few minutes between tries."]),
        e("boulder-circuit", "Boulder Circuit", .duration, "forearms", ["lats", "upper_back"], ["climbing-wall"],
          steps: ["Pick four problems that you can finish every time.",
                  "Climb them back to back, then rest for a few minutes.",
                  "Repeat until your form starts to slip."]),
        e("route-climbing", "Route Climbing", .duration, "forearms", ["lats", "upper_back", "quadriceps"], ["climbing-wall"],
          steps: ["Check your knot, harness and belay before you leave the ground.",
                  "Climb at an even pace and shake out on the good holds."]),
        e("wall-traverse", "Wall Traverse", .duration, "forearms", ["lats", "obliques"], ["climbing-wall"],
          steps: ["Stay low and climb sideways along the wall.",
                  "Use big holds and breathe evenly.",
                  "Keep moving until the time is up."]),
        e("silent-feet-drill", "Silent Feet Drill", .duration, "calves", ["forearms", "abdominals"], ["climbing-wall"],
          steps: ["Climb something easy and place each foot without a sound.",
                  "Look at the foothold until your toes are on it.",
                  "If you hear a foot, step back and place it again."]),
        e("hover-drill", "Hover Drill", .duration, "lats", ["forearms", "biceps", "obliques"], ["climbing-wall"],
          steps: ["Climb something easy at a slow pace.",
                  "Before you take each hold, keep your hand just above it for two seconds.",
                  "Stay steady on your feet and the other arm."]),
    ]

    /// The openGym or ExerciseDB number whose bundled still and clip show the same movement (same name,
    /// or a reviewed match), so Aura's own entries get a picture too.
    public static let mediaNumbers: [String: String] = [
        "arch-hold": "3436",  // superman
        "assault-bike": "3893",  // assault bike run
        "band-chest-fly": "4075",  // band chest fly
        "band-face-pull": "5607",  // band face pull
        "band-high-row": "4147",  // band narrow grip high row
        "band-lunge": "2424",  // resistance band lunge
        "band-pull-apart": "1503",  // band pull apart
        "band-side-bend": "3841",  // band side bend
        "banded-lateral-walk": "6607",  // band lateral walk
        "barbell-sumo-squat": "1063",  // barbell sumo squat
        "battle-rope-waves": "0128",  // battling ropes
        "behind-the-back-barbell-shrug": "3730",  // barbell behind the back shrug
        "belt-squat": "2950",  // lever belt squat
        "bicycle-crunch": "6211",  // bicycle crunch
        "bird-dog": "1241",  // bird dog
        "box-jump": "3650",  // jump box
        "burpee-box-jump": "8704",  // burpee jump box
        "butt-kicks": "3037",  // butt kicks
        "cable-lunge": "3351",  // cable lunge
        "cable-pallof-press": "1202",  // cable horizontal pallof press
        "cable-rear-delt-fly": "0225",  // cable standing cross-over high reverse fly
        "cable-step-up": "10048",  // cable step up
        "cable-y-raise": "3342",  // cable y raise
        "clean-pull": "1517",  // barbell clean pull
        "close-grip-ez-bar-curl": "0446",  // ez barbell close-grip curl
        "close-grip-lat-pulldown": "1047",  // cable close grip front lat pulldown
        "close-stance-dumbbell-squat": "5634",  // dumbbell narrow stance squat
        "crab-walk": "5881",  // crab walk
        "dead-hang": "5055",  // dead hang stretch
        "double-unders": "3885",  // double under jump rope
        "downward-dog": "3469",  // downward facing dog
        "dragon-flag": "4982",  // negative dragon flag
        "dumbbell-frog-pump": "3182",  // weighted frog pump
        "dumbbell-hip-thrust": "4742",  // dumbbell hip thrust
        "dumbbell-skull-crusher": "0351",  // dumbbell lying triceps extension
        "dumbbell-thruster": "2968",  // dumbbell thruster
        "ez-bar-skull-crusher": "5873",  // ez barbell lying triceps extension
        "flat-bench-cable-fly": "0185",  // cable lying fly
        "frogger": "3703",  // frogger
        "hang-power-clean": "5704",  // barbell hang power clean
        "heel-touches": "0006",  // alternate heel touchers
        "high-knee-skip": "3091",  // high knee skips
        "hip-thrust-machine": "2146",  // lever hip thrust
        "hollow-hold": "1246",  // hollow hold
        "jefferson-curl": "7329",  // dumbbell jefferson curl
        "jumping-jacks": "3094",  // jumping jack
        "kettlebell-deck-squat": "3579",  // kettlebell deck squat
        "kettlebell-side-lunge": "4098",  // kettlebell side lunge
        "kettlebell-sumo-squat": "4089",  // kettlebell sumo squat
        "landmine-lunge": "3919",  // landmine rear lunge
        "landmine-squat": "7626",  // landmine squat
        "lateral-box-jump": "0564",  // lateral box jump
        "leg-circles": "2854",  // lying single leg circle
        "low-cable-curl": "0868",  // cable curl
        "lying-knee-raise": "8194",  // lying knee raise
        "lying-neck-flexion": "10780",  // lying neck flexion
        "narrow-stance-leg-press": "1575",  // sled 45° narrow stance leg press
        "parallel-bar-l-sit": "1402",  // l sit
        "pec-deck": "1030",  // lever pec deck fly
        "pendulum-squat": "4951",  // lever pendulum squat (plate loaded)
        "pilates-hundred": "2846",  // hundred
        "planche-hold": "3299",  // full planche
        "plank-arm-reach": "2894",  // front plank with arm lift
        "plank-jack": "3930",  // plank jack
        "plate-lateral-raise": "6485",  // weighted plate standing lateral raise
        "plate-squeeze-press": "0856",  // weighted svend press
        "pseudo-planche-push-up": "3824",  // pseudo planche push up
        "reverse-grip-lat-pulldown": "5123",  // cable reverse grip pulldown
        "reverse-lunge": "1581",  // bodyweight rear lunge
        "reverse-pec-deck": "0602",  // lever seated reverse fly
        "reverse-plank": "0867",  // reverse plank
        "rowing-machine": "1161",  // rowing (with rowing machine)
        "sandbag-lunge": "9940",  // weighted sandbag forward lunge
        "sandbag-squat": "10384",  // weighted sandbag squat
        "scissor-kicks": "0622",  // lying scissor kick
        "shrimp-squat": "3366",  // shrimp squat
        "side-lunge": "2972",  // side lunge
        "single-leg-glute-bridge": "0726",  // single leg bridge
        "single-leg-hip-thrust": "4792",  // single leg hip thrust v. 2
        "single-leg-hip-thrust-machine": "2148",  // lever single leg hip thrust
        "skierg": "2142",  // ski ergometer
        "sled-pull": "9939",  // power sled pull
        "sled-push": "4428",  // power sled push
        "smith-behind-the-back-shrug": "0746",  // smith back shrug
        "smith-hip-thrust": "3110",  // smith hip thrust
        "split-clean": "1537",  // barbell split clean
        "split-jerk": "1538",  // barbell split jerk
        "stability-ball-plank": "1706",  // stability ball front plank
        "stair-climber": "2311",  // walking on stepmill
        "suitcase-carry": "2910",  // dumbbell suitcase carry
        "sumo-squat": "1064",  // sumo squat
        "suspension-biceps-curl": "6232",  // suspender biceps curl
        "suspension-dip": "1103",  // suspension triceps dip
        "suspension-fly": "5737",  // suspension fly
        "suspension-pike": "7274",  // suspension trainer pike
        "suspension-plank": "7275",  // suspension trainer front plank
        "suspension-rollout": "1091",  // suspension rollout
        "suspension-row": "0808",  // suspended row
        "suspension-triceps-extension": "5876",  // suspension triceps extension
        "tiptoe-squat": "3927",  // squat tip toe
        "toes-to-bar": "3891",  // hanging toes to bar
        "torso-rotation-machine": "10065",  // lever torso rotation
        "wall-walk": "5234",  // wall walks
        "wide-grip-lat-pulldown": "2291",  // cable wide grip lat pulldown
        "wide-stance-leg-press": "0740",  // sled 45° leg wide press
        "wrist-roller": "0859",  // wrist rollerer
        "zercher-carry": "2915",  // barbell zercher carry
    ]

    // MARK: Builder

    private static func e(_ id: String, _ title: String, _ mode: TrainingMeasurementMode,
                          _ primary: String, _ secondary: [String], _ equipment: [String],
                          unilateral: Bool = false, aliases: [String] = [], steps: [String] = []) -> TrainingExercise {
        TrainingExercise(id: "aura:\(id)", title: title, mode: mode, primaryMuscleId: primary,
                         secondaryMuscleIds: secondary, equipmentIds: equipment, instructions: steps, isUnilateral: unilateral,
                         source: .noop, sourceId: id,
                         canonicalId: ExerciseAnatomyCatalog.resolve(title: title, equipmentIds: equipment, mode: mode)?.id,
                         aliases: aliases, contentVersion: contentVersion, attribution: "Noop Aura",
                         loadSemantics: .defaultValue(for: mode, equipmentIds: equipment))
    }
}

/// Every exercise the app offers: the hand-picked starters first, then Noop Aura's own additions, then
/// the bundled ExerciseDB catalogue, then openGym's.
public enum TrainingExerciseLibrary {
    public static let all: [TrainingExercise] =
        TrainingStarterCatalog.exercises + AuraExerciseCatalog.exercises + BundledExerciseCatalog.exercises
        + OpenGymExerciseCatalog.exercises
}
