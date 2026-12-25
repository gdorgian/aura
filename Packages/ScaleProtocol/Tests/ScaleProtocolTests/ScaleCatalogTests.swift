import XCTest
@testable import ScaleProtocol

final class ScaleCatalogTests: XCTestCase {
    func testEveryEntryMakesTheDriverItNames() {
        XCTAssertEqual(Set(ScaleCatalog.all.map(\.id)).count, ScaleCatalog.all.count)
        for entry in ScaleCatalog.all {
            switch entry.make() {
            case .broadcast(let driver):
                XCTAssertEqual(driver.id, entry.id)
                XCTAssertEqual(entry.writes, .nothing, entry.id)
            case .gatt(let driver):
                XCTAssertEqual(driver.id, entry.id)
            }
        }
    }

    func testStandardProfileIsTriedLast() {
        XCTAssertEqual(ScaleCatalog.all.last?.id, "standard-weight")
    }

    /// The owner's choice is stored by id, and the list is shown in this order.
    func testIdsNamesAndOrderStay() {
        XCTAssertEqual(ScaleCatalog.all.map { "\($0.id)|\($0.brand)|\($0.model)" }, [
            "mi-scale|Xiaomi|Mi Scale / Body Composition",
            "xiaomi-s800|Xiaomi|S200 / S800",
            "renpho-es-wbe28|Renpho|ES-WBE28",
            "renpho-es26bb|Renpho|Elis Solar / ES-26BB",
            "etekcity-fit8s|Etekcity|Fit 8S",
            "etekcity-esf551|Etekcity|ESF-551",
            "eufy-c20|Eufy|C20",
            "eufy-c1-p1-a1|Eufy|C1 / P1 / A1",
            "eufy-p2|Eufy|P2 / P2 Pro",
            "huawei-scale-3|Huawei|Scale 3",
            "huawei-scale-3-pro|Huawei|Scale 3 Pro",
            "huawei-scale-2-pro|Huawei|Scale 2 Pro",
            "huawei-hagrid-wsp|Huawei|Other WSP models",
            "huawei-ah100|Huawei|AH100",
            "huawei-ch100|Huawei|CH100",
            "honor-scale-2|Honor|Scale 2",
            "yunmai-mini|Yunmai|Mini",
            "yunmai-se|Yunmai|SE",
            "yunmai-x|Yunmai|X",
            "picooc|Picooc|Connected models",
            "1byone-classic|1byone|Classic",
            "1byone-new|1byone|New",
            "weightgurus-a3|Weight Gurus|0376",
            "ihealth-hs2s|iHealth|HS2S / HS2S Pro",
            "hume-dara2|Hume|Dara 2.0",
            "fittrack-dara|FitTrack|Dara 2.0",
            "beurer-sanitas|Beurer / Sanitas|Older models",
            "standard-beurer-sanitas|Beurer / Sanitas|Newer models",
            "omron-wlc|Omron|WLC models",
            "medisana-bs44x|Medisana|BS 44x",
            "soehnle|Soehnle|Shape / Style",
            "qn|QN and resold brands|Connected models",
            "qn-broadcast|QN and resold brands|Broadcast models",
            "okok|OKOK and resold brands|Broadcast models",
            "ailink|AiLink and resold brands|Broadcast models",
            "aaax|Other|AAA-series",
            "scaleup|Other|Scale Up",
            "standard-weight|Any other scale|Bluetooth weight standard",
        ])
    }

    func testWhichModelsMixPeopleAndWhichGiveWeightOnly() {
        XCTAssertEqual(ScaleCatalog.all.filter(\.mixesPeople).map(\.id), [
            "mi-scale", "renpho-es26bb", "eufy-c1-p1-a1", "huawei-scale-3", "huawei-scale-3-pro", "huawei-scale-2-pro",
            "huawei-hagrid-wsp", "huawei-ah100", "huawei-ch100", "honor-scale-2", "1byone-classic", "1byone-new",
            "weightgurus-a3", "ihealth-hs2s", "standard-beurer-sanitas", "medisana-bs44x", "qn", "standard-weight",
        ])
        XCTAssertEqual(ScaleCatalog.all.filter { !$0.composition }.map(\.id),
                       ["xiaomi-s800", "renpho-es-wbe28", "eufy-p2", "yunmai-se", "qn-broadcast", "aaax", "scaleup"])
    }

    // MARK: Consent and setup

