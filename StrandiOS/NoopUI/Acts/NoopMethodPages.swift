#if os(iOS)
import SwiftUI
import StrandAnalytics
import StrandDesign

/// How one score is made: the question it answers, what goes in, the sum, its limits and the studies behind
/// the idea. One sheet for the app: opened from How Aura works and from the score's own page. Every figure
/// comes from `ScoreMethodNumbers`, so a page cannot quote a weight the engine no longer uses.
enum NoopMethod: String, Identifiable {
    case recovery, sleep, strain, stress, energy, bodyAge, hrvReadiness
    var id: String { rawValue }

    var title: String {
        switch self {
        case .recovery: "Recovery"
        case .sleep: "Sleep"
        case .strain: "Strain"
        case .stress: "Stress"
        case .energy: "Energy"
        case .bodyAge: "Body age"
        case .hrvReadiness: "HRV readiness"
        }
    }
    var symbol: String {
        switch self {
        case .recovery: "heart.circle.fill"
        case .sleep: "moon.fill"
        case .strain: "flame.fill"
        case .stress: "brain.head.profile"
        case .energy: "bolt.fill"
        case .bodyAge: "hourglass"
        case .hrvReadiness: "waveform.path.ecg"
        }
    }
    var tint: Color {
        switch self {
        case .recovery: NoopHTMLColor.green
        case .sleep: NoopHTMLColor.night
        case .strain: NoopHTMLColor.warm
        case .stress: NoopHTMLColor.blush
        case .energy: NoopHTMLColor.volt
        case .bodyAge: NoopHTMLColor.green
        case .hrvReadiness: NoopHTMLColor.aqua
        }
    }
}

/// A method page's words, already in the wearer's language.
struct NoopMethodText {
    /// One input: its share of the score where it has one, what it is and how it is read.
    struct Part { var share: String? = nil; let title: String; let text: String }
    /// A published study, read before it was listed here.
    struct Source { let title: String; let detail: String; let about: String; let url: String }

    let question: String
    let parts: [Part]
    let made: [String]
    let cannot: [String]
    let doubt: [String]
    let sources: [Source]
}

private func percent(_ share: Double) -> String { share.formatted(.percent.precision(.fractionLength(0))) }

extension NoopMethod {
    @MainActor var text: NoopMethodText {
        switch self {
        case .recovery: Self.recoveryText
        case .sleep: Self.sleepText
        case .strain: Self.strainText
        case .stress: Self.stressText
        case .energy: Self.energyText
        case .bodyAge: Self.bodyAgeText
        case .hrvReadiness: Self.hrvReadinessText
        }
    }

    private static func pubmed(_ id: Int) -> String { "https://pubmed.ncbi.nlm.nih.gov/\(id)/" }

