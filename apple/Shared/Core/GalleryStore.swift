import Foundation
import CoreGraphics
import ImageIO
import Observation
import UniformTypeIdentifiers

/// What was used to make an image, read from its JSON sidecar (written by this app or the web studio)
struct ImageMetadata: Hashable {
    var prompt: String?
    var negativePrompt: String?
    var seed: UInt32?
    var steps: Int?
    var guidance: Double?
    var width: Int?
    var height: Int?
    var sampler: String?
    var model: String?
    var mode: String?
    var strength: Double?
    var duration: Double?
    var styleID: String?
    var userPrompt: String?
    var source: String?
    var controlNet: String?
    /// The last tool applied (upscale, removeBackground…), for pictures made with Enhance
    var edit: String?

    var isImageToImage: Bool { mode == "img2img" }

    init(json: [String: Any]) {
        func double(_ key: String) -> Double? {
            if let number = json[key] as? NSNumber { return number.doubleValue }
            if let text = json[key] as? String { return Double(text) }
            return nil
        }
        prompt = json["prompt"] as? String
        negativePrompt = json["negativePrompt"] as? String
        seed = double("seed").flatMap { $0 >= 0 && $0 <= Double(UInt32.max) ? UInt32($0) : nil }
        steps = double("steps").map { Int($0) }
        guidance = double("cfgScale")
        width = double("width").map { Int($0) }
        height = double("height").map { Int($0) }
        sampler = json["sampler"] as? String
        model = json["model"] as? String
        mode = json["mode"] as? String
        strength = double("denoisingStrength")
        duration = double("duration_sec")
        styleID = json["style"] as? String
        userPrompt = json["userPrompt"] as? String
        source = json["source"] as? String
        controlNet = json["controlnet"] as? String
        edit = json["edit"] as? String
    }

    static func read(forImageAt url: URL) -> ImageMetadata? {
        let jsonURL = url.deletingPathExtension().appendingPathExtension("json")
        guard let data = try? Data(contentsOf: jsonURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // No sidecar (the picture was copied in, or made by another tool): use what's inside the PNG
            return ImageParameters.metadata(at: url)
        }
        return ImageMetadata(json: json)
    }
}

/// Saves generated images as PNG plus a JSON sidecar. On the Mac it writes into the studio's app/outputs
/// in the studio's own format, so native images also show up in the web studio's gallery.
@MainActor
@Observable
final class GalleryStore {
    struct Item: Identifiable, Hashable {
        let url: URL
        let date: Date
        let sizeBytes: Int64
        var metadata: ImageMetadata?
        var id: URL { url }
        var fileName: String { url.lastPathComponent }

        /// nil when no details were saved with the picture
        var kind: Kind? {
            guard let metadata else { return nil }
            if metadata.edit != nil { return .enhanced }
            return metadata.isImageToImage ? .imageToImage : .textToImage
        }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case newest, oldest
        var id: String { rawValue }
    }

    /// How a picture was made, for the gallery's filter
    enum Kind: String, CaseIterable, Identifiable {
        case textToImage, imageToImage, enhanced
        var id: String { rawValue }
    }

    /// What the gallery is narrowed to, on top of the search text and favorites. Each nil means "any".
    struct Filter: Equatable {
        var kind: Kind?
        /// The model's folder name, as saved with the picture
        var model: String?
        var styleID: String?

        var isActive: Bool { kind != nil || model != nil || styleID != nil }

        func matches(_ item: Item) -> Bool {
            if let kind, item.kind != kind { return false }
            if let model, item.metadata?.model != model { return false }
            if let styleID, item.metadata?.styleID != styleID { return false }
            return true
        }
    }

    private(set) var items: [Item] = []
    private(set) var directory: URL
    private(set) var favorites: Set<String>
    private(set) var isLoading = false

    @ObservationIgnored private var reloadGeneration = 0

    init(directory: URL? = nil) {
        self.directory = directory ?? GalleryStore.defaultDirectory
        favorites = Set(UserDefaults.standard.stringArray(forKey: SettingsKey.favorites) ?? [])
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        reload()
    }

    static var defaultDirectory: URL {
        let fm = FileManager.default
        #if os(iOS)
        return fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Generated", isDirectory: true)
        #else
        let pictures = fm.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        return LegacyFolders.migrated(
            from: pictures.appendingPathComponent("Local Studio", isDirectory: true),
            to: pictures.appendingPathComponent(Brand.name, isDirectory: true)
        )
        #endif
    }

    func use(directory: URL) {
        guard directory != self.directory else { return }
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        reload()
    }

    /// Re-reads the folder off the main thread (sidecars are parsed so the gallery can be searched)
    func reload() {
        reloadGeneration += 1
        let generation = reloadGeneration
        let directory = directory
        isLoading = true
        Task {
            let scanned = await Task.detached(priority: .userInitiated) { GalleryStore.scan(directory) }.value
            guard generation == self.reloadGeneration else { return }
            self.items = scanned
            self.isLoading = false
        }
    }

