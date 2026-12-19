import SwiftUI
import Observation

/// A look applied on top of the description: words added before and after it, plus things to avoid
struct PromptStyle: Identifiable, Hashable {
    let id: String
    let title: LocalizedStringKey
    let symbol: String
    let prefix: String
    let suffix: String
    let negative: String

    static func == (lhs: PromptStyle, rhs: PromptStyle) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// The description with this style's words around it
    func apply(to prompt: String) -> String {
        [prefix, prompt, suffix].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    static let none = PromptStyle(id: "none", title: "No style", symbol: "circle.slash", prefix: "", suffix: "", negative: "")

    // Stable Diffusion 1.5 only understands English, so styles add English words
    static let all: [PromptStyle] = [
        .none,
        PromptStyle(id: "photo", title: "Photo", symbol: "camera",
                    prefix: "professional photo", suffix: "85mm, sharp focus, natural light, highly detailed",
                    negative: "drawing, painting, cartoon"),
        PromptStyle(id: "cinematic", title: "Cinematic", symbol: "film",
                    prefix: "cinematic film still", suffix: "dramatic lighting, shallow depth of field, film grain, color graded",
                    negative: "flat lighting, cartoon"),
        PromptStyle(id: "portrait", title: "Portrait", symbol: "person.crop.square",
                    prefix: "close-up portrait", suffix: "soft studio light, detailed skin, bokeh background",
                    negative: "deformed face, extra fingers"),
        PromptStyle(id: "anime", title: "Anime", symbol: "sparkles.tv",
                    prefix: "anime illustration", suffix: "vibrant colors, clean line art, studio quality",
                    negative: "photo, realistic"),
        PromptStyle(id: "oil", title: "Oil painting", symbol: "paintbrush.pointed",
                    prefix: "oil painting", suffix: "visible brush strokes, rich colors, canvas texture, masterpiece",
                    negative: "photo, 3d render"),
        PromptStyle(id: "watercolor", title: "Watercolor", symbol: "drop",
                    prefix: "watercolor painting", suffix: "soft washes, paper texture, delicate",
                    negative: "photo, harsh lines"),
        PromptStyle(id: "render", title: "3D render", symbol: "cube",
                    prefix: "3d render", suffix: "octane render, soft global illumination, high detail",
                    negative: "flat, sketch"),
        PromptStyle(id: "fantasy", title: "Fantasy art", symbol: "moon.stars",
                    prefix: "epic fantasy concept art", suffix: "magical atmosphere, intricate details, trending on artstation",
                    negative: "photo, plain"),
        PromptStyle(id: "pixel", title: "Pixel art", symbol: "square.grid.3x3",
                    prefix: "pixel art", suffix: "16-bit, crisp pixels, limited palette",
                    negative: "blurry, smooth gradients"),
        PromptStyle(id: "line", title: "Line art", symbol: "pencil.and.scribble",
                    prefix: "black and white line art", suffix: "ink drawing, clean outlines, high contrast",
                    negative: "color, photo"),
        PromptStyle(id: "isometric", title: "Isometric", symbol: "square.stack.3d.up",
                    prefix: "isometric miniature diorama", suffix: "tilt-shift, cute, detailed, soft light",
                    negative: "flat, distorted perspective"),
        // Trending looks
        PromptStyle(id: "clay", title: "Clay", symbol: "hand.raised",
                    prefix: "cute claymation figure", suffix: "handmade plasticine texture, soft studio light, stop-motion look",
                    negative: "photo, realistic skin"),
        PromptStyle(id: "sticker", title: "Sticker", symbol: "seal",
                    prefix: "die-cut sticker illustration", suffix: "bold outline, white border, flat vibrant colors, plain background",
                    negative: "photo, busy background, shadows"),
        PromptStyle(id: "neon", title: "Neon", symbol: "bolt",
                    prefix: "neon cyberpunk scene", suffix: "glowing pink and teal lights, rain reflections, night, cinematic",
                    negative: "daylight, dull colors"),
        PromptStyle(id: "poster", title: "Retro poster", symbol: "rectangle.portrait",
                    prefix: "vintage travel poster", suffix: "screen print texture, bold shapes, limited warm palette, 1960s",
                    negative: "photo, text, watermark"),
        PromptStyle(id: "polaroid", title: "Polaroid", symbol: "camera.viewfinder",
                    prefix: "polaroid photo", suffix: "faded film colors, soft flash, light leaks, nostalgic, candid",
                    negative: "digital, oversharpened"),
        PromptStyle(id: "lowpoly", title: "Low poly", symbol: "triangle",
                    prefix: "low poly 3d art", suffix: "geometric facets, pastel gradient lighting, minimal",
                    negative: "photo, high detail texture"),
    ]

    static func with(id: String) -> PromptStyle { all.first { $0.id == id } ?? .none }
}

/// A ready-made description to start from
struct PromptPreset: Identifiable {
    let id = UUID()
    let title: LocalizedStringKey
    let symbol: String
    let prompt: String

