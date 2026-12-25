import UIKit
import StrandImport

// MARK: - Reading a lab report with Svea's model
//
// When Svea is on with a model that sees, the report photo goes to that model, which reads any language
// and layout. The person is told first, once per provider: the photo leaves the phone and carries their
// name and ID numbers. The model is asked for result rows only, and its answer runs through the same
// `LabReportReader` as the phone's own read. Anything else (AI off, no vision, a failed call) reads on the
// phone instead.

enum NoopLabAI {
    /// The provider a photo would go to, when one that sees is set up and on.
    @MainActor static var provider: AIProvider? {
        guard FoodAI.canPhotograph, let (provider, _, _) = try? FoodAI.gate() else { return nil }
        return provider
    }

    private static func consentKey(_ provider: AIProvider) -> String { "labs.ai.consent.\(provider.rawValue)" }

    static func hasConsent(_ provider: AIProvider) -> Bool {
        UserDefaults.standard.bool(forKey: consentKey(provider))
    }

    static func giveConsent(_ provider: AIProvider) {
        UserDefaults.standard.set(true, forKey: consentKey(provider))
    }

    static let prompt = """
    You read a medical laboratory report photo. Reply with JSON only, no prose:
    {"date":"YYYY-MM-DD","rows":[{"name":"...","short":"...","value":"...","unit":"...","range":"...","specimen":"..."}]}
    One row per result on the page, in the page's order. "name" is the marker's standard English name;
    "short" is the short name printed beside it (HGB, PLT, LPLTs), or empty. "value", "unit" and "range"
    are exactly as printed, with a dot as the decimal point. A white-cell type printed as a percentage and a
    count gives two rows, the percentage with unit "%". "specimen" is "urine" for a row in a urine section,
    "blood" for a row in a blood, serum or plasma section, and "unclear" when the page does not show which
    sample the row is from. Never guess it from the marker's name. "date" is when the sample was taken, or empty.
    Leave out everything about the person: names, ID and insurance numbers, birth date, age, address,
    doctors and signatures. Do not judge or explain the results.
    """

    /// The report as the model sees it: at most 2,000 pixels on the long side, so small print stays legible.
    static func jpeg(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let longSide = max(image.size.width, image.size.height)
        let scale = min(1, 2000 / max(longSide, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let drawn = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return drawn.jpegData(compressionQuality: 0.8)
    }

    /// The rows and date the model read, or nil when it could not be asked or gave nothing usable.
    @MainActor static func read(_ data: Data) async -> LabReportReader.AIRead? {
        guard let (provider, model, key) = try? FoodAI.gate(), let jpeg = jpeg(data) else { return nil }
        let reply = try? await FoodAI.vision(provider: provider, model: model, key: key, jpeg: jpeg,
                                             text: "Read every result on this laboratory report.",
                                             systemPrompt: prompt, session: .shared)
        return reply.flatMap(LabReportReader.aiRead)
    }
}
