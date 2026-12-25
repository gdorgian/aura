import XCTest
@testable import StrandTraining

final class SpokenSetTests: XCTestCase {
    private func check(_ text: String, _ language: String, _ load: SpokenSet.Load?, _ reps: Int?, rpe: Double? = nil,
                       unit: SpokenSet.Unit? = nil, same: Bool = false, line: UInt = #line) {
        let set = SpokenSet.parse(text, language: language)
        XCTAssertEqual(set, SpokenSet(load: load, unit: unit, reps: reps, rpe: rpe, sameAsLast: same), text, line: line)
    }

    private func rejects(_ text: String, _ language: String = "en", line: UInt = #line) {
        XCTAssertNil(SpokenSet.parse(text, language: language), text, line: line)
    }

    func testTheThreeWaysASetIsSaid() {
        check("80 kilos for 8", "en", .weight(80), 8, unit: .kilograms)
        check("eight reps at 80, RPE 8", "en", .weight(80), 8, rpe: 8)
        check("same again", "en", nil, nil, same: true)
    }

    func testEnglishOrders() {
        check("80 for 8", "en", .weight(80), 8)
        check("Eighty for eight.", "en", .weight(80), 8)
        check("80x8", "en", .weight(80), 8)
        check("80 by 8", "en", .weight(80), 8)
        check("80 kg 8 reps", "en", .weight(80), 8, unit: .kilograms)
        check("80kg, 8", "en", .weight(80), 8, unit: .kilograms)
        check("8 at 80", "en", .weight(80), 8)
        check("8 reps 80", "en", .weight(80), 8)
        check("8 reps with 80 kilos at RPE 8.5", "en", .weight(80), 8, rpe: 8.5, unit: .kilograms)
        check("80 for 8 at rpe eight and a half", "en", .weight(80), 8, rpe: 8.5)
        check("bench press 80 kilos, 8 reps", "en", .weight(80), 8, unit: .kilograms)
        check("okay that was 100 kilos for 5 reps", "en", .weight(100), 5, unit: .kilograms)
        check("80 for 8 r p e 9", "en", .weight(80), 8, rpe: 9)
    }

    func testMisheardForIsNotANumber() {
        check("80 4 8", "en", .weight(80), 8)
        check("80 kilos 4 8", "en", .weight(80), 8, unit: .kilograms)
        check("80 for 4", "en", .weight(80), 4)
        check("80 kilos 4 reps", "en", .weight(80), 4, unit: .kilograms)
    }

    func testOnePartAlone() {
        check("80 kilos", "en", .weight(80), nil, unit: .kilograms)
        check("8 reps", "en", nil, 8)
        check("for 8", "en", nil, 8)
        check("RPE 9", "en", nil, nil, rpe: 9)
        check("at 80", "en", .weight(80), nil)
        rejects("80")
    }

    func testNumbersInWords() {
        check("one hundred and five kilos for three", "en", .weight(105), 3, unit: .kilograms)
        check("a hundred for five", "en", .weight(100), 5)
        check("two hundred twenty five pounds for five", "en", .weight(225), 5, unit: .pounds)
        check("two twenty five for five", "en", .weight(225), 5)
        check("twenty-two for twelve", "en", .weight(22), 12)
        check("one hundred twelve for ten", "en", .weight(112), 10)
    }

    func testDecimalsAndHalves() {
        check("82.5 for 8", "en", .weight(82.5), 8)
        check("82,5 kg for 8", "en", .weight(82.5), 8, unit: .kilograms)
        check("82 point 5 for 8", "en", .weight(82.5), 8)
        check("eighty two point five for eight", "en", .weight(82.5), 8)
        check("sixty one point two five for eight", "en", .weight(61.25), 8)
        check("sixty one point twenty five for eight", "en", .weight(61.25), 8)
        check("eighty two and a half for eight", "en", .weight(82.5), 8)
        check("82 and a half kilos for 8", "en", .weight(82.5), 8, unit: .kilograms)
        check("82 kilos and a half for 8", "en", .weight(82.5), 8, unit: .kilograms)
        check("82½ kg for 8", "en", .weight(82.5), 8, unit: .kilograms)
        rejects("80 for 8 and a half")
        rejects("80.5.2 for 8")
    }

