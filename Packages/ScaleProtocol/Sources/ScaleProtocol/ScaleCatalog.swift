import Foundation

public enum ScaleDriverInstance: Sendable {
    case broadcast(any ScaleBroadcastDriver)
    case gatt(any ScaleGattDriver)
}

/// One model the owner can choose in Settings. The brand groups the list; the rest is what Settings tells
/// the owner before anything is switched on.
public struct ScaleCatalogEntry: Sendable {
    public enum Setup: Sendable, Equatable {
        case none
        /// Works only after the owner enters a value from the maker's app.
        case ownerKey
        /// Works only after the owner enters the scale's Bluetooth address, which iOS hides.
        case ownerAddress
    }
    public enum ScaleWrites: Sendable, Equatable {
        /// Aura only listens.
        case nothing
        /// Clock, display unit or a start command.
        case settings
        /// Takes a user slot or stores a profile on the scale: asked first, because scales are shared.
        case userProfile
    }

    public let id: String
    public let brand: String
    public let model: String
    public let setup: Setup
    public let writes: ScaleWrites
    /// False when this model gives weight only.
    public let composition: Bool
    /// Records carry no person, so a weigh-in must be checked against the owner before it's kept.
    public let mixesPeople: Bool
    public let make: @Sendable () -> ScaleDriverInstance
}

public enum ScaleCatalog {
    public static func entry(id: String) -> ScaleCatalogEntry? { all.first { $0.id == id } }

    /// Brands in display order, models in the order the list holds them.
    public static var byBrand: [(brand: String, entries: [ScaleCatalogEntry])] {
        var order: [String] = []
        for entry in all where !order.contains(entry.brand) { order.append(entry.brand) }
        return order.map { brand in (brand, all.filter { $0.brand == brand }) }
    }

    private static func listen(_ id: String, _ brand: String, _ model: String, setup: ScaleCatalogEntry.Setup = .none,
                               composition: Bool = true, make: @escaping @Sendable () -> any ScaleBroadcastDriver) -> ScaleCatalogEntry {
        ScaleCatalogEntry(id: id, brand: brand, model: model, setup: setup, writes: .nothing, composition: composition,
                          mixesPeople: false, make: { .broadcast(make()) })
    }

    private static func connect(_ id: String, _ brand: String, _ model: String, setup: ScaleCatalogEntry.Setup = .none,
                                writes: ScaleCatalogEntry.ScaleWrites, composition: Bool = true, mixesPeople: Bool = false,
                                make: @escaping @Sendable () -> any ScaleGattDriver) -> ScaleCatalogEntry {
        ScaleCatalogEntry(id: id, brand: brand, model: model, setup: setup, writes: writes, composition: composition,
                          mixesPeople: mixesPeople, make: { .gatt(make()) })
    }

