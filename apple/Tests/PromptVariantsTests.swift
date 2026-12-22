import XCTest
@testable import Underss

final class PromptVariantsTests: XCTestCase {
    private func all(_ text: String) -> [String] {
        (0..<PromptVariants.combinationCount(text)).map { PromptVariants.resolve(text, combination: $0) }
    }

    func testPlainTextIsUntouched() {
        let text = "a cat on a sofa,  soft light"
        XCTAssertEqual(PromptVariants.combinationCount(text), 1)
        XCTAssertEqual(PromptVariants.resolve(text, combination: 0), text)
        XCTAssertEqual(PromptVariants.resolve(text, combination: 7), text)
    }

    func testOneGroupWalksThroughItsOptionsInOrder() {
        XCTAssertEqual(all("a {red|blue|green} car"), ["a red car", "a blue car", "a green car"])
    }

    func testCombinationWrapsAround() {
        let text = "a {red|blue|green} car"
        XCTAssertEqual(PromptVariants.resolve(text, combination: 3), "a red car")
        XCTAssertEqual(PromptVariants.resolve(text, combination: 100_001), "a green car")
        XCTAssertEqual(PromptVariants.resolve(text, combination: -1), "a green car")
    }

    func testTwoGroupsChangeTheFirstFastest() {
        XCTAssertEqual(all("{cat|dog} in {snow|rain|sun}"),
                       ["cat in snow", "dog in snow", "cat in rain", "dog in rain", "cat in sun", "dog in sun"])
    }

    func testEveryCombinationIsDifferent() {
        let results = all("{a|b|c} {1|2} {x|y|z|w}")
        XCTAssertEqual(results.count, 24)
        XCTAssertEqual(Set(results).count, 24)
    }

    func testNestedGroups() {
        XCTAssertEqual(all("a {cat|{small|big} dog}"), ["a cat", "a small dog", "a big dog"])
        XCTAssertEqual(all("{best {red|blue}}"), ["{best red}", "{best blue}"], "braces without a choice of their own stay")
    }

    func testBracesWithoutAChoiceAreKept() {
        for text in ["{{masterpiece}}, a cat", "a {red car", "a red} car", "a | b", "a {red|blue car", "a red|blue} car", "{only}"] {
            XCTAssertEqual(PromptVariants.combinationCount(text), 1, text)
            XCTAssertEqual(PromptVariants.resolve(text, combination: 0), text)
        }
        XCTAssertEqual(all("{{masterpiece}} {a|b}"), ["{{masterpiece}} a", "{{masterpiece}} b"])
    }

    func testEmptyOptionLeavesNoGaps() {
        XCTAssertEqual(all("a cat{|, wearing a hat}"), ["a cat", "a cat, wearing a hat"])
        XCTAssertEqual(all("a {|fluffy} cat"), ["a cat", "a fluffy cat"])
        XCTAssertEqual(all("cat, {|red}, dog"), ["cat, dog", "cat, red, dog"])
    }

    func testOptionsAreTrimmed() {
        XCTAssertEqual(all("{ red | blue }"), ["red", "blue"])
    }

    func testHugeCountsAreCappedAndStillResolve() {
        let text = Array(repeating: "{0|1|2|3|4|5|6|7|8|9}", count: 30).joined(separator: " ")
        XCTAssertEqual(PromptVariants.combinationCount(text), PromptVariants.countLimit)
        let resolved = PromptVariants.resolve(text, combination: 123_456_789)
        XCTAssertFalse(resolved.contains("{"))
        XCTAssertEqual(resolved.split(separator: " ").count, 30)
    }

    func testTheExampleOffersAChoice() {
        XCTAssertGreaterThan(PromptVariants.combinationCount(PromptVariants.example), 1)
    }

    // MARK: In the Create session

    /// A session with its own settings and gallery folder, and what to call to remove them again
    @MainActor
    private func makeSession() -> (session: CreateSession, cleanUp: () -> Void) {
        let suite = "underss.variants.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("variants-tests-\(UUID().uuidString)", isDirectory: true)
        let session = CreateSession(generator: ImageGenerator(), gallery: GalleryStore(directory: directory),
                                    prompts: PromptLibrary(defaults: defaults), defaults: defaults)
        return (session, {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        })
    }

    /// With a fixed seed every option is tried on that seed before the seed counts up
    @MainActor
    func testABatchWithAFixedSeedComparesTheOptions() {
        let (session, cleanUp) = makeSession()
        defer { cleanUp() }
        session.prompt = "a {red|blue} car"
        let requests = (0..<4).map { session.batchRequest(at: $0, startSeed: 10, firstVariation: 0) }
        XCTAssertEqual(requests.map(\.prompt), ["a red car", "a blue car", "a red car", "a blue car"])
        XCTAssertEqual(requests.map(\.userPrompt), ["a red car", "a blue car", "a red car", "a blue car"], "the picture records what it was made from")
        XCTAssertEqual(requests.map(\.seed), [10, 10, 11, 11])
    }

    /// With a random seed the batch starts anywhere and takes the next combination for each image
    @MainActor
    func testABatchWithARandomSeedWalksOnFromItsStart() {
        let (session, cleanUp) = makeSession()
        defer { cleanUp() }
        session.prompt = "a {red|blue|green} car"
        let requests = (0..<3).map { session.batchRequest(at: $0, startSeed: nil, firstVariation: 7) }
        XCTAssertEqual(requests.map(\.prompt), ["a blue car", "a green car", "a red car"])
        XCTAssertEqual(requests.map(\.seed), [nil, nil, nil])
    }

    /// No choices: exactly what a batch did before, a fixed seed counting up by one per image
    @MainActor
    func testABatchWithoutChoicesCountsTheSeedUp() {
        let (session, cleanUp) = makeSession()
        defer { cleanUp() }
        session.prompt = "  a red car "
        session.styleID = "photo"
        let requests = (0..<3).map { session.batchRequest(at: $0, startSeed: 10, firstVariation: 0) }
        XCTAssertEqual(requests.map(\.seed), [10, 11, 12])
        XCTAssertEqual(Set(requests.map(\.prompt)), [session.effectivePrompt])
        XCTAssertEqual(requests[0].userPrompt, "a red car")
        XCTAssertEqual(requests[0].styleID, "photo")
        XCTAssertEqual(session.batchRequest(at: 0, startSeed: UInt32.max, firstVariation: 0).seed, UInt32.max)
        XCTAssertEqual(session.batchRequest(at: 1, startSeed: UInt32.max, firstVariation: 0).seed, 0, "the seed wraps instead of overflowing")
    }

    /// The Create screen previews (and counts tokens for) the first combination, with the style's words around it
    @MainActor
    func testSessionCountsVariationsAndPreviewsTheFirst() {
        let (session, cleanUp) = makeSession()
        defer { cleanUp() }
        session.prompt = "a {red|blue} car"
        session.styleID = "photo"
        XCTAssertEqual(session.variationCount, 2)
        XCTAssertEqual(session.effectivePrompt, PromptStyle.with(id: "photo").apply(to: "a red car"))

        session.prompt = "a red car"
        XCTAssertEqual(session.variationCount, 1)
        XCTAssertEqual(session.effectivePrompt, PromptStyle.with(id: "photo").apply(to: "a red car"))
    }
}