    func testPounds() {
        check("225 lbs for 5", "en", .weight(225), 5, unit: .pounds)
        check("135lb x 10", "en", .weight(135), 10, unit: .pounds)
        check("8 reps at one thirty five pounds", "en", .weight(135), 8, unit: .pounds)
    }

    func testBodyweightAddedAndAssisted() {
        check("bodyweight for 12", "en", .bodyweight, 12)
        check("body weight 12 reps", "en", .bodyweight, 12)
        check("12 reps bodyweight", "en", .bodyweight, 12)
        check("bodyweight plus 10 for 8", "en", .added(10), 8)
        check("bodyweight with 10 kilos for 8", "en", .added(10), 8, unit: .kilograms)
        check("plus 10 for 8", "en", .added(10), 8)
        check("assisted 20 for 8", "en", .assisted(20), 8)
        check("8 reps with 20 kilos assistance", "en", .assisted(20), 8, unit: .kilograms)
        check("minus 20 for 8", "en", .assisted(20), 8)
        check("assisted for 8", "en", .assisted(nil), 8)
    }

    func testSameWithAChange() {
        check("same again for 6", "en", nil, 6, same: true)
        check("same weight, 10 reps", "en", nil, 10, same: true)
        check("same again RPE 9", "en", nil, nil, rpe: 9, same: true)
        rejects("same 10")
    }

    func testAPlanIsNotASet() {
        rejects("3 by 10")
        rejects("3x10")
        rejects("3 sets of 10")
        rejects("3 sets of 10 at 80 kilos")
    }

    func testOutOfRange() {
        rejects("80 for 800")
        rejects("80 for 0 reps")
        rejects("8000 kilos for 8")
        rejects("80 for 8 RPE 80")
        rejects("80 for 8 RPE 8.3")
        rejects("80 kilos for 8.5 reps")
    }

    func testNonsense() {
        for s in ["", "hello there", "what a nice day", "kilos", "for", "RPE", "80 82.5 for 8", "80 kilos 90 kilos for 8",
                  "I ate 80 apples in about 8 days", "8 reps 10 reps", "1 2 3 4 5"] { rejects(s) }
        XCTAssertNil(SpokenSet.parse("80 for 8", language: "ka"))
        XCTAssertFalse(SpokenSet.languageIsSupported("ka"))
    }

    func testGerman() {
        check("80 Kilo für 8", "de", .weight(80), 8, unit: .kilograms)
        check("80 Kilo, 8 Wiederholungen", "de", .weight(80), 8, unit: .kilograms)
        check("acht Wiederholungen mit achtzig, RPE acht", "de", .weight(80), 8, rpe: 8)
        check("80 mal 8", "de", .weight(80), 8)
        check("8 mal 80 Kilo", "de", .weight(80), 8, unit: .kilograms)
        check("zweiundachtzigeinhalb Kilo mal acht", "de", .weight(82.5), 8, unit: .kilograms)
        check("zweiundachtzig Komma fünf für acht", "de", .weight(82.5), 8)
        check("82,5 mal 8", "de", .weight(82.5), 8)
        check("hundertfünf Kilo für fünf", "de", .weight(105), 5, unit: .kilograms)
        check("zweihundertzwanzig mal drei", "de", .weight(220), 3)
        check("einundzwanzig mal zwölf", "de", .weight(21), 12)
        check("anderthalb Kilo mal zwölf", "de", .weight(1.5), 12, unit: .kilograms)
        check("zweieinhalb Kilo 12 Wiederholungen", "de", .weight(2.5), 12, unit: .kilograms)
        check("Körpergewicht 12 Wiederholungen", "de", .bodyweight, 12)
        check("Körpergewicht plus 10 für 8", "de", .added(10), 8)
        check("20 Kilo Unterstützung für 8", "de", .assisted(20), 8, unit: .kilograms)
        check("nochmal", "de", nil, nil, same: true)
        check("noch mal", "de", nil, nil, same: true)
        rejects("3 Sätze mit 10", "de")
        rejects("drei mal zehn", "de")
        rejects("schönes Wetter heute", "de")
    }

