import Foundation
import ZIPFoundation
import StableDiffusion
import Observation

/// A Core ML Stable Diffusion model: a folder holding TextEncoder/Unet/VAEDecoder .mlmodelc plus the
/// CLIP tokenizer files (vocab.json, merges.txt). The same folders the studio keeps in app/models.
struct StudioModel: Identifiable, Hashable {
    enum Source: String {
        case bundled   // shipped inside the app (iOS, via scripts/bundle-models.sh)
        case imported  // added by the user in this app
        case studio    // the studio's own app/models folder (Mac)
    }

    let url: URL
    let source: Source
    let sizeBytes: Int64
    /// What the folder contains, read once when the model is found
    let capabilities: ModelCapabilities

    init(url: URL, source: Source, sizeBytes: Int64) {
        self.url = url
        self.source = source
        self.sizeBytes = sizeBytes
        capabilities = ModelCapabilities(folder: url)
    }

    var id: URL { url }

    var name: String { Self.displayName(forFolder: url.lastPathComponent) }

    /// "cyberrealistic-6bit.coreml" -> "Cyberrealistic 6bit". Also names the models saved with gallery pictures.
    static func displayName(forFolder folder: String) -> String {
        var base = folder
        for suffix in [".coreml", ".mlmodelc"] where base.lowercased().hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
        }
        var words = base.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        // Apple's converted folders carry build details ("coreml … split einsum v2 compiled") that say
        // nothing to people; drop them (palettized is shown as a badge instead)
        for noise in ["split einsum v2", "split einsum", "original", "compiled", "palettized", "coreml"] {
            words = words.replacingOccurrences(of: noise, with: " ", options: .caseInsensitive)
        }
        // "v1 5" -> "v1.5"
        words = words.replacingOccurrences(of: #"\b(v\d+) (\d+)\b"#, with: "$1.$2", options: .regularExpression)
        words = words.split(separator: " ").joined(separator: " ")
        if words.isEmpty { words = base }
        if words.lowercased().hasPrefix("stable diffusion") {
            words = "Stable Diffusion" + words.dropFirst("stable diffusion".count)
        }
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    var sizeLabel: String { ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) }

    var canDelete: Bool { source == .imported }

    /// Image-to-image needs the model's VAE encoder next to its other Core ML files
    var supportsImageToImage: Bool { capabilities.hasEncoder }

    /// Big UNets are split in two so they fit on iPhone
    var isChunked: Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent("UnetChunk1.mlmodelc").path)
    }

    /// "6-bit" style quantization hints from the folder name, shown as a badge
    var quantizationLabel: String? {
        let lower = url.lastPathComponent.lowercased()
        for bits in ["4", "6", "8"] where lower.contains("\(bits)bit") || lower.contains("\(bits)-bit") {
            return "\(bits)-bit"
        }
        if lower.contains("palettized") { return String(localized: "Palettized") }
        return nil
    }
}

extension StudioModel.Source {
    var title: String {
        switch self {
        case .bundled: return String(localized: "Built in")
        case .imported: return String(localized: "Added by you")
        case .studio: return String(localized: "From the studio")
        }
    }

    var symbol: String {
        switch self {
        case .bundled: return "shippingbox"
        case .imported: return "square.and.arrow.down"
        case .studio: return "desktopcomputer"
        }
    }
}

enum ModelLibraryError: LocalizedError {
    case notAModel
    case alreadyExists(String)

    var errorDescription: String? {
        switch self {
        case .notAModel:
            return String(localized: "This isn't a CoreML Stable Diffusion model. Pick a folder (or .zip) that contains TextEncoder.mlmodelc, Unet.mlmodelc, VAEDecoder.mlmodelc, vocab.json and merges.txt.")
        case .alreadyExists(let name):
            return String(localized: "You already have a model called \(name).")
        }
    }
}