    private static var recoveryText: NoopMethodText {
        typealias N = ScoreMethodNumbers.Recovery
        return NoopMethodText(
            question: String(localized: "How ready is your body for a hard day?"),
            parts: [
                .init(share: percent(N.hrv), title: String(localized: "Heart-rate variability"),
                      text: String(localized: "Last night's average against your own normal. Higher is better.")),
                .init(share: percent(N.restingHR), title: String(localized: "Resting heart rate"),
                      text: String(localized: "Last night's against your own normal. Lower is better.")),
                .init(share: percent(N.sleep), title: String(localized: "Sleep"),
                      text: String(localized: "Your sleep score. \(N.neutralSleep) is neutral; above it lifts recovery, below it lowers it.")),
                .init(share: percent(N.breathing), title: String(localized: "Breathing rate"),
                      text: String(localized: "Against your own normal. Lower is better.")),
                .init(share: percent(N.skinTemperature), title: String(localized: "Skin temperature"),
                      text: String(localized: "Any move away from your usual, warmer or cooler, lowers recovery.")),
            ],
            made: [
                String(localized: "Each input becomes one figure: how far last night was from your normal, compared with how much you usually vary."),
                String(localized: "Those figures are averaged with the shares above. If an input is missing, the others take over its share."),
                String(localized: "The result is placed on a curve from 0 to 100. A night that is normal for you on everything scores about \(N.normalNight)."),
                NoopHeroFamily.current.recipe?.scores.ownBands == true
                    ? String(localized: "High starts at \(N.greenFrom), medium at \(N.yellowFrom).")
                    : String(localized: "Green starts at \(N.greenFrom), yellow at \(N.yellowFrom)."),
            ],
            cannot: [
                String(localized: "Why you are low. Alcohol, illness, stress and hard training can look the same."),
                String(localized: "How your muscles or joints feel. It reads your heart, breathing, temperature and sleep only."),
                String(localized: "How you compare with other people. It only compares you with yourself."),
            ],
            doubt: [
                String(localized: "In your first \(N.settledNights) nights. The score starts after \(N.firstNights), but your normal is still settling."),
                String(localized: "After \(N.staleDays) days without your device, when your old normal may no longer fit."),
                String(localized: "In very fit people, variability can drop together with resting heart rate without tiredness. Aura scores that as low."),
                String(localized: "After a loose fit or a very short night."),
            ],
            sources: [
                .init(title: "Training adaptation and heart rate variability in elite endurance athletes: opening the door to effective monitoring",
                      detail: "Plews et al., Sports Medicine, 2013",
                      about: String(localized: "Why variability is read against a person's own history, and why a low value is not always bad. The shares above are Aura's choice, not the study's."),
                      url: pubmed(23852425)),
            ])
    }

    private static var sleepText: NoopMethodText {
        typealias N = ScoreMethodNumbers.Sleep
        let need = N.maxNeedHours.formatted(.number.precision(.fractionLength(0...1)))
        return NoopMethodText(
            question: String(localized: "Did last night give you the sleep you need?"),
            parts: [
                .init(share: percent(N.duration), title: String(localized: "Time asleep"),
                      text: String(localized: "Against that night's sleep need. Full marks once you reach it.")),
                .init(share: percent(N.efficiency), title: String(localized: "Time in bed that was sleep"),
                      text: String(localized: "From \(percent(N.efficiencyZero)) (no points) to \(percent(N.efficiencyFull)) (full). When Aura cannot tell for sure when you lay down, the plain percentage counts.")),
                .init(share: percent(N.regularity), title: String(localized: "Regular timing"),
                      text: String(localized: "How alike your last \(N.regularityDays) days were, minute by minute, in when you slept and when you were awake. With too few of them, your last two weeks.")),
                .init(share: percent(N.deepAndREM), title: String(localized: "Deep and REM"),
                      text: String(localized: "Full marks at \(percent(N.deepAndREMFull)) of your sleep, as long as deep sleep alone is at least \(percent(N.deepFull)).")),
            ],
            made: [
                String(localized: "Your main sleep is the longest real block, or the one nearest your usual hours once Aura knows them. The rest are naps. Stages come from movement and the time between heartbeats."),
                String(localized: "Your need starts at \(N.adultNeedHours) hours, or \(N.teenNeedHours) under 18. After \(N.needNights) nights it can rise to match your longer nights, up to \(need) hours. It never drops because you sleep little."),
                String(localized: "A hard day adds up to \(N.strainAddOnMinutes) minutes to that night's need, and sleep debt up to \(N.debtMinutes). Naps take some off."),
                String(localized: "The four parts are added up with the shares above."),
            ],
            cannot: [
                String(localized: "Whether you have a sleep disorder. That needs a doctor and a proper sleep study."),
                String(localized: "Exact stages. A wrist cannot see brain waves, so deep, REM and light are estimates."),
                String(localized: "How rested you feel."),
            ],
            doubt: [
                String(localized: "When you lay still and awake for a long time. That can count as light sleep."),
                String(localized: "When the times look wrong. Correct them on the Sleep page and the score is made again."),
                String(localized: "When your device sat loose, or its battery ran out in the night."),
                String(localized: "On nights with heart rate but no movement data."),
            ],
            sources: [
                .init(title: "National Sleep Foundation's updated sleep duration recommendations: final report",
                      detail: "Hirshkowitz et al., Sleep Health, 2015",
                      about: String(localized: "The hours recommended for each age."),
                      url: pubmed(29073398)),
                .init(title: "Irregular sleep/wake patterns are associated with poorer academic performance and delayed circadian and sleep/wake timing",
                      detail: "Phillips et al., Scientific Reports, 2017",
                      about: String(localized: "The index Aura uses for regular timing. The shares above are Aura's choice, not a study's."),
                      url: pubmed(28607474)),
            ])
    }

