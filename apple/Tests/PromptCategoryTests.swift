import XCTest
@testable import Underss

final class PromptCategoryTests: XCTestCase {
    func testClassifyExamples() {
        XCTAssertEqual(PromptCategory.classify("portrait of a woman, 85mm"), [.portrait])
        XCTAssertTrue(PromptCategory.classify("misty mountain landscape at sunrise").contains(.landscape))
        XCTAssertTrue(PromptCategory.classify("anime girl, manga style").contains(.anime))
        XCTAssertTrue(PromptCategory.classify("dragon in a castle").contains(.fantasy))
        XCTAssertTrue(PromptCategory.classify("cyberpunk city, spaceship, neon").contains(.scifi))
        XCTAssertTrue(PromptCategory.classify("gothic cathedral interior").contains(.architecture))
        XCTAssertTrue(PromptCategory.classify("a fox in the forest").contains(.animals))
        XCTAssertTrue(PromptCategory.classify("a plate of pasta").contains(.food))
    }

    func testClassifyUnrelatedIsEmpty() {
        XCTAssertTrue(PromptCategory.classify("zzz").isEmpty)
        XCTAssertTrue(PromptCategory.classify("").isEmpty)
    }

    func testWordBoundaryGuard() {
        XCTAssertFalse(PromptCategory.classify("catalog").contains(.animals))
        XCTAssertFalse(PromptCategory.classify("a scatter plot").contains(.animals))
        XCTAssertFalse(PromptCategory.classify("Dogma").contains(.animals))
    }

    func testSeparatorsAndPhrases() {
        XCTAssertTrue(PromptCategory.classify("a sci-fi movie").contains(.scifi))
        XCTAssertTrue(PromptCategory.classify("Close-up of eyes").contains(.portrait))
        XCTAssertTrue(PromptCategory.classify("cute_cat,sitting").contains(.animals))
        XCTAssertTrue(PromptCategory.classify("ice cream cone").contains(.food))
        XCTAssertFalse(PromptCategory.classify("ice, cream").contains(.food))
        XCTAssertTrue(PromptCategory.classify("(masterpiece:1.2), manga panel").contains(.anime))
    }

    func testDepthOfFieldIsNotLandscape() {
        XCTAssertFalse(PromptCategory.classify("portrait, depth of field, bokeh").contains(.landscape))
    }

    func testBareFaceIsNotPortrait() {
        XCTAssertFalse(PromptCategory.classify("beautiful face").contains(.portrait))
    }

    func testBare1girlIsNotAnime() {
        XCTAssertFalse(PromptCategory.classify("1girl, solo").contains(.anime))
        XCTAssertFalse(PromptCategory.classify("2boys, 1boy, 2girls").contains(.anime))
    }

    func testBedroomIsNotArchitecture() {
        XCTAssertFalse(PromptCategory.classify("a cozy bedroom").contains(.architecture))
        XCTAssertFalse(PromptCategory.classify("modern kitchen").contains(.architecture))
    }

    func testCaseInsensitive() {
        XCTAssertTrue(PromptCategory.classify("PORTRAIT of a Knight").contains(.portrait))
    }

    func testMetadata() {
        XCTAssertEqual(PromptCategory.allCases.count, 8)
        XCTAssertEqual(Set(PromptCategory.allCases.map(\.id)).count, 8)
        XCTAssertTrue(PromptCategory.allCases.allSatisfy { !$0.symbol.isEmpty })
    }

    func testCategorySearchRespectsMatureToggle() {
        let catalog = PromptCatalog(entries: [
            CatalogPrompt(id: 1, text: "nude portrait of a woman", isMature: true),
            CatalogPrompt(id: 2, text: "portrait of an old man", isMature: false),
            CatalogPrompt(id: 3, text: "a plate of pasta", isMature: false),
        ])
        XCTAssertEqual(catalog.search("", includeMature: false, category: .portrait, limit: 10).map(\.id), [2])
        XCTAssertEqual(catalog.search("", includeMature: true, category: .portrait, limit: 10).map(\.id), [1, 2])
        XCTAssertEqual(catalog.search("woman", includeMature: false, category: .portrait, limit: 10).map(\.id), [])
    }

    func testCategoryCombinesWithQueryAndLimit() {
        let catalog = PromptCatalog(entries: (1...5).map { CatalogPrompt(id: $0, text: "portrait of fox \($0)", isMature: false) }
            + [CatalogPrompt(id: 9, text: "portrait of a woman", isMature: false)])
        XCTAssertEqual(catalog.search("fox", includeMature: false, category: .portrait, limit: 3).count, 3)
        XCTAssertEqual(catalog.search("fox", includeMature: false, category: .food, limit: 3).count, 0)
    }

    func testPinnedPromptNumberHonoursCategory() {
        let catalog = PromptCatalog(entries: [
            CatalogPrompt(id: 8, text: "a dog", isMature: false),
            CatalogPrompt(id: 1, text: "8 portraits of cats", isMature: false),
        ])
        XCTAssertEqual(catalog.search("8", includeMature: false, category: .portrait, limit: 5).map(\.id), [1])
    }

    func testNilCategoryMatchesOldSearch() {
        let catalog = PromptCatalog(entries: [
            CatalogPrompt(id: 1, text: "portrait of a fox", isMature: false),
            CatalogPrompt(id: 2, text: "nude fox", isMature: true),
            CatalogPrompt(id: 3, text: "a plate of pasta", isMature: false),
        ])
        for mature in [false, true] {
            XCTAssertEqual(catalog.search("fox", includeMature: mature, category: nil, limit: 10),
                           catalog.search("fox", includeMature: mature, limit: 10))
            XCTAssertEqual(catalog.search("", includeMature: mature, category: nil, limit: 10),
                           catalog.search("", includeMature: mature, limit: 10))
        }
    }

    func testCategoryTitlesAreLocalized() throws {
        // Every title key must exist in the string catalog (LocalizationTests checks ar coverage).
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Shared/Localizable.xcstrings")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let strings = try XCTUnwrap(json?["strings"] as? [String: Any])
        for key in ["Portrait", "Landscape", "Anime", "Fantasy", "Sci-fi", "Architecture", "Animals", "Food"] {
            XCTAssertNotNil(strings[key], key)
        }
    }
}
