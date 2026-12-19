import Foundation
import CoreML
import Observation
import ZIPFoundation
#if os(iOS)
import UIKit
#endif

/// Something the Model Store can download. Every link was checked against Hugging Face.
struct StoreItem: Identifiable, Hashable {
    enum Kind: Hashable {
        /// A Stable Diffusion model folder (zip) that goes into the imported models folder
        case diffusion
        /// A ControlNet module (zip holding one .mlmodelc) that goes into a model's controlnet/ folder
        case controlNet
        /// A helper model compiled into the Tools folder
        case tool(ImageTool)
    }

    /// How a tool's files are published
    enum Payload: Hashable {
        /// A zip with a compiled model folder, or an .mlmodel inside
        case zip(String)
        /// An .mlpackage published as loose files; the value is the package name in the repo
        case mlpackage(String)
    }

    let id: String
    let title: String
    let summary: String
    let kind: Kind
    let repo: String
    let payload: Payload
    /// Download size in bytes
    let size: Int64
    var badges: [String] = []
    /// Folder name used when installing a diffusion model
    var folderName: String?
    /// Shown in orange under the item (memory needs, licence limits)
    var note: String?

    var sizeLabel: String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }

    func url(for file: String) -> URL {
        // Paths contain only safe characters, so they can be joined as-is
        URL(string: "https://huggingface.co/\(repo)/resolve/main/\(file)")!
    }

    var pageURL: URL { URL(string: "https://huggingface.co/\(repo)")! }
}

extension StoreItem {
    static let diffusionModels: [StoreItem] = [
        StoreItem(
            id: "sd15", title: "Stable Diffusion 1.5",
            summary: String(localized: "Apple's 6-bit build. All-round, 512 × 512. Text-to-image and image-to-image."),
            kind: .diffusion, repo: "apple/coreml-stable-diffusion-v1-5-palettized",
            payload: .zip("coreml-stable-diffusion-v1-5-palettized_split_einsum_v2_compiled.zip"),
            size: 1_565_721_769, badges: ["SD 1.5", "512", "Image-to-image"],
            folderName: "coreml-stable-diffusion-v1-5-palettized_split_einsum_v2_compiled"
        ),
        StoreItem(
            id: "sd21", title: "Stable Diffusion 2.1 base",
            summary: String(localized: "Apple's 6-bit build. Cleaner compositions, 512 × 512."),
            kind: .diffusion, repo: "apple/coreml-stable-diffusion-2-1-base-palettized",
            payload: .zip("coreml-stable-diffusion-2-1-base-palettized_split_einsum_v2_compiled.zip"),
            size: 1_141_379_936, badges: ["SD 2.1", "512", "Image-to-image"],
            folderName: "coreml-stable-diffusion-2-1-base-palettized_split_einsum_v2_compiled"
        ),
        StoreItem(
            id: "sdxl-ios", title: "Stable Diffusion XL (iOS)",
            summary: String(localized: "Apple's SDXL build for iPhone and iPad. 1024-pixel, the most detailed."),
            kind: .diffusion, repo: "apple/coreml-stable-diffusion-xl-base-ios",
            payload: .zip("coreml-stable-diffusion-xl-base-ios_split_einsum_compiled.zip"),
            size: 3_052_964_832, badges: ["SDXL", "1024"],
            folderName: "coreml-stable-diffusion-xl-base-ios_split_einsum_compiled",
            note: String(localized: "Needs 6 GB of memory or more: iPhone 15 Pro or later, M-series iPad, or a Mac.")
        ),
        StoreItem(
            id: "sd15-cn", title: "Stable Diffusion 1.5 + ControlNet",
            summary: String(localized: "SD 1.5 that accepts ControlNet modules (edges, depth, pose…)."),
            kind: .diffusion, repo: "coreml-community/coreml-stable-diffusion-v1-5_cn",
            payload: .zip("split_einsum/stable-diffusion-_v1-5_split-einsum_cn.zip"),
            size: 3_579_678_550, badges: ["SD 1.5", "ControlNet", "Image-to-image"],
            folderName: "stable-diffusion-v1-5-controlnet",
            note: String(localized: "Full precision: needs 6 GB of memory or more.")
        ),
        StoreItem(
            id: "dreamshaper8-cn", title: "DreamShaper 8 + ControlNet",
            summary: String(localized: "Artistic and versatile. Accepts ControlNet modules."),
            kind: .diffusion, repo: "coreml-community/cormel-DreamShaper-v8_cn",
            payload: .zip("split_einsum/DreamShaper-v8_split-einsum_cn.zip"),
            size: 3_578_375_753, badges: ["SD 1.5", "ControlNet", "Artistic"],
            folderName: "dreamshaper-8-controlnet",
            note: String(localized: "Full precision: needs 6 GB of memory or more.")
        ),
        StoreItem(
            id: "realisticvision51-cn", title: "Realistic Vision 5.1 + ControlNet",
            summary: String(localized: "Photorealistic people and places. Accepts ControlNet modules."),
            kind: .diffusion, repo: "coreml-community/coreml-realisticVision-v51VAE_cn",
            payload: .zip("split_einsum/realisticVision-v51VAE_split-einsum_cn.zip"),
            size: 3_579_089_329, badges: ["SD 1.5", "ControlNet", "Photoreal"],
            folderName: "realistic-vision-5.1-controlnet",
            note: String(localized: "Full precision: needs 6 GB of memory or more.")
        ),
        StoreItem(
            id: "anything5-cn", title: "Anything V5 + ControlNet",
            summary: String(localized: "Anime and illustration. Accepts ControlNet modules."),
            kind: .diffusion, repo: "coreml-community/coreml-anything-v5_cn",
            payload: .zip("sprit_einsum/Anything-V5PrtRE_sprit-einsum_cn.zip"),
            size: 3_561_826_451, badges: ["SD 1.5", "ControlNet", "Anime"],
            folderName: "anything-v5-controlnet",
            note: String(localized: "Full precision: needs 6 GB of memory or more.")
        ),
    ]

