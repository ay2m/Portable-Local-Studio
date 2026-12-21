import Foundation

/// One entry of the bundled offline prompt library.
struct CatalogPrompt: Identifiable, Hashable {
    let id: Int
    let text: String
    let isMature: Bool
}

/// The offline prompt library (Civitai prompts bundled as `prompts.jsonl`). Pure value type; no I/O except `bundled()`.
struct PromptCatalog {
    private let entries: [CatalogPrompt]

    init(entries: [CatalogPrompt]) { self.entries = entries }

    var count: Int { entries.count }

    private final class BundleToken {}

    // Terms that mark a prompt as mature. Matched case-insensitively on word boundaries, so "document" never matches "cum".
    private static let matureTerms = [
        "rating_explicit", "nsfw", "nipples", "pussy", "topless", "nude", "naked", "cum", "penis", "sex",
    ]
    private static let matureRegex = try! NSRegularExpression(
        pattern: "\\b(?:" + matureTerms.joined(separator: "|") + ")\\b", options: [.caseInsensitive])

    static func isMature(_ text: String) -> Bool {
        matureRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Parses `{"id":N,"prompt":"..."}` lines. Blank, malformed or empty-prompt lines are skipped; ids are taken from the file.
    static func parse(jsonl: String) -> [CatalogPrompt] {
        struct Row: Decodable { let id: Int; let prompt: String }
        let decoder = JSONDecoder()
        var result: [CatalogPrompt] = []
        jsonl.enumerateLines { line, _ in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty,
                  let row = try? decoder.decode(Row.self, from: Data(trimmed.utf8)) else { return }
            let text = row.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            result.append(CatalogPrompt(id: row.id, text: text, isMature: isMature(text)))
        }
        return result
    }

    /// Loads the bundled library; an empty catalog if the resource is missing.
    static func bundled() -> PromptCatalog {
        for bundle in [Bundle.main, Bundle(for: BundleToken.self)] {
            if let url = bundle.url(forResource: "prompts", withExtension: "jsonl"),
               let text = try? String(contentsOf: url, encoding: .utf8) {
                return PromptCatalog(entries: parse(jsonl: text))
            }
        }
        return PromptCatalog(entries: [])
    }

    /// Case-insensitive substring search; mature entries are hidden unless `includeMature`. An empty query lists the first entries.
    func search(_ query: String, includeMature: Bool, limit: Int) -> [CatalogPrompt] {
        guard limit > 0 else { return [] }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var result: [CatalogPrompt] = []
        for entry in entries where includeMature || !entry.isMature {
            if needle.isEmpty || entry.text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
                result.append(entry)
                if result.count == limit { break }
            }
        }
        return result
    }

    /// A random entry, honouring the mature toggle; nil when nothing qualifies.
    func random(includeMature: Bool) -> CatalogPrompt? {
        if includeMature { return entries.randomElement() }
        // Rejection sampling is fast (~60% are safe); fall back to a scan so it can never loop forever.
        for _ in 0..<50 {
            if let e = entries.randomElement(), !e.isMature { return e }
        }
        return entries.filter { !$0.isMature }.randomElement()
    }
}
