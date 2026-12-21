import XCTest
@testable import Underss

@MainActor
final class PromptBrowserModelTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let name = "PromptBrowserModelTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private let catalog = PromptCatalog(entries: [
        CatalogPrompt(id: 1, text: "sunset beach", isMature: false),
        CatalogPrompt(id: 2, text: "nude beach", isMature: true),
        CatalogPrompt(id: 3, text: "a cat on a sofa", isMature: false),
    ])

    func testIncludeMatureDefaultsToFalseAndPersists() {
        let defaults = freshDefaults()
        let first = PromptBrowserModel(catalog: catalog, defaults: defaults)
        XCTAssertFalse(first.includeMature)
        first.includeMature = true
        let second = PromptBrowserModel(catalog: catalog, defaults: defaults)
        XCTAssertTrue(second.includeMature)
    }

    func testResultsUpdateWhenQueryChanges() {
        let model = PromptBrowserModel(catalog: catalog, defaults: freshDefaults())
        XCTAssertEqual(model.results.map(\.id), [1, 3])
        model.query = "cat"
        model.updateResults()
        XCTAssertEqual(model.results.map(\.id), [3])
        model.query = "zzz"
        model.updateResults()
        XCTAssertTrue(model.results.isEmpty)
        model.query = "beach"
        model.updateResults()
        model.includeMature = true
        XCTAssertEqual(model.results.map(\.id), [1, 2])
    }

    func testQueryChangeIsDebounced() async throws {
        let model = PromptBrowserModel(catalog: catalog, defaults: freshDefaults())
        model.query = "cat"
        XCTAssertEqual(model.results.map(\.id), [1, 3], "results must not update synchronously")
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(model.results.map(\.id), [3])
    }

    func testShufflePicksOneResultAndRespectsMatureFlag() {
        let model = PromptBrowserModel(catalog: catalog, defaults: freshDefaults())
        for _ in 0..<30 {
            model.shuffle()
            XCTAssertEqual(model.results.count, 1)
            XCTAssertFalse(model.results[0].isMature)
        }
    }

    func testShuffleOnEmptyCatalogDoesNotCrash() {
        let model = PromptBrowserModel(catalog: PromptCatalog(entries: []), defaults: freshDefaults())
        model.shuffle()
        XCTAssertTrue(model.results.isEmpty)
    }
}