    /// The day follows one of three methods: an installed model first, then the Exponential strain setting, else
    /// the Aura day scale (`DayStrainScorer.score`).
    @MainActor private static var strainText: NoopMethodText {
        typealias N = ScoreMethodNumbers.Strain
        let tables = InstalledStrain.model != nil
        let exponential = PuffinExperiment.banisterEffortEnabled
        func points(_ v: Double) -> String { UnitFormatter.effortDisplay(v, scale: noopEffortScale) }
        let top = UnitFormatter.effortScaleMax(noopEffortScale)

        var parts: [NoopMethodText.Part] = []
        var made = [String(localized: "Your heart rate is first read as a share of your own range: 0 is your resting heart rate, 100 your maximum.")]
        if tables {
            parts = [.init(title: String(localized: "Your heart rate all day"),
                           text: String(localized: "Every reading adds load, and higher readings add much more."))]
            made.append(String(localized: "This build has a strain model of its own, so that turns the day's load into its score instead of Aura's own scale."))
        } else if exponential {
            parts = [.init(title: String(localized: "Your heart rate all day"),
                           text: String(localized: "Every minute above a resting day adds load, and higher minutes add much more."))]
            let men = "\(StrainScorer.banisterScale.formatted()) × x × e^(\(StrainScorer.banisterBMen.formatted())x)"
            let women = "\(StrainScorer.banisterScaleWomen.formatted()) × x × e^(\(StrainScorer.banisterBWomen.formatted())x)"
            made.append(String(localized: "Exponential strain is on in Settings. A minute at share x of your range counts \(men) for men and \(women) for women."))
            made.append(String(localized: "What sitting at \(percent(StrainScorer.banisterSedentaryHRR)) of your range all that time would add is taken off, so a quiet day stays near zero. The rest is placed on a scale that gets harder to climb."))
        } else {
            parts = [
                .init(title: String(localized: "The day's average heart rate"),
                      text: String(localized: "Every \(percent(0.1)) of your range adds \(points(N.averagePerTen)) points on a day worn in full, less on a day worn in part.")),
                .init(title: String(localized: "The day's peak"),
                      text: String(localized: "Your third-highest minute, so a bad reading cannot set it. Every \(percent(0.1)) of your range adds \(points(N.peakPerTen)) points.")),
                .init(title: String(localized: "Your workouts"),
                      text: String(localized: "\(percent(N.workouts)) of what they score together.")),
            ]
            made.append(String(localized: "The three are added, and \(points(N.offset)) points come off, so a quiet day reads near zero. The scale ends at \(top)."))
        }
        if !exponential {
            made.append(String(localized: "Each workout has its own score. A minute counts about \(N.harderMinute.formatted(.number.precision(.fractionLength(1)))) times as much as one \(percent(0.1)) lower in your range, and below about \(percent(N.workoutFloor)) almost nothing counts."))
        }
        made.append(String(localized: "A day never reads lower than its hardest workout."))
        made.append(String(localized: "Your maximum heart rate is the one you set. If you set none, Aura uses the highest it has measured more than once, or an estimate from your age."))
        if PuffinExperiment.effortStrengthBonusEnabled {
            made.append(String(localized: "Strength in Strain is on: a rated strength session adds its rating times its minutes."))
        }

        return NoopMethodText(
            question: String(localized: "How hard did your heart work today?"),
            parts: parts,
            made: made,
            cannot: [
                String(localized: "How hard your muscles worked. Heavy lifting raises heart rate less than running does."),
                String(localized: "Why your heart rate was up. Heat, caffeine, stress and fever add strain too."),
                String(localized: "Whether you did too much. Read it next to your recovery."),
            ],
            doubt: [
                String(localized: "If your maximum heart rate is wrong. Too low makes every day look harder, too high easier. You can set it in Settings."),
                String(localized: "On days you took your device off for hours. Time without it is not guessed."),
                String(localized: "With less than \(N.shortestMinutes) minutes of heart rate there is no score."),
                String(localized: "When your device moved during a workout. A wrist reads worst when you grip or swing."),
            ],
            sources: [
                .init(title: "The effects of training on heart rate; a longitudinal study",
                      detail: "Karvonen et al., Annales Medicinae Experimentalis et Biologiae Fenniae, 1957",
                      about: String(localized: "Where reading effort as a share of your own range comes from."),
                      url: pubmed(13470504)),
                .init(title: "Modeling human performance in running",
                      detail: "Morton et al., Journal of Applied Physiology, 1990",
                      about: String(localized: "Training counted as time and intensity together. The figures of Aura's own scale come from fitting it to recorded days, not from this study."),
                      url: pubmed(2246166)),
                .init(title: "Longitudinal modeling of the relationship between age and maximal heart rate",
                      detail: "Gellish et al., Medicine & Science in Sports & Exercise, 2007",
                      about: String(localized: "How maximum heart rate falls with age."),
                      url: pubmed(17468581)),
            ])
    }

