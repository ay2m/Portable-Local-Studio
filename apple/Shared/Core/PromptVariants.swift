import Foundation

/// "a {red|blue|green} car" makes a different picture each time: every image in a batch takes one option
/// from each {…|…} group. Pure text, so it works the same for every model and can be tested without one.
///
/// Braces without a "|" (for example NovelAI's "{{masterpiece}}") are left exactly as written.
enum PromptVariants {
    /// More combinations than anyone will generate; also keeps the arithmetic far from overflowing
    static let countLimit = 100_000

    /// What "Add choices" puts in the description, to show the syntax
    static let example = "{red|blue}"

    /// How many different descriptions the text can turn into (1 when it offers no choices)
    static func combinationCount(_ text: String) -> Int {
        count(of: parse(text))
    }

    /// The description for combination number `combination`. Any integer works; it wraps around.
    /// Counting up changes the first group fastest, so a batch walks through its options in the order written.
    static func resolve(_ text: String, combination: Int) -> String {
        let pieces = parse(text)
        let total = count(of: pieces)
        guard total > 1 else { return text }
        var remaining = ((combination % total) + total) % total
        var result = ""
        for piece in pieces {
            switch piece {
            case .text(let literal):
                result += literal
            case .choice(let options):
                // A nested group makes its option worth several combinations
                let sizes = options.map(combinationCount)
                let size = min(sizes.reduce(0, +), countLimit)
                var digit = remaining % size
                remaining /= size
                for (option, optionSize) in zip(options, sizes) {
                    if digit < optionSize {
                        result += resolve(option, combination: digit)
                        break
                    }
                    digit -= optionSize
                }
            }
        }
        return tidy(result)
    }

    // MARK: Parsing

    private enum Piece {
        case text(String)
        /// Two or more options, already trimmed. An option may hold groups of its own.
        case choice([String])
    }

    private static func count(of pieces: [Piece]) -> Int {
        pieces.reduce(1) { total, piece in
            guard case .choice(let options) = piece else { return total }
            let size = min(options.map(combinationCount).reduce(0, +), countLimit)
            return min(total * size, countLimit)
        }
    }

    private static func parse(_ text: String) -> [Piece] {
        // Nearly every description has no choices at all; don't walk it character by character
        guard text.contains("|"), text.contains("{") else { return [.text(text)] }
        let characters = Array(text)
        let closing = bracePairs(in: characters)
        var pieces: [Piece] = []
        var literal = ""
        var index = 0
        while index < characters.count {
            if characters[index] == "{", let close = closing[index] {
                let options = splitOptions(characters[(index + 1)..<close])
                if options.count > 1 {
                    if !literal.isEmpty {
                        pieces.append(.text(literal))
                        literal = ""
                    }
                    pieces.append(.choice(options))
                    index = close + 1
                    continue
                }
            }
            literal.append(characters[index])
            index += 1
        }
        if !literal.isEmpty { pieces.append(.text(literal)) }
        return pieces
    }

    /// For every "{" that has a partner: where its "}" is
    private static func bracePairs(in characters: [Character]) -> [Int: Int] {
        var pairs: [Int: Int] = [:]
        var open: [Int] = []
        for (index, character) in characters.enumerated() {
            if character == "{" {
                open.append(index)
            } else if character == "}", let start = open.popLast() {
                pairs[start] = index
            }
        }
        return pairs
    }

    /// Splits on "|" outside nested braces and trims each option
    private static func splitOptions(_ content: ArraySlice<Character>) -> [String] {
        var options: [String] = []
        var current = ""
        var depth = 0
        for character in content {
            if character == "|", depth == 0 {
                options.append(current)
                current = ""
                continue
            }
            if character == "{" { depth += 1 }
            if character == "}" { depth -= 1 }
            current.append(character)
        }
        options.append(current)
        return options.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// An empty option ("a cat{|, wearing a hat}") can leave doubled spaces or commas behind
    private static func tidy(_ text: String) -> String {
        var result = text
        while result.contains("  ") { result = result.replacingOccurrences(of: "  ", with: " ") }
        result = result.replacingOccurrences(of: " ,", with: ",")
        while result.contains(",,") { result = result.replacingOccurrences(of: ",,", with: ",") }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