    /// The Xiaomi S400 is not listed: it has its own reader, which is the one checked against a real scale.
    /// The standard profile comes last because it matches any scale with the Bluetooth weight service.
    public static let all: [ScaleCatalogEntry] = [
        connect("mi-scale", "Xiaomi", "Mi Scale / Body Composition", writes: .settings, mixesPeople: true) { MiScaleDriver() },
        listen("xiaomi-s800", "Xiaomi", "S200 / S800", setup: .ownerKey, composition: false) { XiaomiS800Driver() },
        connect("renpho-es-wbe28", "Renpho", "ES-WBE28", writes: .userProfile, composition: false) { RenphoESWBE28Driver() },
        connect("renpho-es26bb", "Renpho", "Elis Solar / ES-26BB", writes: .settings, mixesPeople: true) { RenphoES26BBDriver() },
        listen("etekcity-fit8s", "Etekcity", "Fit 8S") { EtekcityFit8SDriver() },
        connect("etekcity-esf551", "Etekcity", "ESF-551", writes: .nothing) { EtekcityESF551Driver() },
        listen("eufy-c20", "Eufy", "C20") { EufyC20Driver() },
        connect("eufy-c1-p1-a1", "Eufy", "C1 / P1 / A1", writes: .settings, mixesPeople: true) { EufyC1P1A1Driver() },
        connect("eufy-p2", "Eufy", "P2 / P2 Pro", writes: .settings, composition: false) { EufyP2Driver() },
        connect("huawei-scale-3", "Huawei", "Scale 3", setup: .ownerKey, writes: .userProfile, mixesPeople: true) { HuaweiScale3Driver() },
        connect("huawei-scale-3-pro", "Huawei", "Scale 3 Pro", setup: .ownerKey, writes: .userProfile, mixesPeople: true) { HuaweiScale3ProDriver() },
        connect("huawei-scale-2-pro", "Huawei", "Scale 2 Pro", setup: .ownerKey, writes: .userProfile, mixesPeople: true) { HuaweiScale2ProDriver() },
        connect("huawei-hagrid-wsp", "Huawei", "Other WSP models", setup: .ownerKey, writes: .userProfile, mixesPeople: true) { HuaweiHagridGenericDriver() },
        connect("huawei-ah100", "Huawei", "AH100", setup: .ownerAddress, writes: .userProfile, mixesPeople: true) { HuaweiAH100Driver() },
        connect("huawei-ch100", "Huawei", "CH100", setup: .ownerAddress, writes: .userProfile, mixesPeople: true) { HuaweiCH100Driver() },
        connect("honor-scale-2", "Honor", "Scale 2", setup: .ownerKey, writes: .userProfile, mixesPeople: true) { HonorScale2Driver() },
        connect("yunmai-mini", "Yunmai", "Mini", writes: .userProfile) { YunmaiMiniDriver() },
        connect("yunmai-se", "Yunmai", "SE", writes: .userProfile, composition: false) { YunmaiSEDriver() },
        listen("yunmai-x", "Yunmai", "X") { YunmaiXDriver() },
        connect("picooc", "Picooc", "Connected models", writes: .userProfile) { PicoocDriver() },
        connect("1byone-classic", "1byone", "Classic", writes: .settings, mixesPeople: true) { OneByoneDriver() },
        connect("1byone-new", "1byone", "New", writes: .userProfile, mixesPeople: true) { OneByoneNewDriver() },
        connect("weightgurus-a3", "Weight Gurus", "0376", writes: .userProfile, mixesPeople: true) { WeightGurusA3Driver() },
        connect("ihealth-hs2s", "iHealth", "HS2S / HS2S Pro", writes: .userProfile, mixesPeople: true) { IHealthHs2sDriver() },
        connect("hume-dara2", "Hume", "Dara 2.0", writes: .userProfile) { HumeDara2Driver() },
        connect("fittrack-dara", "FitTrack", "Dara 2.0", writes: .userProfile) { FitTrackDaraDriver() },
        connect("beurer-sanitas", "Beurer / Sanitas", "Older models", writes: .userProfile) { BeurerSanitasDriver() },
        connect("standard-beurer-sanitas", "Beurer / Sanitas", "Newer models", writes: .userProfile, mixesPeople: true) { StandardBeurerSanitasDriver() },
        connect("omron-wlc", "Omron", "WLC models", writes: .userProfile) { OmronWlcDriver() },
        connect("medisana-bs44x", "Medisana", "BS 44x", writes: .settings, mixesPeople: true) { MedisanaBs44xDriver() },
        connect("soehnle", "Soehnle", "Shape / Style", writes: .userProfile) { SoehnleDriver() },
        connect("qn", "QN and resold brands", "Connected models", writes: .userProfile, mixesPeople: true) { QNDriver() },
        listen("qn-broadcast", "QN and resold brands", "Broadcast models", composition: false) { QNBroadcastDriver() },
        listen("okok", "OKOK and resold brands", "Broadcast models") { OkOkDriver() },
        listen("ailink", "AiLink and resold brands", "Broadcast models") { AiLinkBroadcastDriver() },
        listen("aaax", "Other", "AAA-series", composition: false) { AAAxDriver() },
        listen("scaleup", "Other", "Scale Up", composition: false) { ScaleUpDriver() },
        connect("standard-weight", "Any other scale", "Bluetooth weight standard", writes: .userProfile, mixesPeople: true) { StandardWeightDriver() },
    ]
}