    func testSpanish() {
        check("80 kilos por 8", "es", .weight(80), 8, unit: .kilograms)
        check("ocho repeticiones con ochenta, RPE ocho", "es", .weight(80), 8, rpe: 8)
        check("ochenta y dos y medio por ocho", "es", .weight(82.5), 8)
        check("ochenta y dos kilos y medio por ocho", "es", .weight(82.5), 8, unit: .kilograms)
        check("ochenta y dos coma cinco kilos, ocho repeticiones", "es", .weight(82.5), 8, unit: .kilograms)
        check("ciento veinte por cinco", "es", .weight(120), 5)
        check("veinticinco por once", "es", .weight(25), 11)
        check("peso corporal 12 repeticiones", "es", .bodyweight, 12)
        check("peso corporal más 10 para 8", "es", .added(10), 8)
        check("asistido 20 para 8", "es", .assisted(20), 8)
        check("lo mismo", "es", nil, nil, same: true)
        check("lo mismo RPE 9", "es", nil, nil, rpe: 9, same: true)
        rejects("3 series de 10", "es")
        rejects("hace buen día", "es")
    }

    func testRussian() {
        check("80 килограмм на 8", "ru", .weight(80), 8, unit: .kilograms)
        check("80 кг на 8 раз", "ru", .weight(80), 8, unit: .kilograms)
        check("восемь повторений с восьмидесяти", "ru", .weight(80), 8)
        check("восемьдесят на восемь", "ru", .weight(80), 8)
        check("восемьдесят два с половиной на восемь", "ru", .weight(82.5), 8)
        check("восемьдесят два запятая пять на восемь", "ru", .weight(82.5), 8)
        check("полтора килограмма 12 повторений", "ru", .weight(1.5), 12, unit: .kilograms)
        check("сто двадцать по пять", "ru", .weight(120), 5)
        check("80 на 8 РПЕ 9", "ru", .weight(80), 8, rpe: 9)
        check("собственный вес 12 раз", "ru", .bodyweight, 12)
        check("собственный вес плюс 10 на 8", "ru", .added(10), 8)
        check("минус 20 на 8", "ru", .assisted(20), 8)
        check("ещё раз", "ru", nil, nil, same: true)
        check("то же самое", "ru", nil, nil, same: true)
        rejects("3 подхода по 10", "ru")
        rejects("сегодня хорошая погода", "ru")
    }

    func testFitToTheExercise() {
        func fit(_ load: SpokenSet.Load?, _ s: ExerciseLoadSemantics?) -> SpokenSet.Fit { SpokenSet(load: load).fit(s) }
        XCTAssertEqual(fit(nil, .totalExternalLoad), .keep)
        XCTAssertEqual(fit(.weight(80), .totalExternalLoad), .store(80))
        XCTAssertEqual(fit(.weight(20), .assistance), .store(20))
        XCTAssertEqual(fit(.bodyweight, .bodyweightOnly), .store(0))
        XCTAssertEqual(fit(.bodyweight, .totalExternalLoad), .mismatch)
        XCTAssertEqual(fit(.added(10), .addedBodyweight), .store(10))
        XCTAssertEqual(fit(.added(10), .assistance), .mismatch)
        XCTAssertEqual(fit(.added(10), .totalExternalLoad), .mismatch)
        XCTAssertEqual(fit(.assisted(20), .assistance), .store(20))
        XCTAssertEqual(fit(.assisted(nil), .assistance), .keep)
        XCTAssertEqual(fit(.assisted(20), .totalExternalLoad), .mismatch)
        XCTAssertEqual(fit(.assisted(20), .addedBodyweight), .mismatch)
        XCTAssertEqual(fit(.assisted(20), nil), .mismatch)
    }
}
