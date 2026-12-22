import XCTest
@testable import Underss

final class PromptAdapterTests: XCTestCase {
    func testStripsPonyTags() {
        let r = PromptAdapter.adapt("score_9, score_8_up, rating_explicit, source_anime, a cat on a sofa")
        XCTAssertEqual(r.text, "a cat on a sofa")
        XCTAssertTrue(r.removed.contains("score_9"))
        XCTAssertTrue(r.removed.contains("rating_explicit"))
    }

    func testRemovesBreakKeyword() {
        XCTAssertEqual(PromptAdapter.adapt("a, BREAK, b").text, "a, b")
        XCTAssertEqual(PromptAdapter.adapt("a BREAK b").text, "a, b")
    }

    func testUnwrapsWeights() {
        XCTAssertEqual(PromptAdapter.adapt("((indoors:1.5)), (barn:.8), (hay:1.2)").text, "indoors, barn, hay")
    }

    func testUnbalancedBracketsDoNotCrashOrLeakSyntax() {
        let text = PromptAdapter.adapt("((a:1.5), b)").text
        XCTAssertFalse(text.contains("("))
        XCTAssertFalse(text.contains(")"))
        XCTAssertFalse(text.contains(":1.5"))
        XCTAssertEqual(text, "a, b")
        XCTAssertEqual(PromptAdapter.adapt("[a], (b:1.), c:0.5").text, "a, b, c")
    }

    func testDropsLoraTags() {
        XCTAssertEqual(PromptAdapter.adapt("<lora:foo:0.8>, a dog").text, "a dog")
    }

    func testDedupesCaseInsensitively() {
        XCTAssertEqual(PromptAdapter.adapt("Red, red, RED, blue").text, "Red, blue")
    }

    func testCollapsesWhitespaceAndNewlines() {
        // Runs of spaces/tabs collapse; newlines act as tag separators
        XCTAssertEqual(PromptAdapter.adapt("  a   cat\ton  a sofa ,\n\n  b  ").text, "a cat on a sofa, b")
    }

    func testAllPonyBecomesEmpty() {
        XCTAssertEqual(PromptAdapter.adapt("score_9, score_8_up").text, "")
    }

    func testTrimsToTokenLimitAtTagBoundary() {
        let r = PromptAdapter.adapt("a b, c d, e f, g h", tokenLimit: 5, tokenCount: { $0.split(separator: " ").count })
        XCTAssertEqual(r.text, "a b, c d")
        XCTAssertTrue(r.wasTrimmed)
    }

    func testWithoutCounterUsesCharacterHeuristic() {
        let input = (0..<100).map { String(format: "tag%03d", $0) }.joined(separator: ", ")
        XCTAssertGreaterThan(input.count, 600)
        let r = PromptAdapter.adapt(String(input.prefix(600)), tokenCount: nil)
        XCTAssertLessThanOrEqual(r.text.count, 300)
        XCTAssertTrue(r.wasTrimmed)
        XCTAssertTrue(r.text.hasSuffix("0") || r.text.last!.isNumber)
        XCTAssertFalse(r.text.hasSuffix(","))
    }

    func testShortPromptUntouchedAndNotTrimmed() {
        let r = PromptAdapter.adapt("a cat, on a sofa")
        XCTAssertEqual(r.text, "a cat, on a sofa")
        XCTAssertFalse(r.wasTrimmed)
        XCTAssertTrue(r.removed.isEmpty)
    }
}