    // Stable Diffusion 1.5 only understands English, so the presets fill in English prompts
    static let all: [PromptPreset] = [
        PromptPreset(title: "Falcon over Riyadh", symbol: "bird", prompt: "a peregrine falcon on a leather glove, Riyadh skyline at dusk, golden light, 85mm photo, sharp focus"),
        PromptPreset(title: "Old Diriyah", symbol: "building.columns", prompt: "historic mud-brick houses of At-Turaif Diriyah at golden hour, warm light, detailed architecture photo"),
        PromptPreset(title: "Arabic coffee & dates", symbol: "cup.and.saucer", prompt: "Arabic coffee dallah with small cups and fresh dates on a wooden tray, soft window light, food photography"),
        PromptPreset(title: "Desert camp at night", symbol: "tent", prompt: "bedouin desert camp under a starry milky way sky, campfire glow, red sand dunes, long exposure photo"),
        PromptPreset(title: "Portrait in a shemagh", symbol: "person", prompt: "portrait of a man wearing a red shemagh and white thobe, desert sunset, 85mm, realistic photo"),
        PromptPreset(title: "AlUla rocks", symbol: "mountain.2", prompt: "giant sandstone rock formations of AlUla at sunrise, hot air balloons in the sky, epic landscape photo"),
        PromptPreset(title: "Red Sea reef", symbol: "fish", prompt: "colorful coral reef in the Red Sea, clear turquoise water, tropical fish, underwater photography"),
        PromptPreset(title: "Future city", symbol: "building.2", prompt: "futuristic desert city with glass towers and palm gardens, sunset, ultra detailed concept art"),
        PromptPreset(title: "Arabian horse", symbol: "hare", prompt: "white Arabian horse galloping across golden sand dunes, flowing mane, dust in the air, action photo"),
        PromptPreset(title: "Lantern market", symbol: "lamp.desk", prompt: "old souq at night with glowing brass lanterns, spices and textiles, warm cinematic light"),
    ]
}

/// A description the person saved to reuse later
struct SavedPrompt: Identifiable, Codable, Hashable {
    var id = UUID()
    var prompt: String
    var negativePrompt: String
    var styleID: String
    var created = Date()
}

/// Recent and saved descriptions, kept on this device
@MainActor
@Observable
final class PromptLibrary {
    private(set) var history: [String] = []
    private(set) var saved: [SavedPrompt] = []

    private let historyLimit = 60
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        history = defaults.stringArray(forKey: SettingsKey.promptHistory) ?? []
        if let data = defaults.data(forKey: SettingsKey.savedPrompts),
           let decoded = try? JSONDecoder().decode([SavedPrompt].self, from: data) {
            saved = decoded
        }
    }

    /// Moves the description to the top of the history
    func remember(_ prompt: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        history.removeAll { $0 == trimmed }
        history.insert(trimmed, at: 0)
        if history.count > historyLimit { history.removeLast(history.count - historyLimit) }
        defaults.set(history, forKey: SettingsKey.promptHistory)
    }

    func clearHistory() {
        history = []
        defaults.removeObject(forKey: SettingsKey.promptHistory)
    }

    func isSaved(_ prompt: String) -> Bool {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return saved.contains { $0.prompt == trimmed }
    }

    func save(prompt: String, negativePrompt: String, styleID: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSaved(trimmed) else { return }
        saved.insert(SavedPrompt(prompt: trimmed, negativePrompt: negativePrompt, styleID: styleID), at: 0)
        persistSaved()
    }

    func unsave(prompt: String) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        saved.removeAll { $0.prompt == trimmed }
        persistSaved()
    }

    func delete(_ item: SavedPrompt) {
        saved.removeAll { $0.id == item.id }
        persistSaved()
    }

    private func persistSaved() {
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: SettingsKey.savedPrompts) }
    }

    // MARK: Surprise me

    private static let subjects = [
        "a lighthouse on a cliff", "an astronaut riding a camel", "a cozy reading nook", "a fox in a snowy forest",
        "a vintage car on a coastal road", "a floating island with waterfalls", "a samurai cat", "a robot gardener",
        "a crystal palace", "a street food stall in the rain", "a giant tortoise carrying a village", "a jellyfish city",
        "a steampunk airship", "an owl wearing glasses", "a mountain monastery", "a neon-lit alley",
    ]
    private static let settings = [
        "at golden hour", "under the northern lights", "in a misty morning", "during a thunderstorm",
        "at blue hour", "in spring blossoms", "on a starry night", "in warm candlelight",
    ]
    private static let finishes = [
        "highly detailed, 85mm photo", "cinematic lighting, film still", "watercolor illustration",
        "epic concept art", "soft pastel colors, dreamy", "dramatic lighting, ultra detailed",
    ]

    // MARK: Today's idea

    /// The same idea all day, a new one each day (the widget shows the same one)
    static var dailyIdea: String { DailyIdeas.idea() }

    /// A random English description to get ideas flowing
    static func surprisePrompt() -> String {
        [subjects, settings, finishes].compactMap { $0.randomElement() }.joined(separator: ", ")
    }
}
