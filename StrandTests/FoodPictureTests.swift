import XCTest
@testable import NOOP_Staging

/// Pack pictures come only from Open Food Facts' own image host, over https (9 Nov 2026).
final class FoodPictureTests: XCTestCase {
    func testOnlyOpenFoodFactsImagesAreKept() {
        XCTAssertNotNil(OpenFoodFacts.imageURL("https://images.openfoodfacts.org/images/products/301/762/042/2003/front_en.879.200.jpg"))
        XCTAssertNil(OpenFoodFacts.imageURL("http://images.openfoodfacts.org/a.jpg"), "https only")
        XCTAssertNil(OpenFoodFacts.imageURL("https://tracker.example.com/a.jpg"))
        XCTAssertNil(OpenFoodFacts.imageURL("https://openfoodfacts.org.evil.com/a.jpg"))
        XCTAssertNil(OpenFoodFacts.imageURL(42))
    }

    func testAProductCarriesItsPicture() {
        let product: [String: Any] = [
            "code": "3017620422003", "product_name": "Nutella", "brands": "Ferrero",
            "nutriments": ["energy-kcal_100g": 539.0, "proteins_100g": 6.3, "carbohydrates_100g": 57.5, "fat_100g": 30.9],
            "image_front_small_url": "https://images.openfoodfacts.org/images/products/301/762/042/2003/front_en.879.200.jpg",
        ]
        let found = OpenFoodFacts.candidate(product)
        XCTAssertEqual(found?.imageURL?.host, "images.openfoodfacts.org")
    }
}