    private static var stressText: NoopMethodText {
        typealias N = ScoreMethodNumbers.Stress
        let days = DaytimeStressMode.baselineHistoryDays
        func hour(_ h: Int) -> String {
            (Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date()) ?? Date()).formatted(date: .omitted, time: .shortened)
        }
        return NoopMethodText(
            question: String(localized: "When was your body tense while you were not moving?"),
            parts: [
                .init(title: String(localized: "Heart rate, hour by hour"),
                      text: String(localized: "Each hour from \(hour(N.fromHour)) to \(hour(N.toHour)), with at least \(N.minimumReadings) readings.")),
                .init(title: String(localized: "Your calm level"),
                      text: String(localized: "The calmest \(percent(N.calmShare)) of your waking hours, learned from your last \(days) days.")),
                .init(title: String(localized: "Movement"),
                      text: String(localized: "Hours you moved for \(percent(N.movingShare)) or more are left out, and the hour after until your heart settles.")),
            ],
            made: [
                String(localized: "The scale runs from 0 to 3. An hour at your calm level reads \(N.atCalm.formatted())."),
                String(localized: "\(N.highMarginBpm) beats a minute above it reads \(N.highFrom), where high begins. Below 1 is low."),
                String(localized: "Until Aura knows \(N.firstDays) of your days, it compares each hour with the calmest hours of the same day, and uses heart-rate variability too."),
                String(localized: "Sleep is compared with that night's own calm, on the same scale."),
            ],
            cannot: [
                String(localized: "Whether it was good or bad. Excitement, worry and a hot room look the same."),
                String(localized: "What you feel. You can be stressed with a calm heart."),
                String(localized: "Whether you are ill or have anxiety. This is an estimate, not a diagnosis."),
            ],
            doubt: [
                String(localized: "After caffeine, alcohol, a big meal, heat or fever, which all raise heart rate."),
                String(localized: "In the first days, before Aura knows your calm level."),
                String(localized: "If you take medicine that changes your heart rate."),
                String(localized: "In hours with gaps. They stay blank."),
            ],
            sources: [
                .init(title: "Stress and Heart Rate Variability: A Meta-Analysis and Review of the Literature",
                      detail: "Kim et al., Psychiatry Investigation, 2018",
                      about: String(localized: "How the heart answers to stress, and that no agreed measure of stress exists. The scale and its limits are Aura's choice."),
                      url: pubmed(29486547)),
            ])
    }

    private static var energyText: NoopMethodText {
        typealias N = ScoreMethodNumbers.Energy
        return NoopMethodText(
            question: String(localized: "How much of today's energy is left?"),
            parts: [
                .init(title: String(localized: "Your morning recovery"),
                      text: String(localized: "The day starts at last night's recovery score. What was left the evening before does not carry over.")),
                .init(title: String(localized: "Time awake"),
                      text: String(localized: "A 16-hour day takes about \(N.wakingDay) points on its own, most of them early.")),
                .init(title: String(localized: "Workouts and moving about"),
                      text: String(localized: "Every minute of a workout, and any other minute above \(percent(N.movingReserve)) of the range between your resting and highest heart rate. Harder minutes take far more.")),
                .init(title: String(localized: "Stress while you are still"),
                      text: String(localized: "Stress of \(N.stressFrom) or more takes about \(N.stressedHour) points an hour, and more as it climbs.")),
                .init(title: String(localized: "Calm and naps"),
                      text: String(localized: "A still, calm hour gives back about \(N.calmHour) points. A nap gives more.")),
            ],
            made: [
                String(localized: "The day is read in steps of five minutes. Each step takes something away or gives something back."),
                String(localized: "An hour of hard training, at \(percent(N.hardReserve)) of your heart-rate range, takes about \(N.hardHourMen) points for a man and \(N.hardHourWomen) for a woman."),
                String(localized: "Below \(N.easesBelow) every loss gets smaller, so the level nears zero without falling straight to it."),
                String(localized: "The dashed line to bedtime counts the time you will be awake and today's stress so far. It does not guess at workouts or rest to come."),
            ],
            cannot: [
                String(localized: "What food, caffeine or illness do to you. None of them moves the level."),
                String(localized: "How awake you feel. You can log that beside it, and your answer does not change the number."),
                String(localized: "Muscle work your heart barely notices, such as heavy lifting with long rests."),
            ],
            doubt: [
                String(localized: "While your device is off. The level holds, the line breaks, and after \(N.staleMinutes) minutes it says how old it is."),
                String(localized: "When your highest heart rate in Aura is wrong. Every workout is then read too light or too heavy."),
                String(localized: "The amounts for workouts, stress and calm are Aura's own choice. No study has set them."),
            ],
            sources: [
                .init(title: "Timing of human sleep: recovery process gated by a circadian pacemaker",
                      detail: "Daan, Beersma and Borb\u{00E9}ly, American Journal of Physiology, 1984",
                      about: String(localized: "How the need for sleep builds while you are awake and falls while you sleep. Aura uses that curve for time awake; turning it into points is Aura's choice."),
                      url: pubmed(6696142)),
            ])
    }

    private static var bodyAgeText: NoopMethodText {
        typealias N = ScoreMethodNumbers.BodyAge
        let sleep = N.bestSleepHours.formatted(.number.precision(.fractionLength(0...1)))
        return NoopMethodText(
            question: String(localized: "Does your body read younger or older than you are?"),
            parts: [
                .init(title: String(localized: "Resting heart rate and variability"),
                      text: String(localized: "The middle night of the week, against what is usual for your age. Resting heart rate is read against your sex too.")),
                .init(title: String(localized: "Cardio fitness"),
                      text: String(localized: "Your estimated VO₂max, against what is usual for your age and sex.")),
                .init(title: String(localized: "Sleep"),
                      text: String(localized: "Its length, best near \(sleep) hours, and how regular its timing is.")),
                .init(title: String(localized: "Steps"),
                      text: String(localized: "\(N.stepsReference.formatted()) a day is neutral. More takes years off, up to \(N.stepsCap.formatted()).")),
                .init(title: String(localized: "What you add"),
                      text: String(localized: "Waist or body fat, recorded exercise and strength training, alcohol, smoking and food. Each counts only when Aura has it, and waist and body fat only with their switch on in Settings.")),
                .init(title: String(localized: "Blood test"),
                      text: String(localized: "Nine markers make a blood age. It counts for \(percent(N.bloodShareYoung)) of the result up to age 30, rising to \(percent(N.bloodShareOlder)) from 50, when both sides are complete and fresh. It fades over a year.")),
            ],
            made: [
                String(localized: "It is worked out once a week, from the last full week, Monday to Sunday."),
                String(localized: "Large studies link each measure to the risk of dying early. Aura turns your value into a small plus or minus in risk."),
                String(localized: "These are added up and cut to \(percent(N.overlapShare)), because fitness, pulse and steps partly say the same thing."),
                String(localized: "Risk doubles about every \(N.doublingYears) years of age, so the sum becomes years, added to your real age."),
                String(localized: "A measure with few days or an old reading counts for less. The result stays between \(N.youngest) and \(N.oldest)."),
            ],
            cannot: [
                String(localized: "How long you will live. It compares you with groups of people."),
                String(localized: "What your genes, illnesses or medicines do."),
                String(localized: "Whether something is wrong. It is not a medical test."),
            ],
            doubt: [
                String(localized: "In your first \(N.firstNights) recorded nights, while it shows grey. A week also needs \(N.minNights) nights and \(N.minMeasures) of the \(N.strapMeasures) measures from your device."),
                String(localized: "As an exact figure. Aura shows it with \(N.band) years either side; that width is a careful choice, not a measured error."),
                String(localized: "After one unusual week, such as an illness or a trip. Read the line over months."),
            ],
            sources: [
                .init(title: "21st-century hazards of smoking and benefits of cessation in the United States",
                      detail: "Jha et al., New England Journal of Medicine, 2013",
                      about: String(localized: "The years lost by smokers and won back by quitting, behind the smoking measure."),
                      url: pubmed(23343063)),
                .init(title: "Risk thresholds for alcohol consumption: combined analysis of individual-participant data for 599 912 current drinkers in 83 prospective studies",
                      detail: "Wood et al., The Lancet, 2018",
                      about: String(localized: "The weekly amount from which alcohol shortens life, behind the alcohol measure."),
                      url: pubmed(29676281)),
                .init(title: "An epigenetic biomarker of aging for lifespan and healthspan",
                      detail: "Levine et al., Aging, 2018",
                      about: String(localized: "The age from nine blood markers that Aura uses when you add a blood test."),
                      url: pubmed(29676998)),
            ])
    }

    private static var hrvReadinessText: NoopMethodText {
        typealias N = ScoreMethodNumbers.Readiness
        return NoopMethodText(
            question: String(localized: "Is your variability this week above, within or below your normal?"),
            parts: [
                .init(title: String(localized: "Your last \(N.averageNights) nights"),
                      text: String(localized: "The average of your nightly heart-rate variability. One odd night moves it little.")),
                .init(title: String(localized: "Your normal"),
                      text: String(localized: "Your last \(N.normalNights) nights with a reading. With fewer than that, the last \(N.shortNormalNights).")),
            ],
            made: [
                String(localized: "Each night is put on a logarithmic scale, so a rise and a fall of the same share count the same."),
                String(localized: "Your normal is a band around your average: half of your usual night-to-night spread above it and half below."),
                String(localized: "The average of your last \(N.averageNights) nights is placed against that band: above, within or below."),
                String(localized: "A note appears when your nights have become more alike over the last \(N.watchNights) while the average runs low. It never changes the reading."),
            ],
            cannot: [
                String(localized: "Why you are above or below. Training, alcohol, illness and stress can look the same."),
                String(localized: "How last night went. For that, read your recovery."),
                String(localized: "How ready your whole body is. It reads one signal, and it changes no score."),
            ],
            doubt: [
                String(localized: "In your first weeks. It starts after \(N.firstNights) nights with a reading, when your normal is still settling."),
                String(localized: "After a break. It counts nights with a reading, so your last \(N.averageNights) may reach back past a gap."),
                String(localized: "Above is not always better, and in very fit people below is not always tiredness."),
            ],
            sources: [
                .init(title: "Training adaptation and heart rate variability in elite endurance athletes: opening the door to effective monitoring",
                      detail: "Plews et al., Sports Medicine, 2013",
                      about: String(localized: "Why a weekly average is read against a person's own normal, and not one night alone."),
                      url: pubmed(23852425)),
            ])
    }
}

