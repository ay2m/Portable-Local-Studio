import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// The App Group folder where the app leaves its latest picture for the widgets to show
enum WidgetSharedStore {
    static let appGroup = "group.com.portableaistudio.localstudio"
    static let latestKind = "LatestCreationWidget"
    static let dailyKind = "DailyIdeaWidget"

    struct Latest: Codable {
        var prompt: String
        var date: Date
        var styleID: String?
    }

    private static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("Latest", isDirectory: true)
    }

    static var latestImageURL: URL? { folder?.appendingPathComponent("latest.jpg") }
    private static var latestInfoURL: URL? { folder?.appendingPathComponent("latest.json") }

    /// Saves a small JPEG (widgets have a tight memory limit) and the description
    static func saveLatest(image: CGImage, prompt: String, styleID: String?) {
        guard let folder, let imageURL = latestImageURL, let infoURL = latestInfoURL else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let small = downscaled(image, maxPixel: 600),
              let destination = CGImageDestinationCreateWithURL(imageURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, small, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return }
        let info = Latest(prompt: prompt, date: Date(), styleID: styleID)
        if let data = try? JSONEncoder().encode(info) { try? data.write(to: infoURL, options: .atomic) }
    }

    static func loadLatest() -> (info: Latest, image: CGImage)? {
        guard let imageURL = latestImageURL, let infoURL = latestInfoURL,
              let data = try? Data(contentsOf: infoURL),
              let info = try? JSONDecoder().decode(Latest.self, from: data),
              let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return (info, image)
    }

    private static func downscaled(_ image: CGImage, maxPixel: Int) -> CGImage? {
        let scale = min(1, Double(maxPixel) / Double(max(image.width, image.height)))
        let width = Int(Double(image.width) * scale), height = Int(Double(image.height) * scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}

/// underss:// links the widgets open
enum DeepLink: String {
    case create, gallery, daily

    var url: URL { URL(string: "underss://\(rawValue)") ?? URL(fileURLWithPath: "/") }

    init?(url: URL) {
        guard url.scheme == "underss", let host = url.host, let link = DeepLink(rawValue: host) else { return nil }
        self = link
    }
}

/// Today's idea, shared with the widget so both show the same one
enum DailyIdeas {
    static let all = [
        "a tiny dragon sleeping in a teacup, morning light, macro photo",
        "a camel caravan crossing glowing dunes under a giant moon, cinematic",
        "a cozy cabin in a snowy forest at night, warm windows, aurora sky",
        "a floating market at sunrise, boats full of fruit and flowers, vibrant",
        "a cat astronaut looking at Earth from the moon, detailed illustration",
        "an ancient library with spiral staircases and floating books, magical light",
        "a futuristic Jeddah corniche at night, flying cars, neon reflections",
        "a hummingbird made of stained glass, sunlight shining through",
        "a lighthouse on a cliff during a storm, huge waves, dramatic sky",
        "a robot barista making Arabic coffee in a modern café, soft light",
        "a giant whale swimming through clouds above a city, dreamy",
        "a desert oasis with palm trees and a turquoise pool, golden hour",
        "a steampunk owl with brass gears and glowing eyes, studio portrait",
        "a cherry blossom street in Kyoto after rain, reflections, film photo",
        "a crystal cave lit by glowing mushrooms, fantasy concept art",
        "a vintage train crossing a stone bridge in the mountains, autumn",
        "a hot air balloon festival over AlUla rocks at dawn, epic landscape",
        "a fox reading a book under a lantern in a forest, storybook art",
        "a minimalist living room with a big window to the sea, interior photo",
        "an underwater city with coral towers and jellyfish lights",
        "a samurai standing in a field of red flowers, wind, cinematic",
        "a bowl of colorful ramen with steam, top-down food photography",
        "a snow leopard on a Himalayan ridge, sharp focus, wildlife photo",
        "a retro-futuristic diner on Mars, neon signs, 1950s style",
        "a mosaic courtyard with a fountain and lemon trees, warm afternoon",
        "a paper origami city with tiny people, soft light, tilt-shift",
        "a knight made of autumn leaves walking through a forest",
        "a glass greenhouse full of exotic plants, misty morning",
        "a falcon flying over the Edge of the World cliffs, wide angle",
        "a cozy bookstore café on a rainy evening, warm lights, people reading",
    ]

    static func idea(for date: Date = Date()) -> String {
        let day = Calendar.current.ordinality(of: .day, in: .era, for: date) ?? 0
        return all[day % all.count]
    }
}