    private static func controlNet(_ name: String, _ title: String, _ summary: String, _ size: Int64) -> StoreItem {
        StoreItem(
            id: "cn-\(name.lowercased())", title: title, summary: summary,
            kind: .controlNet, repo: "coreml-community/ControlNet-Models-For-Core-ML",
            payload: .zip("CN/\(name)-SE.zip"), size: size, badges: ["SD 1.5"]
        )
    }

    static let controlNets: [StoreItem] = [
        controlNet("Canny", "Canny edges", String(localized: "Follows the outlines of a picture. The app can make the edge map for you."), 671_106_215),
        controlNet("Depth", "Depth", String(localized: "Keeps the 3D layout. The app can make the depth map with the Depth tool."), 671_079_289),
        controlNet("OpenPose", "Pose", String(localized: "Copies a body pose from a skeleton picture."), 671_050_285),
        controlNet("Scribble", "Scribble", String(localized: "Turns a rough sketch into a picture."), 671_090_030),
        controlNet("LineArt", "Line art", String(localized: "Colors and renders a line drawing."), 671_097_331),
        controlNet("LineArtAnime", "Anime line art", String(localized: "Line drawings in anime style."), 671_074_052),
        controlNet("SoftEdge", "Soft edges", String(localized: "Looser outlines than Canny; keeps the feel of a photo."), 671_107_728),
        controlNet("MLSD", "Straight lines", String(localized: "Architecture and interiors from straight lines."), 671_087_608),
        controlNet("Tile", "Tile", String(localized: "Adds detail while keeping the picture; good before upscaling."), 671_088_313),
        controlNet("InPaint", "Inpaint", String(localized: "Repaints parts of a picture."), 671_083_141),
        controlNet("InstrP2P", "Instruct edit", String(localized: "Edits a picture from an instruction like \"make it winter\"."), 671_079_254),
        controlNet("NormalBAE", "Normal map", String(localized: "Follows surface directions from a normal map."), 671_083_451),
        controlNet("Segmentation", "Segmentation", String(localized: "Follows a color-coded segmentation map."), 671_060_663),
        controlNet("Shuffle", "Shuffle", String(localized: "Borrows colors and style from a reference picture."), 671_075_244),
    ]