    func testAScaleThatStoresAProfileNeedsTheOwnersYes() throws {
        for entry in ScaleCatalog.all where entry.writes == .userProfile {
            var saved = Dictionary(uniqueKeysWithValues: entry.setupFields.map { ($0.key, "x") })
            XCTAssertFalse(entry.isReady(saved: saved), entry.id)
            saved[ScaleCatalogEntry.allowProfileKey] = "false"
            XCTAssertFalse(entry.isReady(saved: saved), entry.id)
            saved[ScaleCatalogEntry.allowProfileKey] = "true"
            XCTAssertTrue(entry.isReady(saved: saved), entry.id)
        }
        XCTAssertEqual(try XCTUnwrap(ScaleCatalog.entry(id: "qn")).writes, .userProfile)
    }

    /// Whatever is not asked for first must not depend on who the wearer is.
    func testScalesWithoutTheQuestionGetNothingAboutThePerson() {
        let people = [ScaleUser(age: 41, male: false, heightCm: 167), ScaleUser(age: 63, male: true, heightCm: 188)]
        let saved = ["mi-scale.historyId": "77"]
        let characteristics: Set = ["2A2B", "2A9D", "2A9C", "00002A2F-0000-3512-2118-0009AF100700", "FFF1", "FFF4", "2A10", "2A11", "8A21", "8A22", "8A81"]
        var checked = 0
        for entry in ScaleCatalog.all where entry.writes == .settings || entry.writes == .nothing {
            guard case .gatt = entry.make() else { continue }
            let written = people.map { person -> [ScaleGattCommand] in
                guard case .gatt(var driver) = ScaleDriverFactory.make(entry, user: person, saved: saved) else { return [] }
                let context = ScaleGattContext(user: person, now: Date(timeIntervalSince1970: 1_793_534_000),
                                               characteristics: characteristics, saved: saved)
                return driver.connected(context).commands + driver.timerFired(context).commands
            }
            XCTAssertEqual(written[0], written[1], entry.id)
            checked += 1
        }
        XCTAssertEqual(checked, 7)
    }

    func testOptionalFieldsDoNotHoldAScaleBack() throws {
        let s800 = try XCTUnwrap(ScaleCatalog.entry(id: "xiaomi-s800"))
        XCTAssertEqual(s800.setupFields.map(\.key), ["xiaomi-s800.bindKey", "xiaomi-s800.address"])
        XCTAssertEqual(s800.setupFields.map(\.required), [true, false])
        XCTAssertFalse(s800.isReady(saved: ["xiaomi-s800.address": "5A:31:C7:0E:94:2B"]))
        XCTAssertTrue(s800.isReady(saved: ["xiaomi-s800.bindKey": "9c41e7d2035b8fa6172ec4906bd83f55"]))

        let ihealth = try XCTUnwrap(ScaleCatalog.entry(id: "ihealth-hs2s"))
        XCTAssertEqual(ihealth.setupFields.map(\.key), ["hs2s_device_key"])
        XCTAssertEqual(ihealth.setupFields.map(\.secret), [true])
        XCTAssertTrue(ihealth.isReady(saved: [ScaleCatalogEntry.allowProfileKey: "true"]))
    }

    /// This S800 frame does not carry the address, so it opens only with the one from setup.
    func testTheAddressFromSetupReachesTheDriver() throws {
        let entry = try XCTUnwrap(ScaleCatalog.entry(id: "xiaomi-s800"))
        let frame = ScaleAdvertisement(serviceData: ["FE95": ScaleBytes.hex("4859e25131f20e1c6a009efcbe49689ac107000075d984ab")])
        let woman = ScaleUser(age: 41, male: false, heightCm: 167)
        for (address, opens) in [("5A:31:C7:0E:94:2B", true), ("", false), ("5A:31", false), ("no address", false), (nil, false)] as [(String?, Bool)] {
            var saved = ["xiaomi-s800.bindKey": "9c41e7d2035b8fa6172ec4906bd83f55"]
            saved["xiaomi-s800.address"] = address
            guard case .broadcast(var driver) = ScaleDriverFactory.make(entry, user: woman, saved: saved) else { return XCTFail() }
            guard case .finished(let reading) = driver.handle(frame, user: woman) else { XCTAssertFalse(opens); continue }
            XCTAssertTrue(opens)
            XCTAssertEqual(reading.weightKg, 88.15)
        }
    }

    func testTheProfileIsNamedAura() throws {
        let entry = try XCTUnwrap(ScaleCatalog.entry(id: "standard-beurer-sanitas"))
        guard case .gatt(let driver) = ScaleDriverFactory.make(entry, user: ScaleUser(age: 37, male: true, heightCm: 180), saved: [:]),
              let beurer = driver as? StandardBeurerSanitasDriver else { return XCTFail() }
        XCTAssertEqual(beurer.session.profile?.name, "Aura")
    }
}
