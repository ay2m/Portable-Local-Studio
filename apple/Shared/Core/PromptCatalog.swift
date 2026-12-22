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
    /// Lowercased, diacritic-folded copy of each entry's text (parallel to `entries`), computed once for fast search.
    private let folded: [String]
    /// Position of each id in `entries`, for lookups by prompt number (first occurrence wins).
    private let indexByID: [Int: Int]
    /// Category bitmask of each entry (parallel to `entries`), classified once at init so filtering stays a cheap bit test.
    private let categoryMasks: [UInt16]

    init(entries: [CatalogPrompt]) {
        self.entries = entries
        self.folded = entries.map { Self.fold($0.text) }
        self.categoryMasks = entries.map { PromptCategory.mask($0.text) }
        self.indexByID = Dictionary(entries.indices.map { (entries[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The entry with this prompt number, or nil.
    func entry(id: Int) -> CatalogPrompt? {
        indexByID[id].map { entries[$0] }
    }

    /// Entries for the given ids in the given order; unknown ids and (unless `includeMature`) mature entries are skipped.
    func entries(ids: [Int], includeMature: Bool) -> [CatalogPrompt] {
        ids.compactMap { entry(id: $0) }.filter { includeMature || !$0.isMature }
    }

    /// A query like "42" or "#42" names a prompt number.
    static func promptNumber(in query: String) -> Int? {
        var q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.hasPrefix("#") { q.removeFirst() }
        guard !q.isEmpty, q.allSatisfy(\.isASCII), q.allSatisfy(\.isNumber) else { return nil }
        return Int(q)
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    var count: Int { entries.count }

    private final class BundleToken {}

    // Terms that mark a prompt as mature. Matched case-insensitively. Instead of \b (which treats "_" as a word
    // character and would miss tags like "panties_aside") a term must not touch another letter or digit, so
    // "sextant", "Essex", "document", "analysis", "nudge" and "breastplate" stay clean while "nude_girl" flags.
    // `\w*`-style stems are written as explicit `[a-z]*` tails only where every inflection is explicit.
    static let matureTerms = [
        "sex", "sexy", "sexier", "sexiest", "sexual[a-z]*", "sexting", "nude", "nudes", "nudity", "nudist[a-z]*",
        "nipple[a-z]*", "breasts?", "porn[a-z]*", "nsfw[a-z]*", "erotic[a-z]*", "hentai", "bdsm", "uncensored",
        "vagin[a-z]*", "labia", "anus", "pubic", "areola[a-z]*", "spread[ _]legs", "lingerie", "panties", "cleavage",
        "cum(?:s|ming|shot[a-z]*)?", "penis[a-z]*", "boobs?", "tits", "cock", "dick", "orgasm[a-z]*", "breastless", "fellatio", "blowjob", "handjob", "masturbat[a-z]*", "ejaculat[a-z]*", "bondage", "pussy[a-z]*", "topless", "naked", "rating_explicit", "rating_questionable",
        "ass(?:es)?", "butt(?:s|ocks)?", "booty", "thong[a-z]*", "slut[a-z]*", "upskirt[a-z]*", "underboob[a-z]*", "sideboob[a-z]*",
        "camel[ _-]?toe", "vulva", "clitoris", "semen", "doggy[ _-]?style", "penetrat[a-z]*", "fuck[a-z]*", "crotch", "see[ _-]?through",
        "stripper[a-z]*", "lewd", "ahegao", "explicit",
    ]
    private static let matureRegex = try! NSRegularExpression(
        pattern: "(?<![A-Za-z0-9])(?:" + matureTerms.joined(separator: "|") + ")(?![A-Za-z0-9])",
        options: [.caseInsensitive])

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
    /// A prompt number ("42" or "#42") puts that prompt first, followed by any text matches.
    func search(_ query: String, includeMature: Bool, limit: Int) -> [CatalogPrompt] {
        search(query, includeMature: includeMature, category: nil, limit: limit)
    }

    /// As `search(_:includeMature:limit:)`, additionally keeping only prompts in `category` (nil = all). The mature check comes first,
    /// so a category never reveals mature prompts while they are hidden.
    func search(_ query: String, includeMature: Bool, category: PromptCategory?, limit: Int) -> [CatalogPrompt] {
        guard limit > 0 else { return [] }
        var result: [CatalogPrompt] = []
        var pinnedID: Int?
        if let number = Self.promptNumber(in: query), let hit = entry(id: number), includeMature || !hit.isMature,
           category.map({ c in indexByID[hit.id].map { c.isIn(mask: categoryMasks[$0]) } ?? false }) ?? true {
            result.append(hit)
            pinnedID = hit.id
            if result.count == limit { return result }
        }
        let needle = Self.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        for i in entries.indices {
            let entry = entries[i]
            guard includeMature || !entry.isMature, entry.id != pinnedID else { continue }
            if let category, !category.isIn(mask: categoryMasks[i]) { continue }
            if needle.isEmpty || folded[i].contains(needle) {
                result.append(entry)
                if result.count == limit { break }
            }
        }
        return result
    }

    /// As `random(includeMature:)`, restricted to `category` (nil = any); nil when nothing qualifies.
    func random(includeMature: Bool, category: PromptCategory?) -> CatalogPrompt? {
        guard let category else { return random(includeMature: includeMature) }
        var pool: [CatalogPrompt] = []
        for i in entries.indices where (includeMature || !entries[i].isMature) && category.isIn(mask: categoryMasks[i]) {
            pool.append(entries[i])
        }
        return pool.randomElement()
    }

    /// A random entry, honouring the mature toggle; nil when nothing qualifies.
    func random(includeMature: Bool) -> CatalogPrompt? {
        if includeMature { return entries.randomElement() }
        // Only ~3% of the bundled prompts are safe (measured), so a few cheap random tries rarely hit and the filtered scan is the usual path; it also guarantees termination.
        for _ in 0..<50 {
            if let e = entries.randomElement(), !e.isMature { return e }
        }
        return entries.filter { !$0.isMature }.randomElement()
    }
}