    static let tools: [StoreItem] = [
        StoreItem(
            id: "tool-upscale", title: "Upscale ×4 (Real-ESRGAN)",
            summary: String(localized: "Makes photos four times larger and sharper."),
            kind: .tool(.upscale), repo: "TheMurusTeam/coreml-upscaler-realesrgan512",
            payload: .zip("realesrgan512.mlmodel.zip"), size: 62_125_032, badges: ["Upscale", "×4"]
        ),
        StoreItem(
            id: "tool-upscale-anime", title: "Anime upscale ×4",
            summary: String(localized: "Real-ESRGAN tuned for anime and illustrations."),
            kind: .tool(.upscaleAnime), repo: "TheMurusTeam/coreml-upscaler-realesrganAnime512",
            payload: .zip("realesrganAnime512.mlmodel.zip"), size: 16_622_459, badges: ["Upscale", "×4", "Anime"]
        ),
        StoreItem(
            id: "tool-face", title: "Face restore (GFPGAN)",
            summary: String(localized: "Fixes blurry or distorted faces."),
            kind: .tool(.faceRestore), repo: "TheMurusTeam/coreml-upscaler-gfpgan",
            payload: .zip("gfpgan.mlmodel.zip"), size: 313_020_789, badges: ["Faces"]
        ),
        StoreItem(
            id: "tool-denoise", title: "Denoise (MPRNet)",
            summary: String(localized: "Removes grain and noise."),
            kind: .tool(.denoise), repo: "TheMurusTeam/coreml-upscaler-MPRNetDenoising",
            payload: .zip("MPRNetDenoising.mlmodel.zip"), size: 100_829_591, badges: ["Clean up"]
        ),
        StoreItem(
            id: "tool-rmbg", title: "Remove background (RMBG 1.4)",
            summary: String(localized: "Cuts out the subject and makes the background transparent."),
            kind: .tool(.removeBackground), repo: "mlboydaisuke/RMBG-1.4-CoreML",
            payload: .mlpackage("RMBG_1_4.mlpackage"), size: 44_340_701, badges: ["Cut out"],
            note: String(localized: "BRIA RMBG 1.4 licence: free for personal and non-commercial use only.")
        ),
        StoreItem(
            id: "tool-depth", title: "Depth map (Depth Anything V2)",
            summary: String(localized: "Makes depth maps for the Depth ControlNet."),
            kind: .tool(.depth), repo: "apple/coreml-depth-anything-v2-small",
            payload: .mlpackage("DepthAnythingV2SmallF16.mlpackage"), size: 49_819_122, badges: ["Depth", "ControlNet"]
        ),
        StoreItem(
            id: "tool-rife", title: "Smooth video (RIFE)",
            summary: String(localized: "Adds in-between frames so videos play twice as smoothly."),
            kind: .tool(.interpolate), repo: "singletonstudio/RIFE-CoreML",
            payload: .mlpackage("RIFE.mlpackage"), size: 4_797_697, badges: ["Video", "×2 fps"],
            note: String(localized: "Needs iOS 18 or macOS 15.")
        ),
    ]

    static func tool(_ tool: ImageTool) -> StoreItem? {
        tools.first { if case .tool(let t) = $0.kind { return t == tool } else { return false } }
    }
}

enum ModelStoreError: LocalizedError {
    case notEnoughSpace(needed: Int64)
    case badDownload
    case noTarget

    var errorDescription: String? {
        switch self {
        case .notEnoughSpace(let needed):
            return String(localized: "Not enough free space. This needs about \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)) free.")
        case .badDownload:
            return String(localized: "The download didn't contain what was expected. Try again later.")
        case .noTarget:
            return String(localized: "Download a model marked ControlNet first, then add modules to it.")
        }
    }
}

/// Downloads and installs models, tools and ControlNet modules, with progress
@MainActor
@Observable
final class ModelStore {
    struct Download: Equatable {
        enum Stage: Equatable { case downloading, installing }
        var stage: Stage = .downloading
        var received: Int64 = 0
        var total: Int64
        var fraction: Double { total > 0 ? min(Double(received) / Double(total), 1) : 0 }
    }

