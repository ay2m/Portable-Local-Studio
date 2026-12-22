import Foundation

/// Result of adapting a library prompt for Stable Diffusion 1.5.
struct AdaptedPrompt: Equatable {
    let text: String
    let removed: [String]
    let wasTrimmed: Bool
}

/// Pure text transform: strips syntax SD 1.5 doesn't understand (Pony score/source/rating tags,
/// BREAK, LoRA tags, emphasis weights), dedupes tags and trims to the CLIP token limit.
enum PromptAdapter {
    private static let weightedGroup = try! NSRegularExpression(
        pattern: #"\(([^()]*?)(?:\s*:\s*[-+]?(?:\d+\.?\d*|\.\d+))?\s*\)"#)
    private static let trailingWeight = try! NSRegularExpression(
        pattern: #"\s*:\s*[-+]?(?:\d+\.?\d*|\.\d+)\s*$"#)
    private static let extraTag = try! NSRegularExpression(pattern: #"<\s*(?:lora|lyco)\s*:[^>]*>"#, options: .caseInsensitive)
    private static let breakWord = try! NSRegularExpression(pattern: #"\bBREAK\b"#)
    private static let dropped = try! NSRegularExpression(
        pattern: #"^(?:score_\d+(?:_up|_down)?|source_\w+|rating_\w+|BREAK)$"#, options: .caseInsensitive)

    static func adapt(_ text: String, tokenLimit: Int = 75, tokenCount: ((String) -> Int?)? = nil) -> AdaptedPrompt {
        var removed: [String] = []
        // Record each LoRA/LyCORIS tag (as written) so the removed count is honest.
        for match in extraTag.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            if let range = Range(match.range, in: text) { removed.append(String(text[range])) }
        }
        var work = replace(extraTag, in: text, with: ",")
        work = replace(breakWord, in: work, with: ",")
        work = work.replacingOccurrences(of: "\n", with: ",").replacingOccurrences(of: "\r", with: ",")

        var kept: [String] = []
        var seen = Set<String>()
        for raw in work.split(separator: ",", omittingEmptySubsequences: true) {
            let tag = clean(String(raw))
            if tag.isEmpty { continue }
            if matches(dropped, tag) { removed.append(tag); continue }
            if seen.insert(tag.lowercased()).inserted { kept.append(tag) }
        }

        func tooLong(_ tags: ArraySlice<String>) -> Bool {
            let joined = tags.joined(separator: ", ")
            if let count = tokenCount?(joined) { return count > tokenLimit }
            return joined.count > tokenLimit * 4
        }
        // Binary search for the longest prefix of whole tags that fits: O(log n) token counts instead of one per dropped tag.
        var wasTrimmed = false
        if tooLong(kept[...]) {
            wasTrimmed = true
            var fits = 0, over = kept.count   // `fits` tags are known to fit (0 trivially), `over` tags are known not to
            while over - fits > 1 {
                let mid = (fits + over) / 2
                if tooLong(kept[..<mid]) { over = mid } else { fits = mid }
            }
            kept = Array(kept[..<fits])
        }
        return AdaptedPrompt(text: kept.joined(separator: ", "), removed: removed, wasTrimmed: wasTrimmed)
    }

    private static func clean(_ tag: String) -> String {
        var s = tag
        // Iteratively unwrap "(x:1.2)" / "(x)" from the inside out
        for _ in 0..<64 {
            let next = replace(weightedGroup, in: s, with: "$1")
            if next == s { break }
            s = next
        }
        s = s.filter { !"()[]{}".contains($0) }
        s = replace(trailingWeight, in: s, with: "")
        return s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func replace(_ re: NSRegularExpression, in s: String, with template: String) -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    private static func matches(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
}
