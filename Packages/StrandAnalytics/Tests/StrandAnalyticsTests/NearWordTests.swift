import XCTest
@testable import StrandAnalytics

final class NearWordTests: XCTestCase {

    /// Fifty slips and the word each one is.
    static let slips: [(String, String)] = [
        ("cofee", "coffee"), ("watter", "water"), ("wter", "water"), ("alcohl", "alcohol"), ("magnesim", "magnesium"),
        ("magnesuim", "magnesium"), ("melatonine", "melatonin"), ("creatien", "creatine"), ("ashwaganda", "ashwagandha"),
        ("tumeric", "turmeric"), ("probotics", "probiotics"), ("protien", "protein"), ("suana", "sauna"), ("masage", "massage"),
        ("cold showr", "cold shower"), ("icebath", "ice bath"), ("ice baht", "ice bath"), ("streching", "stretching"),
        ("meditaton", "meditation"), ("cuping", "cupping"), ("humidifer", "humidifier"), ("mouth tpae", "mouth tape"),
        ("headace", "headache"), ("migrane", "migraine"), ("fatige", "fatigue"), ("nausia", "nausea"),
        ("ibuprofin", "ibuprofen"), ("paracetmol", "paracetamol"), ("electrolites", "electrolytes"),
        ("cappucino", "cappuccino"), ("expresso", "espresso"), ("breakfst", "breakfast"), ("insomia", "insomnia"),
        ("stresful day", "stressful day"), ("tabacco", "tobacco"), ("canabis", "cannabis"), ("sunligth", "sunlight"),
        ("multivitmin", "multivitamin"), ("acupunture", "acupuncture"), ("backpain", "back pain"), ("mlik", "milk"),
        ("bannana", "banana"), ("chikcen", "chicken"), ("brocoli", "broccoli"), ("avacado", "avocado"), ("salomn", "salmon"),
        ("quinao", "quinoa"), ("choclate", "chocolate"), ("mozarella", "mozzarella"), ("lentls", "lentils"),
    ]

    func testFiftySlipsFindTheirWord() {
        XCTAssertEqual(Self.slips.count, 50)
        for (typed, word) in Self.slips {
            XCTAssertNotNil(NearWord.edits(query: typed, name: word, whole: true), "\(typed) is \(word)")
        }
    }

    /// None of the fifty is also near one of the other words, so a slip never offers the wrong thing.
    func testNoSlipFindsAnotherWord() {
        for (typed, word) in Self.slips {
            for (_, other) in Self.slips where other != word {
                XCTAssertNil(NearWord.edits(query: typed, name: other, whole: true), "\(typed) is not \(other)")
            }
        }
    }

    func testWordsOfTheirOwnAreNotSlips() {
        for (typed, word) in [("cake", "coke"), ("bear", "beer"), ("steak", "steam"), ("sale", "scale"), ("metal", "meal"),
                              ("message", "massage"), ("creative", "creatine"), ("desert", "dessert"), ("feast", "fast"),
                              ("curling", "cycling"), ("team", "tea"), ("walking", "talking"), ("sake", "shake")] {
            XCTAssertNil(NearWord.edits(query: typed, name: word, whole: true), "\(typed) is not \(word)")
        }
    }

    func testOneSlipDoesNotReachIntoALongName() {
        XCTAssertNil(NearWord.edits(query: "cooing", name: "Cooling mattress", whole: true))
        XCTAssertEqual(NearWord.edits(query: "yogrt", name: "Greek yogurt 2%"), 1, "a food's own name may be longer")
        XCTAssertNil(NearWord.edits(query: "yogrt honey", name: "Greek yogurt 2%"), "every word has to be there")
    }

    func testAWordSpelledRightIsNoSlip() {
        XCTAssertEqual(NearWord.edits(query: "butter", name: "Better oat bar"), 1)
        XCTAssertNil(NearWord.edits(query: "butter", name: "Better oat bar", right: ["butter"]))
        XCTAssertEqual(NearWord.edits(query: "oat biscit", name: "Oat biscuit", right: ["oat"]), 1)
    }

    func testCloserSlipsComeFirst() {
        XCTAssertEqual(NearWord.edits(query: "Cofée", name: "coffee"), 1, "accents and capitals are no slip")
        XCTAssertEqual(NearWord.edits("coffee", "coffee"), 0)
        XCTAssertEqual(NearWord.distance("protien", "protein"), 1)
        XCTAssertEqual(NearWord.distance("", "tea"), 3)
    }
}