    private(set) var downloads: [String: Download] = [:]
    /// Bumped after each install so views re-check what's installed
    private(set) var installGeneration = 0
    var errorMessage: String?

    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private let catalog: ModelCatalog

    init(catalog: ModelCatalog) {
        self.catalog = catalog
    }

    var isDownloading: Bool { !downloads.isEmpty }

    // MARK: What's installed

    func isInstalled(_ item: StoreItem, in model: StudioModel? = nil) -> Bool {
        _ = installGeneration
        switch item.kind {
        case .diffusion:
            guard let folder = item.folderName?.lowercased() else { return false }
            return catalog.models.contains { $0.url.lastPathComponent.lowercased() == folder }
        case .controlNet:
            guard let model, case .zip(let file) = item.payload else { return false }
            let name = (file as NSString).lastPathComponent.replacingOccurrences(of: ".zip", with: "")
            return model.capabilities.controlNets.contains(name)
        case .tool(let tool):
            return ImageToolRunner.isInstalled(tool)
        }
    }

    /// Imported models that ControlNet modules can be added to
    var controlNetTargets: [StudioModel] {
        catalog.models.filter { $0.capabilities.acceptsControlNet && $0.source != .bundled }
    }

    // MARK: Download and install

    func install(_ item: StoreItem, into target: StudioModel? = nil) {
        guard downloads[item.id] == nil else { return }
        if case .controlNet = item.kind, target == nil {
            errorMessage = ModelStoreError.noTarget.localizedDescription
            return
        }
        downloads[item.id] = Download(total: item.size)
        updateIdleTimer()
        tasks[item.id] = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.perform(item, target: target)
            } catch is CancellationError {
                // Cancelled by the person; nothing to report
            } catch let error as URLError where error.code == .cancelled {
                // Same
            } catch {
                self.errorMessage = error.localizedDescription
            }
            self.downloads[item.id] = nil
            self.tasks[item.id] = nil
            self.installGeneration += 1
            self.updateIdleTimer()
        }
    }

    func cancel(_ item: StoreItem) {
        tasks[item.id]?.cancel()
    }

    func uninstallTool(_ tool: ImageTool) {
        ImageToolRunner.uninstall(tool)
        installGeneration += 1
    }

    func removeControlNet(_ name: String, from model: StudioModel) async {
        let url = model.url.appendingPathComponent("controlnet/\(name).mlmodelc", isDirectory: true)
        try? FileManager.default.removeItem(at: url)
        await catalog.refresh(autoLoad: false)
        installGeneration += 1
    }

    private func perform(_ item: StoreItem, target: StudioModel?) async throws {
        // A zip plus its unpacked copy must fit
        let needed = item.size * 2 + 200_000_000
        if let free = Self.freeSpace(), free < needed { throw ModelStoreError.notEnoughSpace(needed: needed) }

        let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }

        switch item.payload {
        case .zip(let file):
            let zip = workDir.appendingPathComponent((file as NSString).lastPathComponent)
            try await download(item.url(for: file), to: zip, itemID: item.id, offset: 0)
            downloads[item.id]?.stage = .installing
            try await installZip(zip, item: item, target: target, workDir: workDir)

        case .mlpackage(let package):
            let packageURL = workDir.appendingPathComponent(package, isDirectory: true)
            let files = ["Manifest.json", "Data/com.apple.CoreML/model.mlmodel", "Data/com.apple.CoreML/weights/weight.bin"]
            var offset: Int64 = 0
            for file in files {
                let destination = packageURL.appendingPathComponent(file)
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                offset += try await download(item.url(for: "\(package)/\(file)"), to: destination, itemID: item.id, offset: offset)
            }
            downloads[item.id]?.stage = .installing
            guard case .tool(let tool) = item.kind else { throw ModelStoreError.badDownload }
            try await ImageToolRunner.install(tool, modelAt: packageURL)
        }
    }

    private func installZip(_ zip: URL, item: StoreItem, target: StudioModel?, workDir: URL) async throws {
        switch item.kind {
        case .diffusion:
            _ = try await ModelLibrary.importModel(from: zip, preferredName: item.folderName)
            try? FileManager.default.removeItem(at: zip)
            await catalog.refresh(autoLoad: false)

        case .controlNet:
            guard let target else { throw ModelStoreError.noTarget }
            let unpacked = workDir.appendingPathComponent("unpacked", isDirectory: true)
            try await Task.detached(priority: .userInitiated) {
                try FileManager.default.unzipItem(at: zip, to: unpacked)
                try? FileManager.default.removeItem(at: zip)
            }.value
            guard let compiled = Self.find(extension: "mlmodelc", in: unpacked) else { throw ModelStoreError.badDownload }
            let folder = target.url.appendingPathComponent("controlnet", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(compiled.lastPathComponent, isDirectory: true)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: compiled, to: destination)
            await catalog.refresh(autoLoad: false)

        case .tool(let tool):
            let unpacked = workDir.appendingPathComponent("unpacked", isDirectory: true)
            try await Task.detached(priority: .userInitiated) {
                try FileManager.default.unzipItem(at: zip, to: unpacked)
            }.value
            guard let model = Self.find(extension: "mlmodelc", in: unpacked)
                ?? Self.find(extension: "mlpackage", in: unpacked)
                ?? Self.find(extension: "mlmodel", in: unpacked) else { throw ModelStoreError.badDownload }
            try await ImageToolRunner.install(tool, modelAt: model)
        }
    }

    /// Downloads one file, reporting progress into `downloads[itemID]`. Returns the bytes written.
    @discardableResult
    private func download(_ url: URL, to destination: URL, itemID: String, offset: Int64) async throws -> Int64 {
        let downloader = FileDownloader()
        let received = try await withTaskCancellationHandler {
            try await downloader.download(url, to: destination) { [weak self] written, expected in
                Task { @MainActor in
                    guard let self, var state = self.downloads[itemID] else { return }
                    state.received = offset + written
                    // The catalog sizes are close; trust the server once it reports a total
                    if expected > 0, offset == 0 { state.total = max(state.total, expected) }
                    self.downloads[itemID] = state
                }
            }
        } onCancel: {
            downloader.cancel()
        }
        try Task.checkCancellation()
        return received
    }

    private static func find(extension ext: String, in dir: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return nil }
        for case let url as URL in enumerator where url.pathExtension == ext && !url.path.contains("__MACOSX") {
            return url
        }
        return nil
    }

    private static func freeSpace() -> Int64? {
        let url = ModelLibrary.importedModelsDirectory
        #if os(iOS)
        return (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        #else
        if let value = (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage {
            return value
        }
        return (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map(Int64.init)
        #endif
    }

    /// Large downloads stop when the iPhone locks, so keep the screen on while one runs
    private func updateIdleTimer() {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = isDownloading
        #endif
    }
}

/// One file download with byte progress, using a delegate-based URLSession task
final class FileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<Int64, Error>?
    private var destination: URL?
    private var onProgress: ((Int64, Int64) -> Void)?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private let lock = NSLock()
    private var lastReport = Date.distantPast

    func download(_ url: URL, to destination: URL, progress: @escaping (Int64, Int64) -> Void) async throws -> Int64 {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            self.continuation = continuation
            self.destination = destination
            self.onProgress = progress
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = 60
            configuration.timeoutIntervalForResource = 60 * 60 * 6
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
            self.session = session
            let task = session.downloadTask(with: url)
            self.task = task
            lock.unlock()
            task.resume()
        }
    }

    func cancel() {
        lock.lock()
        let task = self.task
        lock.unlock()
        task?.cancel()
    }

    private func finish(_ result: Result<Int64, Error>) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        let session = self.session
        self.session = nil
        lock.unlock()
        session?.finishTasksAndInvalidate()
        continuation?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        // Several updates a second are plenty
        let now = Date()
        guard now.timeIntervalSince(lastReport) > 0.25 else { return }
        lastReport = now
        onProgress?(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The temporary file is deleted when this returns, so move it now
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finish(.failure(URLError(.badServerResponse)))
            return
        }
        guard let destination else { return }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            let size = Int64((try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            onProgress?(size, size)
            finish(.success(size))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}