enum ModelLibrary {
    /// Where models imported in this app are kept
    static var importedModelsDirectory: URL {
        let fm = FileManager.default
        #if os(iOS)
        // Documents is visible in the Files app and Finder, so model folders can also be dropped in directly
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #else
        let base = LegacyFolders.migrated(
            from: fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Local Studio", isDirectory: true),
            to: fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(Brand.name, isDirectory: true)
        )
        #endif
        let dir = base.appendingPathComponent("Models", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var bundledModelsDirectory: URL? {
        Bundle.main.url(forResource: "BundledModels", withExtension: nil)
    }

    static func isCoreMLStableDiffusion(_ url: URL) -> Bool {
        let fm = FileManager.default
        func has(_ name: String) -> Bool { fm.fileExists(atPath: url.appendingPathComponent(name).path) }
        let hasUnet = has("Unet.mlmodelc") || (has("UnetChunk1.mlmodelc") && has("UnetChunk2.mlmodelc"))
        // SDXL refiner-style folders may only carry the second text encoder
        let hasTextEncoder = has("TextEncoder.mlmodelc") || has("TextEncoder2.mlmodelc")
        return hasUnet && hasTextEncoder && has("VAEDecoder.mlmodelc") && has("vocab.json") && has("merges.txt")
    }

    /// Every usable model, smallest (fastest) first. `studioRoot` is the studio folder on the Mac.
    static func discover(studioRoot: URL?) -> [StudioModel] {
        var models: [StudioModel] = []
        if let bundled = bundledModelsDirectory { models += modelFolders(in: bundled, source: .bundled) }
        models += modelFolders(in: importedModelsDirectory, source: .imported)
        if let studioRoot {
            models += modelFolders(in: studioRoot.appendingPathComponent("app/models", isDirectory: true), source: .studio)
        }
        var seen = Set<String>()
        return models
            .filter { seen.insert($0.url.lastPathComponent.lowercased()).inserted }
            .sorted { lhs, rhs in
                if lhs.source == .bundled, rhs.source != .bundled { return true }
                if rhs.source == .bundled, lhs.source != .bundled { return false }
                return lhs.sizeBytes < rhs.sizeBytes
            }
    }

    /// Model folders directly inside `dir`, or one level down (a zip that unpacked into a wrapper folder)
    static func modelFolders(in dir: URL, source: StudioModel.Source) -> [StudioModel] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var found: [StudioModel] = []
        for child in children where isDirectory(child) && child.lastPathComponent != "__MACOSX" {
            if isCoreMLStableDiffusion(child) {
                found.append(StudioModel(url: child, source: source, sizeBytes: folderSize(child)))
            } else if let nested = try? fm.contentsOfDirectory(at: child, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for inner in nested where isDirectory(inner) && isCoreMLStableDiffusion(inner) {
                    found.append(StudioModel(url: inner, source: source, sizeBytes: folderSize(inner)))
                }
            }
        }
        return found
    }

    /// The `.zip` files and Core ML model folders directly inside `directory`, sorted by name.
    /// Anything else (`.safetensors` LoRAs, other folders, loose files) is ignored.
    static func importableItems(in directory: URL) -> [URL] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        return children
            .filter { child in
                if isDirectory(child) { return child.lastPathComponent != "__MACOSX" && isCoreMLStableDiffusion(child) }
                return child.pathExtension.lowercased() == "zip"
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Compiled helper models (upscalers, background removal, depth, frame interpolation) from the Model Store
    static var toolsDirectory: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent(Brand.name, isDirectory: true).appendingPathComponent("Tools", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Copies a model folder, or unpacks a .zip, into the imported models folder. Runs off the main thread.
    /// `preferredName` replaces unhelpful folder names inside downloaded zips (for example "Resources").
    static func importModel(from source: URL, preferredName: String? = nil) async throws -> StudioModel {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }

            let staging = fm.temporaryDirectory.appendingPathComponent("model-import-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: staging) }

            let modelFolder: URL
            if source.pathExtension.lowercased() == "zip" {
                try fm.unzipItem(at: source, to: staging)
                guard let found = modelFolders(in: staging, source: .imported).first?.url
                    ?? (isCoreMLStableDiffusion(staging) ? staging : nil) else {
                    throw ModelLibraryError.notAModel
                }
                modelFolder = found
            } else {
                guard isCoreMLStableDiffusion(source) else { throw ModelLibraryError.notAModel }
                modelFolder = source
            }

            var name = modelFolder.lastPathComponent
            if modelFolder == staging { name = source.deletingPathExtension().lastPathComponent }
            if let preferredName { name = preferredName }
            let destination = importedModelsDirectory.appendingPathComponent(name, isDirectory: true)
            if fm.fileExists(atPath: destination.path) { throw ModelLibraryError.alreadyExists(name) }
            if modelFolder.path.hasPrefix(staging.path) {
                try fm.moveItem(at: modelFolder, to: destination)
            } else {
                try fm.copyItem(at: modelFolder, to: destination)
            }
            // macOS zips carry resource-fork junk; it is never part of the model
            try? fm.removeItem(at: destination.appendingPathComponent(".DS_Store"))
            return StudioModel(url: destination, source: .imported, sizeBytes: folderSize(destination))
        }.value
    }

    /// Total size of the models this app added
    static func importedSize() -> Int64 { folderSize(importedModelsDirectory) }

    static func delete(_ model: StudioModel) throws {
        guard model.canDelete else { return }
        try FileManager.default.removeItem(at: model.url)
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    static func folderSize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}


/// Folders that carried the app's old name are renamed once, so nothing the person made goes missing
enum LegacyFolders {
    static func migrated(from old: URL, to new: URL) -> URL {
        let fm = FileManager.default
        if !fm.fileExists(atPath: new.path), fm.fileExists(atPath: old.path) {
            try? fm.moveItem(at: old, to: new)
        }
        // If the move failed (for example the old folder is on a read-only volume), keep using it
        if !fm.fileExists(atPath: new.path), fm.fileExists(atPath: old.path) { return old }
        return new
    }
}

/// Counts prompt tokens with the loaded model's own tokenizer. CLIP reads at most 75 of them.
@MainActor
@Observable
final class PromptTokenCounter {
    static let limit = 75

    private(set) var modelURL: URL?
    @ObservationIgnored private var tokenizer: BPETokenizer? {
        didSet { isReady = tokenizer != nil }
    }
    /// True once a tokenizer is loaded. Observed, so views that call `count` redraw when counting becomes possible.
    private(set) var isReady = false

    func prepare(for model: StudioModel?) async {
        guard model?.url != modelURL else { return }
        modelURL = model?.url
        tokenizer = nil
        guard let url = model?.url else { return }
        let loaded = await Task.detached(priority: .utility) { () -> BPETokenizer? in
            try? BPETokenizer(mergesAt: url.appendingPathComponent("merges.txt"), vocabularyAt: url.appendingPathComponent("vocab.json"))
        }.value
        if modelURL == url { tokenizer = loaded }
    }

    /// nil until a model's tokenizer is ready
    func count(_ text: String) -> Int? {
        guard isReady, let tokenizer else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return 0 }
        // tokenize adds the start and end tokens; those don't count toward the limit
        return max(tokenizer.tokenize(input: trimmed).tokens.count - 2, 0)
    }
}


/// What a model folder can do, read from file names and the Core ML metadata (no model is loaded)
struct ModelCapabilities: Hashable {
    enum Family: String {
        case sd1, sd2, sdxl

        var label: String {
            switch self {
            case .sd1: return "SD 1.x"
            case .sd2: return "SD 2.x"
            case .sdxl: return "SDXL"
            }
        }
    }

    var family: Family = .sd1
    /// Output size in pixels
    var width = 512
    var height = 512
    var hasEncoder = false
    /// SDXL folders can include a second UNet that sharpens the last steps
    var hasRefiner = false
    /// ControlNet model names found in the folder's controlnet/ subfolder
    var controlNets: [String] = []
    /// Has the projection that lets Apple's multilingual text encoder replace CLIP
    var supportsMultilingual = false
    /// Has the ControlledUnet that ControlNet modules plug into
    var acceptsControlNet = false

    init(folder: URL) {
        let fm = FileManager.default
        func has(_ name: String) -> Bool { fm.fileExists(atPath: folder.appendingPathComponent(name).path) }

        hasEncoder = has("VAEEncoder.mlmodelc") || has("VAEEncoder.mlpackage")
        acceptsControlNet = has("ControlledUnet.mlmodelc")
        hasRefiner = has("UnetRefiner.mlmodelc") || has("UnetRefinerChunk1.mlmodelc")
        supportsMultilingual = has("MultilingualTextEncoderProjection.mlmodelc")

        let controlNetDir = folder.appendingPathComponent("controlnet", isDirectory: true)
        controlNets = ((try? fm.contentsOfDirectory(atPath: controlNetDir.path)) ?? [])
            .filter { $0.hasSuffix(".mlmodelc") }
            .map { String($0.dropLast(".mlmodelc".count)) }
            .sorted()

        // The UNet's latent input is [batch, 4, height/8, width/8]; its hidden states tell SD1 (768) from SD2 (1024)
        let unet = has("Unet.mlmodelc") ? "Unet.mlmodelc" : "UnetChunk1.mlmodelc"
        let inputs = Self.inputShapes(of: folder.appendingPathComponent(unet))
        if let sample = inputs["sample"], sample.count == 4, sample[2] > 0, sample[3] > 0 {
            height = sample[2] * 8
            width = sample[3] * 8
        }
        if has("TextEncoder2.mlmodelc") || inputs["text_embeds"] != nil || inputs["time_ids"] != nil {
            family = .sdxl
        } else if let hidden = inputs["encoder_hidden_states"], hidden.count > 1, hidden[1] == 1024 {
            family = .sd2
        }
    }

    var sizeLabel: String { "\(width)×\(height)" }

    /// Reads input names and shapes from a compiled model's metadata.json
    private static func inputShapes(of model: URL) -> [String: [Int]] {
        guard let data = try? Data(contentsOf: model.appendingPathComponent("metadata.json")),
              let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let schema = entries.first?["inputSchema"] as? [[String: Any]] else { return [:] }
        var shapes: [String: [Int]] = [:]
        for input in schema {
            guard let name = input["name"] as? String, let shape = input["shape"] as? String else { continue }
            shapes[name] = shape.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
                .split(separator: ",")
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        }
        return shapes
    }
}
