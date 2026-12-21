import XCTest
@testable import Underss

final class PromptCatalogTests: XCTestCase {
    func testParseSkipsBlankAndMalformedLines() {
        let jsonl = "{\"id\":1,\"prompt\":\"a cat\"}\n\nnot json\n{\"id\":2,\"prompt\":\"a dog\"}"
        XCTAssertEqual(PromptCatalog.parse(jsonl: jsonl).map(\.id), [1, 2])
    }

    func testMatureFlagging() {
        XCTAssertTrue(PromptCatalog.isMature("score_9, rating_explicit, 1girl"))
        XCTAssertFalse(PromptCatalog.isMature("a cat on a sofa"))
    }

    func testMatureFamiliesFlag() {
        let flagged = [
            "sexy girl", "sex scene", "nudity", "nude model", "nipple close-up", "large breasts", "porn star", "NSFW",
            "erotic art", "hentai style", "BDSM gear", "uncensored", "vagina", "vaginal", "labia", "anus", "pubic hair",
            "areola", "spread legs", "lingerie", "panties", "cleavage", "cum", "penis", "pussy", "topless", "naked",
            "rating_explicit", "rating_questionable", "nipples", "Sex", "panties_aside", "cumming", "boobs", "fellatio",
        ]
        for text in flagged { XCTAssertTrue(PromptCatalog.isMature(text), text) }
    }

    func testMatureFalsePositivesAvoided() {
        for text in ["sextant on a ship", "Essex countryside", "a document", "analysis chart", "cucumber", "Sussex", "scum", "a cat", "nudge forward", "breastplate armor", "cocktail dress"] {
            XCTAssertFalse(PromptCatalog.isMature(text), text)
        }
    }

    func testSearchIsDiacriticInsensitive() {
        let catalog = PromptCatalog(entries: [CatalogPrompt(id: 1, text: "Café au lait", isMature: false)])
        XCTAssertEqual(catalog.search("cafe", includeMature: false, limit: 5).count, 1)
        XCTAssertEqual(catalog.search("CAFÉ", includeMature: false, limit: 5).count, 1)
    }

    func testSearchHidesMatureByDefault() {
        let catalog = PromptCatalog(entries: [
            CatalogPrompt(id: 1, text: "sunset beach", isMature: false),
            CatalogPrompt(id: 2, text: "nude beach", isMature: true),
        ])
        XCTAssertEqual(catalog.search("beach", includeMature: false, limit: 10).count, 1)
        XCTAssertEqual(catalog.search("beach", includeMature: true, limit: 10).count, 2)
    }

    func testSearchIsCaseInsensitiveAndLimited() {
        let entries = (1...5).map { CatalogPrompt(id: $0, text: "Red Fox \($0)", isMature: false) }
        let catalog = PromptCatalog(entries: entries)
        XCTAssertEqual(catalog.search("rED fOX", includeMature: false, limit: 3).count, 3)
    }

    func testRandomOnEmptyReturnsNil() {
        XCTAssertNil(PromptCatalog(entries: []).random(includeMature: true))
    }

    func testRandomRespectsMatureToggle() {
        let catalog = PromptCatalog(entries: [CatalogPrompt(id: 1, text: "nude", isMature: true)])
        XCTAssertNil(catalog.random(includeMature: false))
        XCTAssertEqual(catalog.random(includeMature: true)?.id, 1)
    }

    func testBundledCatalogHasThousandsOfPrompts() {
        XCTAssertGreaterThan(PromptCatalog.bundled().count, 10_000)
    }
}
