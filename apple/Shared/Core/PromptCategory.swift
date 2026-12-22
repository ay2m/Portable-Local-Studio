import Foundation
import SwiftUI

/// Browsing categories for the offline prompt library. A prompt can belong to several (or none); membership is decided
/// by English keywords, matched case-insensitively and never inside a longer word ("catalog" is not "cat").
enum PromptCategory: String, CaseIterable, Identifiable {
    case portrait, landscape, anime, fantasy, scifi, architecture, animals, food

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .portrait: return "person.crop.square"
        case .landscape: return "mountain.2"
        case .anime: return "sparkles.tv"
        case .fantasy: return "wand.and.stars"
        case .scifi: return "airplane"
        case .architecture: return "building.columns"
        case .animals: return "pawprint"
        case .food: return "fork.knife"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .portrait: return "Portrait"
        case .landscape: return "Landscape"
        case .anime: return "Anime"
        case .fantasy: return "Fantasy"
        case .scifi: return "Sci-fi"
        case .architecture: return "Architecture"
        case .animals: return "Animals"
        case .food: return "Food"
        }
    }

    /// Keywords per category, lowercase, one or two words. Matching is on whole tokens (runs of ASCII letters/digits, so "_" and "-"
    /// separate words): "cats" matches, "catalog" does not. Inflections are listed explicitly rather than matched by stems.
    private var keywords: [String] {
        switch self {
        case .portrait:
            return ["portrait", "portraits", "headshot", "headshots", "selfie", "selfies", "closeup", "closeups", "close up",
                    "close ups", "face", "faces", "mugshot", "bust"]
        case .landscape:
            return ["landscape", "landscapes", "mountain", "mountains", "valley", "valleys", "lake", "lakes", "river", "rivers",
                    "waterfall", "waterfalls", "meadow", "meadows", "hill", "hills", "canyon", "desert", "sunrise", "sunset",
                    "seascape", "beach", "coast", "coastline", "glacier", "fjord", "horizon", "countryside", "scenery", "nature",
                    "forest", "forests", "field", "fields", "ocean"]
        case .anime:
            return ["anime", "manga", "chibi", "waifu", "kawaii", "cel shaded", "cel shading", "celshaded", "celshading", "ghibli",
                    "1girl", "1girls", "1boy", "1boys", "2girls", "visual novel", "danbooru", "booru"]
        case .fantasy:
            return ["fantasy", "dragon", "dragons", "wizard", "wizards", "witch", "witches", "elf", "elves", "elven", "dwarf",
                    "dwarves", "orc", "orcs", "goblin", "goblins", "fairy", "fairies", "unicorn", "unicorns", "magic", "magical",
                    "mage", "mages", "sorcerer", "sorceress", "sorcery", "knight", "knights", "castle", "castles", "medieval",
                    "mythical", "mythology", "enchanted", "demon", "demons", "angel", "angels", "phoenix", "griffin"]
        case .scifi:
            return ["scifi", "sci fi", "science fiction", "cyberpunk", "futuristic", "spaceship", "spaceships", "starship",
                    "starships", "space station", "robot", "robots", "android", "androids", "cyborg", "cyborgs", "mech", "mechs",
                    "alien", "aliens", "neon", "dystopia", "dystopian", "steampunk", "galaxy", "planet", "planets", "astronaut",
                    "astronauts", "hologram", "holographic", "laser", "synthwave", "spacecraft", "futurism"]
        case .architecture:
            return ["architecture", "architectural", "building", "buildings", "cathedral", "cathedrals", "skyscraper", "skyscrapers",
                    "interior", "interiors", "exterior", "exteriors", "facade", "mansion", "temple", "palace", "bridge", "tower",
                    "church", "mosque", "villa", "cityscape", "arch", "arches", "archway", "column", "columns", "staircase",
                    "living room", "bedroom", "kitchen"]
        case .animals:
            return ["animal", "animals", "cat", "cats", "kitten", "kittens", "dog", "dogs", "puppy", "puppies", "fox", "foxes",
                    "wolf", "wolves", "bird", "birds", "horse", "horses", "lion", "lions", "tiger", "tigers", "bear", "bears",
                    "rabbit", "rabbits", "bunny", "owl", "owls", "deer", "butterfly", "butterflies", "fish", "elephant", "elephants",
                    "wildlife", "monkey", "monkeys", "panda", "eagle", "hawk", "parrot", "squirrel", "snake", "turtle", "dolphin",
                    "whale", "cow", "sheep", "pig", "duck", "frog", "penguin", "hamster", "pet", "pets"]
        case .food:
            return ["food", "pasta", "pizza", "burger", "burgers", "sushi", "cake", "cakes", "dessert", "fruit", "fruits",
                    "vegetable", "vegetables", "meal", "dish", "plate of", "breakfast", "lunch", "dinner", "coffee", "tea", "bread",
                    "cheese", "chocolate", "ice cream", "cookie", "cookies", "soup", "salad", "steak", "sandwich", "noodle",
                    "noodles", "cupcake", "cupcakes", "pastry", "pastries", "cuisine", "delicious", "recipe", "drink", "drinks",
                    "cocktail", "cocktails", "beverage", "bakery"]
        }
    }

    /// Position of each category in `allCases`, for bitmasks.
    private var bit: UInt8 { 1 << UInt8(Self.allCases.firstIndex(of: self)!) }

    /// Keyword (one word, or two joined by a space) to the categories that use it, built once.
    private static let keywordMasks: [String: UInt8] = {
        var table: [String: UInt8] = [:]
        for category in allCases {
            for word in category.keywords { table[word, default: 0] |= category.bit }
        }
        return table
    }()

    /// Compact set of categories, used by `PromptCatalog` to classify every prompt once. Tokenises the text once and looks each
    /// word and each adjacent pair up in a table, so it stays fast over the whole ~10k-prompt library.
    static func mask(_ text: String) -> UInt8 {
        let table = keywordMasks
        var mask: UInt8 = 0
        var previous = ""
        var current: [UInt8] = []
        func flush() {
            guard !current.isEmpty else { previous = ""; return }
            let word = String(decoding: current, as: UTF8.self)
            mask |= table[word] ?? 0
            if !previous.isEmpty { mask |= table[previous + " " + word] ?? 0 }
            previous = word
            current.removeAll(keepingCapacity: true)
        }
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                current.append(byte)
            case UInt8(ascii: "A")...UInt8(ascii: "Z"):
                current.append(byte | 0x20)
            case UInt8(ascii: "-"), UInt8(ascii: " "):
                // A hyphen or space between words keeps the pair adjacent ("close-up"); anything else breaks the pair.
                let had = !current.isEmpty
                flush()
                if !had { previous = "" }
            default:
                flush()
                previous = ""
            }
        }
        flush()
        return mask
    }

    func isIn(mask: UInt8) -> Bool { mask & bit != 0 }

    /// The categories a prompt text belongs to; empty when none match.
    static func classify(_ text: String) -> Set<PromptCategory> {
        let m = mask(text)
        return Set(allCases.filter { $0.isIn(mask: m) })
    }
}