// MARK: - The sheet

/// A page's closing note on its figure, which opens the figure's method page.
struct NoopMethodNote: View {
    let text: LocalizedStringKey
    let method: NoopMethod
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: {
            HStack(spacing: NoopSpace.s) {
                Text(text)
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                    .lineSpacing(3).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(NoopQuietInk())
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityHint(Text("Shows how this score is made"))
        .sheet(isPresented: $shown) { NoopMethodSheet(method: method).noopSheet() }
    }
}

struct NoopMethodSheet: View {
    let method: NoopMethod
    @Environment(\.dismiss) private var dismiss
    @State private var text: NoopMethodText?

    var body: some View {
        ScrollView {
            if let text { page(text) }
        }
        .noopSheetHeader { NoopSheetHeader(title: method.title, subtitle: "How this score is made") { dismiss() } }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
        .onAppear { if text == nil { text = method.text } }
    }

    private func page(_ text: NoopMethodText) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xl) {
            Text(text.question)
                .font(NoopHTMLFont.outfit(NoopType.title2, weight: .light))
                .foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .noopSheetEntrance(0)
            section("What goes in") {
                card(text.parts, id: \.title) { part in
                    HStack(alignment: .firstTextBaseline, spacing: NoopSpace.m) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(part.title)
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Text(part.text)
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopHTMLColor.copy).lineSpacing(3)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if let share = part.share {
                            Text(share)
                                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).monospacedDigit()
                                .foregroundStyle(method.tint)
                                .fixedSize()
                        }
                    }
                }
            }
            .noopSheetEntrance(1)
            section("How the number is made") { lines(text.made, numbered: true) }.noopSheetEntrance(2)
            section("What it cannot tell you") { lines(text.cannot) }.noopSheetEntrance(3)
            section("When not to trust it") { lines(text.doubt) }.noopSheetEntrance(4)
            section("Read more") {
                card(text.sources, id: \.url) { source in
                    if let url = URL(string: source.url) {
                        Link(destination: url) {
                            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.m) {
                                VStack(alignment: .leading, spacing: 3) {
                                    // A study's title and authors stay as published.
                                    Text(verbatim: source.title)
                                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                        .foregroundStyle(NoopHTMLColor.ink)
                                    Text(verbatim: source.detail)
                                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(method.tint)
                                    Text(source.about)
                                        .font(NoopHTMLFont.sans(NoopType.caption))
                                        .foregroundStyle(NoopHTMLColor.copy).lineSpacing(3)
                                }
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(NoopQuietInk())
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                    }
                }
            }
            .noopSheetEntrance(5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, NoopSpace.l)
        .padding(.top, NoopSpace.s)
        .padding(.bottom, NoopSpace.xxl)
    }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel(title).padding(.horizontal, 2)
            content()
        }
    }

    private func card<Item, ID: Hashable>(_ items: [Item], id: KeyPath<Item, ID>, @ViewBuilder row: @escaping (Item) -> some View) -> some View {
        VStack(spacing: 0) {
            ForEach(items, id: id) { item in
                VStack(spacing: 0) {
                    if item[keyPath: id] != items.first?[keyPath: id] { Divider().overlay(NoopHTMLColor.border) }
                    row(item).padding(.vertical, 13)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func lines(_ items: [String], numbered: Bool = false) -> some View {
        card(Array(items.enumerated()), id: \.element) { item in
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
                if numbered {
                    Text((item.offset + 1).formatted())
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .bold)).monospacedDigit()
                        .foregroundStyle(method.tint)
                        .frame(width: 16, alignment: .leading)
                }
                Text(item.element)
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.inkSoft).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
#endif