    nonisolated private static func scan(_ directory: URL) -> [Item] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return files
            .filter { $0.pathExtension.lowercased() == "png" }
            .map { url in
                let values = try? url.resourceValues(forKeys: Set(keys))
                return Item(
                    url: url,
                    date: values?.contentModificationDate ?? .distantPast,
                    sizeBytes: Int64(values?.fileSize ?? 0),
                    metadata: ImageMetadata.read(forImageAt: url)
                )
            }
            .sorted { $0.date > $1.date }
    }

    // MARK: Browsing

    func filtered(search: String, favoritesOnly: Bool, sort: Sort, filter: Filter = Filter()) -> [Item] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = items
        if favoritesOnly { result = result.filter { favorites.contains($0.fileName) } }
        if filter.isActive { result = result.filter { filter.matches($0) } }
        if !query.isEmpty {
            result = result.filter { item in
                let haystack = [item.metadata?.prompt, item.metadata?.model, item.metadata?.seed.map(String.init), item.fileName]
                return haystack.contains { $0?.localizedCaseInsensitiveContains(query) == true }
            }
        }
        if sort == .oldest { result.reverse() }
        return result
    }

    var totalSize: Int64 { items.reduce(0) { $0 + $1.sizeBytes } }

    /// The models and styles the saved pictures were made with, for the filter menu
    var modelsInUse: [String] { Self.models(in: items) }
    var stylesInUse: [String] { Self.styles(in: items) }

    /// Folder names, sorted the way people read them
    static func models(in items: [Item]) -> [String] {
        Set(items.compactMap { $0.metadata?.model }.filter { !$0.isEmpty })
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Style ids, in the same order as the style chips on the Create screen
    static func styles(in items: [Item]) -> [String] {
        let used = Set(items.compactMap { $0.metadata?.styleID })
        return PromptStyle.all.map(\.id).filter { $0 != PromptStyle.none.id && used.contains($0) }
    }

    func item(for url: URL) -> Item? { items.first { $0.url == url } }

    // MARK: Favorites

    func isFavorite(_ item: Item) -> Bool { favorites.contains(item.fileName) }

    func toggleFavorite(_ item: Item) {
        if favorites.contains(item.fileName) { favorites.remove(item.fileName) } else { favorites.insert(item.fileName) }
        UserDefaults.standard.set(Array(favorites), forKey: SettingsKey.favorites)
    }

    // MARK: Saving

    @discardableResult
    func save(_ generated: GeneratedImage) throws -> URL {
        let now = Date()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let createdAt = iso.string(from: now)
        // Same naming as the studio: output-2026-12-17T15-14-21-744Z-441935.png
        let stamp = createdAt.replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: ".", with: "-")
        var base = "output-\(stamp)-\(generated.seed % 1_000_000)"
        var counter = 2
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(base + ".png").path) {
            base = "output-\(stamp)-\(generated.seed % 1_000_000)-\(counter)"
            counter += 1
        }
        let pngURL = directory.appendingPathComponent(base + ".png")
        let jsonURL = directory.appendingPathComponent(base + ".json")
        let request = generated.request

        guard let destination = CGImageDestinationCreateWithURL(pngURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        // The parameters also go inside the PNG, in the format other Stable Diffusion tools read
        let properties: [CFString: Any] = [
            kCGImagePropertyPNGDictionary: [
                kCGImagePropertyPNGDescription: Self.parametersText(for: generated),
                kCGImagePropertyPNGSoftware: Brand.name,
            ] as [CFString: Any],
        ]
        CGImageDestinationAddImage(destination, generated.image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }

        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")
        timeFormatter.dateFormat = "h:mm:ss a"
        var metadata: [String: Any] = [
            "prompt": request.prompt,
            "negativePrompt": request.negativePrompt,
            "seed": Int(generated.seed),
            "steps": request.steps,
            "cfgScale": Double(request.guidance),
            "width": generated.image.width,
            "height": generated.image.height,
            "sampler": request.sampler.metadataName,
            "model": generated.modelName,
            "mode": request.isImageToImage ? "img2img" : "txt2img",
            "denoisingStrength": request.isImageToImage ? Double(request.strength) as Any : NSNull(),
            "duration_sec": (generated.duration * 10).rounded() / 10,
            "timestamp": timeFormatter.string(from: now),
            "createdAt": createdAt,
            "image": pngURL.lastPathComponent,
            "metadata": jsonURL.lastPathComponent,
            "source": "native-app",
            "rng": request.rng.rawValue,
        ]
        if let style = request.styleID, style != PromptStyle.none.id { metadata["style"] = style }
        if let controlNet = request.controlNetName { metadata["controlnet"] = controlNet }
        if request.refinerStart < 1 { metadata["refinerStart"] = Double(request.refinerStart) }
        if let userPrompt = request.userPrompt, userPrompt != request.prompt { metadata["userPrompt"] = userPrompt }
        let data = try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: jsonURL)

        // Show it at once; the full rescan catches anything else that changed
        let item = Item(url: pngURL, date: now, sizeBytes: Int64((try? pngURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0), metadata: ImageMetadata(json: metadata))
        items.insert(item, at: 0)
        return pngURL
    }

    /// Saves a picture made from another one by a tool (upscale, background removal…). The details of
    /// the original are kept, with the tool's name added under "edit". PNG keeps transparency.
    @discardableResult
    func saveEdited(_ image: CGImage, from original: URL?, edit: String) throws -> URL {
        let now = Date()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let createdAt = iso.string(from: now)
        let stamp = createdAt.replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: ".", with: "-")
        var base = "output-\(stamp)-\(edit)"
        var counter = 2
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(base + ".png").path) {
            base = "output-\(stamp)-\(edit)-\(counter)"
            counter += 1
        }
        let pngURL = directory.appendingPathComponent(base + ".png")
        let jsonURL = directory.appendingPathComponent(base + ".json")

        guard let destination = CGImageDestinationCreateWithURL(pngURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGSoftware: Brand.name]] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }

        var metadata: [String: Any] = [:]
        if let original,
           let data = try? Data(contentsOf: original.deletingPathExtension().appendingPathExtension("json")),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            metadata = json
        }
        let edits = (metadata["edits"] as? [String] ?? []) + [edit]
        metadata["edits"] = edits
        metadata["edit"] = edit
        metadata["width"] = image.width
        metadata["height"] = image.height
        metadata["createdAt"] = createdAt
        metadata["image"] = pngURL.lastPathComponent
        metadata["metadata"] = jsonURL.lastPathComponent
        metadata["source"] = "native-app"
        let data = try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: jsonURL)

        let item = Item(url: pngURL, date: now, sizeBytes: Int64((try? pngURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0), metadata: ImageMetadata(json: metadata))
        items.insert(item, at: 0)
        return pngURL
    }

    /// "prompt\nNegative prompt: …\nSteps: 20, Sampler: …" (the AUTOMATIC1111 parameters format)
    static func parametersText(for generated: GeneratedImage) -> String {
        let request = generated.request
        var lines = [request.prompt]
        if !request.negativePrompt.isEmpty { lines.append("Negative prompt: \(request.negativePrompt)") }
        var settings = [
            "Steps: \(request.steps)",
            "Sampler: \(request.sampler.displayName)",
            "CFG scale: \(request.guidance)",
            "Seed: \(generated.seed)",
            "Size: \(generated.image.width)x\(generated.image.height)",
            "Model: \(generated.modelName)",
        ]
        if request.isImageToImage { settings.append("Denoising strength: \(request.strength)") }
        if let controlNet = request.controlNetName { settings.append("ControlNet: \(controlNet)") }
        lines.append(settings.joined(separator: ", "))
        return lines.joined(separator: "\n")
    }

    // MARK: Deleting

    func delete(_ item: Item) {
        delete([item])
    }

    func delete(_ toDelete: [Item]) {
        let fm = FileManager.default
        for item in toDelete {
            try? fm.removeItem(at: item.url)
            try? fm.removeItem(at: item.url.deletingPathExtension().appendingPathExtension("json"))
            favorites.remove(item.fileName)
            ThumbnailCache.shared.remove(item.url)
        }
        let removed = Set(toDelete.map(\.url))
        items.removeAll { removed.contains($0.url) }
        UserDefaults.standard.set(Array(favorites), forKey: SettingsKey.favorites)
    }

    // MARK: Decoding

    /// Small decoded preview for grids (decoding full images for every cell is slow)
    nonisolated static func thumbnail(for url: URL, maxPixel: Int = 400) -> CGImage? {
        if let cached = ThumbnailCache.shared.image(for: url, maxPixel: maxPixel) { return cached }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        if let image { ThumbnailCache.shared.insert(image, for: url, maxPixel: maxPixel) }
        return image
    }

    nonisolated static func fullImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

/// Keeps decoded thumbnails in memory so scrolling the gallery doesn't decode the same file twice
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 400
        return cache
    }()

    private func key(_ url: URL, _ maxPixel: Int) -> NSString { "\(url.path)#\(maxPixel)" as NSString }

    func image(for url: URL, maxPixel: Int) -> CGImage? { cache.object(forKey: key(url, maxPixel)) }

    func insert(_ image: CGImage, for url: URL, maxPixel: Int) { cache.setObject(image, forKey: key(url, maxPixel)) }

    func remove(_ url: URL) {
        for size in [200, 400, 800] { cache.removeObject(forKey: key(url, size)) }
    }
}
