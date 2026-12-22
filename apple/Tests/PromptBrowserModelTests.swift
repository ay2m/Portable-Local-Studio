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

    func testFavoritesPersistAndListNewestFirst() {
        let defaults = freshDefaults()
        let model = PromptBrowserModel(catalog: catalog, defaults: defaults)
        let all = model.results
        model.toggleFavorite(all[0])
        model.toggleFavorite(all[1])
        XCTAssertTrue(model.isFavorite(all[0]))
        model.scope = .favorites
        XCTAssertEqual(model.results.map(\.id), [3, 1])
        model.toggleFavorite(all[1])
        XCTAssertEqual(model.results.map(\.id), [1])
        let reopened = PromptBrowserModel(catalog: catalog, defaults: defaults)
        XCTAssertEqual(reopened.favoriteIDs, [1])
    }

    func testFavoritesScopeFiltersByQueryAndMature() {
        let defaults = freshDefaults()
        defaults.set([2, 3, 1], forKey: SettingsKey.catalogFavorites)
        let model = PromptBrowserModel(catalog: catalog, defaults: defaults)
        model.scope = .favorites
        XCTAssertEqual(model.results.map(\.id), [3, 1])
        model.includeMature = true
        XCTAssertEqual(model.results.map(\.id), [2, 3, 1])
        model.query = "beach"
        model.updateResults()
        XCTAssertEqual(model.results.map(\.id), [2, 1])
        model.query = "#3"
        model.updateResults()
        XCTAssertEqual(model.results.map(\.id), [3])
    }

    func testRecentMovesToFrontIsCappedAndClears() {
        let entries = (1...40).map { CatalogPrompt(id: $0, text: "p\($0)", isMature: false) }
        let model = PromptBrowserModel(catalog: PromptCatalog(entries: entries), defaults: freshDefaults())
        for e in entries { model.markUsed(e) }
        model.markUsed(entries[20])
        XCTAssertEqual(model.recentIDs.count, PromptBrowserModel.recentLimit)
        XCTAssertEqual(model.recentIDs.first, 21)
        XCTAssertEqual(model.recentIDs.filter { $0 == 21 }.count, 1)
        model.scope = .recent
        XCTAssertEqual(model.results.first?.id, 21)
        model.clearRecent()
        XCTAssertTrue(model.results.isEmpty)
    }

    func testShuffleFromFavoritesSwitchesToAll() {
        let model = PromptBrowserModel(catalog: catalog, defaults: freshDefaults())
        model.scope = .favorites
        model.shuffle()
        XCTAssertEqual(model.scope, .all)
        XCTAssertEqual(model.results.count, 1)
    }

    // MARK: Adapt for SD 1.5 and categories

    private let ponyCatalog = PromptCatalog(entries: [
        CatalogPrompt(id: 1, text: "score_9, score_8_up, (masterpiece:1.2), cat on a sofa, cat on a sofa", isMature: false),
        CatalogPrompt(id: 2, text: "score_9, score_8_up, source_anime", isMature: false),
        CatalogPrompt(id: 3, text: "portrait of a woman, nude", isMature: true),
        CatalogPrompt(id: 4, text: "portrait of an old man", isMature: false),
        CatalogPrompt(id: 5, text: "mountain lake at sunset", isMature: false),
    ])

    func testAdaptDefaultsToTrueAndPersists() {
        let defaults = freshDefaults()
        let first = PromptBrowserModel(catalog: ponyCatalog, defaults: defaults)
        XCTAssertTrue(first.adaptForSD15)
        first.adaptForSD15 = false
        XCTAssertFalse(PromptBrowserModel(catalog: ponyCatalog, defaults: defaults).adaptForSD15)
        XCTAssertEqual(defaults.object(forKey: SettingsKey.adaptPrompts) as? Bool, false)
    }

    func testTextToUseAdaptsWhenOn() {
        let model = PromptBrowserModel(catalog: ponyCatalog, defaults: freshDefaults())
        let result = model.textToUse(for: ponyCatalog.entry(id: 1)!, tokenCount: nil)
        XCTAssertEqual(result.text, "masterpiece, cat on a sofa")
        XCTAssertNotNil(result.adapted)
        XCTAssertFalse(result.adapted!.removed.isEmpty)
    }

    func testTextToUseReturnsOriginalWhenOff() {
        let model = PromptBrowserModel(catalog: ponyCatalog, defaults: freshDefaults())
        model.adaptForSD15 = false
        let item = ponyCatalog.entry(id: 1)!
        let result = model.textToUse(for: item, tokenCount: nil)
        XCTAssertEqual(result.text, item.text)
        XCTAssertNil(result.adapted)
    }

    func testEmptyAdaptationFallsBackToOriginal() {
        let model = PromptBrowserModel(catalog: ponyCatalog, defaults: freshDefaults())
        let item = ponyCatalog.entry(id: 2)!
        let result = model.textToUse(for: item, tokenCount: nil)
        XCTAssertEqual(result.text, item.text)
        XCTAssertFalse(result.text.isEmpty)
        XCTAssertNil(result.adapted)
    }

    func testCategoryFilterNarrowsResultsAndKeepsMatureOff() {
        let model = PromptBrowserModel(catalog: ponyCatalog, defaults: freshDefaults())
        model.category = .portrait
        XCTAssertEqual(model.results.map(\.id), [4], "mature portrait must stay hidden")
        model.includeMature = true
        XCTAssertEqual(model.results.map(\.id), [3, 4])
        model.category = nil
        XCTAssertEqual(model.results.map(\.id), [1, 2, 3, 4, 5])
    }

    func testCategoryFilterAppliesInFavoritesAndRecent() {
        let model = PromptBrowserModel(catalog: ponyCatalog, defaults: freshDefaults())
        for id in [3, 4, 5] { model.toggleFavorite(ponyCatalog.entry(id: id)!) }
        model.scope = .favorites
        model.category = .portrait
        XCTAssertEqual(model.results.map(\.id), [4], "mature favorite stays hidden under a chip")
        model.category = .landscape
        XCTAssertEqual(model.results.map(\.id), [5])
        model.scope = .recent
        XCTAssertTrue(model.results.isEmpty)
        model.markUsed(ponyCatalog.entry(id: 5)!)
        model.markUsed(ponyCatalog.entry(id: 4)!)
        XCTAssertEqual(model.results.map(\.id), [5])
    }

    func testEmptyStateKinds() {
        let model = PromptBrowserModel(catalog: ponyCatalog, defaults: freshDefaults())
        model.scope = .favorites
        XCTAssertEqual(model.emptyStateKind, .noFavorites)
        model.toggleFavorite(ponyCatalog.entry(id: 5)!)
        model.category = .portrait
        XCTAssertTrue(model.results.isEmpty)
        XCTAssertEqual(model.emptyStateKind, .noMatches, "favorites exist but the chip filters them out")
        model.category = nil
        model.scope = .recent
        XCTAssertEqual(model.emptyStateKind, .noRecents)
        model.query = "zzz"
        XCTAssertEqual(model.emptyStateKind, .noMatches)
        let empty = PromptBrowserModel(catalog: PromptCatalog(entries: []), defaults: freshDefaults())
        XCTAssertEqual(empty.emptyStateKind, .catalogEmpty)
    }

    func testShuffleRespectsCategory() {
        let cat = PromptCatalog(entries: [
            CatalogPrompt(id: 1, text: "a bowl of pasta", isMature: false),
            CatalogPrompt(id: 2, text: "a sunny beach", isMature: false),
            CatalogPrompt(id: 3, text: "pizza and cake", isMature: false),
            CatalogPrompt(id: 4, text: "nude pasta", isMature: true),
        ])
        let model = PromptBrowserModel(catalog: cat, defaults: freshDefaults())
        model.category = .food
        for _ in 0..<30 {
            model.shuffle()
            XCTAssertEqual(model.results.count, 1)
            XCTAssertTrue([1, 3].contains(model.results[0].id))
        }
        model.category = .animals
        let before = model.results.map(\.id)
        model.shuffle()
        XCTAssertEqual(model.results.map(\.id), before, "no candidates: results unchanged")
    }

    // MARK: Adaptation memo

    private let longCatalog = PromptCatalog(entries: [
        CatalogPrompt(id: 1, text: (0..<60).map { "tag\($0) word" }.joined(separator: ", "), isMature: false),
    ])

    func testMemoRecomputesOnceTokenizerBecomesReady() {
        let model = PromptBrowserModel(catalog: longCatalog, defaults: freshDefaults())
        let item = longCatalog.entry(id: 1)!
        var ready = false
        // three tokens per word, so the real limit is stricter than the character estimate
        let wordCount: (String) -> Int? = { text in
            ready ? self.wordCount0(text) * 3 : nil
        }
        let heuristic = model.textToUse(for: item, tokenCount: wordCount)
        XCTAssertGreaterThan(wordCount0(heuristic.text) * 3, 75, "character estimate lets this through")
        ready = true
        let exact = model.textToUse(for: item, tokenCount: wordCount)
        XCTAssertLessThanOrEqual(wordCount(exact.text)!, 75)
        XCTAssertTrue(exact.adapted?.wasTrimmed ?? false)
    }

    private func wordCount0(_ text: String) -> Int {
        text.split(whereSeparator: { $0 == " " || $0 == "," }).count
    }

    func testMemoDoesNotRetokeniseForStableCounter() {
        let model = PromptBrowserModel(catalog: longCatalog, defaults: freshDefaults())
        let item = longCatalog.entry(id: 1)!
        var calls = 0
        let counter: (String) -> Int? = { calls += 1; return self.wordCount0($0) }
        let first = model.textToUse(for: item, tokenCount: counter)
        let after = calls
        XCTAssertGreaterThan(after, 0)
        for _ in 0..<20 { XCTAssertEqual(model.textToUse(for: item, tokenCount: counter).text, first.text) }
        XCTAssertEqual(calls, after)
        // without any counter the estimate is final and cached too
        XCTAssertEqual(model.textToUse(for: item, tokenCount: nil).text, first.text, "cache hit")
    }

    func testTogglingAdaptClearsMemo() {
        let model = PromptBrowserModel(catalog: longCatalog, defaults: freshDefaults())
        let item = longCatalog.entry(id: 1)!
        var calls = 0
        let counter: (String) -> Int? = { calls += 1; return self.wordCount0($0) }
        _ = model.textToUse(for: item, tokenCount: counter)
        let after = calls
        model.adaptForSD15 = false
        XCTAssertEqual(model.textToUse(for: item, tokenCount: counter).text, item.text)
        model.adaptForSD15 = true
        _ = model.textToUse(for: item, tokenCount: counter)
        XCTAssertGreaterThan(calls, after, "recomputed after the toggle")
    }
}
