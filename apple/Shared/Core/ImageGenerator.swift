import Foundation
import CoreML
import CoreGraphics
import Observation
import StableDiffusion

struct GenerationRequest: @unchecked Sendable {
    /// The full prompt sent to the model (the description with any style words added)
    var prompt: String
    var negativePrompt: String = ""
    var steps: Int = 20
    var guidance: Float = 7
    /// nil = random
    var seed: UInt32? = nil
    /// A picture to start from (image-to-image); nil = text-to-image
    var startingImage: CGImage? = nil
    /// How far to move away from the starting image: low keeps it, high repaints it (0...1)
    var strength: Float = 0.7
    var sampler: SamplerOption = .dpmpp
    var rng: RNGOption = .numpy
    /// The description as typed, before style words were added
    var userPrompt: String? = nil
    var styleID: String? = nil
    /// Decode an in-progress picture every few steps (slower, uses more memory)
    var livePreview: Bool = false
    /// ControlNet guide picture, already sized to the model; used when a ControlNet is loaded
    var controlNetImage: CGImage? = nil
    var controlNetName: String? = nil
    /// SDXL refiner: fraction of the steps after which the refiner UNet takes over (1 = off)
    var refinerStart: Float = 1

    var isImageToImage: Bool { startingImage != nil }
}

struct GeneratedImage: Identifiable {
    let id = UUID()
    let image: CGImage
    let request: GenerationRequest
    let seed: UInt32
    let modelName: String
    let duration: TimeInterval
    let date = Date()
    /// Where the gallery saved it, once saved
    var savedURL: URL?
}

enum GeneratorError: LocalizedError {
    case noModel, cancelled, noImage, noEncoder, unreadableImage

    var errorDescription: String? {
        switch self {
        case .noModel: return String(localized: "Pick a model first.")
        case .cancelled: return String(localized: "Stopped.")
        case .noImage: return String(localized: "The model finished without an image. Try again.")
        case .noEncoder: return String(localized: "This model can't start from a picture because it has no VAEEncoder.mlmodelc. Remove the base image or pick a model that includes one.")
        case .unreadableImage: return String(localized: "That file couldn't be read as an image.")
        }
    }
}

/// Thread-safe stop flag the pipeline's progress callback reads on its background thread
private final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}

/// Carries the (non-Sendable) pipeline, SD or SDXL, into the background task that uses it
private final class PipelineBox: @unchecked Sendable {
    let pipeline: any StableDiffusionPipelineProtocol
    init(_ pipeline: any StableDiffusionPipelineProtocol) { self.pipeline = pipeline }
}

/// Load-time choices: changing any of them means building the pipeline again
struct PipelineOptions: Hashable {
    var computeUnits: ComputeUnitsOption = .current
    /// ControlNet models to load from the model's controlnet/ folder
    var controlNets: [String] = []
    /// Use Apple's multilingual text encoder instead of CLIP (needs the projection model)
    var multilingual = false
    var script: PromptScriptOption = .latin
}

/// Runs Core ML Stable Diffusion on the Neural Engine. One model stays loaded, so the next image starts at once.
@MainActor
@Observable
final class ImageGenerator {
    enum Phase: Equatable {
        case idle
        case loading(String)
        case generating(step: Int, total: Int)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var loadedModel: StudioModel?
    private(set) var loadedComputeUnits: ComputeUnitsOption?
    private(set) var loadedOptions: PipelineOptions?
    /// The in-progress picture when live preview is on
    private(set) var previewImage: CGImage?
    /// How long the last model load took, in seconds
    private(set) var lastLoadDuration: TimeInterval?
    /// Average seconds per step, measured while generating, for the time-left estimate
    private(set) var secondsPerStep: Double?
    private(set) var generationStarted: Date?

    @ObservationIgnored private var pipeline: PipelineBox?
    @ObservationIgnored private var stopFlag: StopFlag?

    /// Image-to-image needs the model's VAE encoder next to its other Core ML files
    var supportsImageToImage: Bool { loadedModel?.supportsImageToImage ?? false }

    var isBusy: Bool {
        switch phase {
        case .loading, .generating: return true
        default: return false
        }
    }

    var isGenerating: Bool {
        if case .generating = phase { return true }
        return false
    }

    /// 0...1 while generating
    var progress: Double? {
        guard case .generating(let step, let total) = phase, total > 0 else { return nil }
        return Double(step) / Double(total)
    }

    /// Seconds left in the current image, once a few steps have been timed
    var estimatedSecondsLeft: Double? {
        guard case .generating(let step, let total) = phase, step >= 2, let secondsPerStep else { return nil }
        return Double(total - step) * secondsPerStep
    }

    /// iPhones and 8 GB Macs load one sub-model at a time instead of all at once
    nonisolated static var reduceMemory: Bool {
        #if os(iOS)
        return true
        #else
        return ProcessInfo.processInfo.physicalMemory <= 8 * 1024 * 1024 * 1024
        #endif
    }

    func load(_ model: StudioModel, computeUnits: ComputeUnitsOption = .current) async throws {
        var options = loadedModel == model ? (loadedOptions ?? PipelineOptions()) : PipelineOptions()
        options.computeUnits = computeUnits
        try await load(model, options: options)
    }

    func load(_ model: StudioModel, options requested: PipelineOptions) async throws {
        var options = requested
        // Only ask for what this folder actually has
        options.controlNets = options.controlNets.filter { model.capabilities.controlNets.contains($0) }
        if !model.capabilities.supportsMultilingual || model.capabilities.family == .sdxl { options.multilingual = false }
        if loadedModel == model, loadedOptions == options, pipeline != nil { return }
        phase = .loading(model.name)
        pipeline?.pipeline.unloadResources()
        pipeline = nil
        loadedModel = nil
        loadedComputeUnits = nil
        loadedOptions = nil
        let url = model.url
        let units = options.computeUnits.mlComputeUnits
        let isXL = model.capabilities.family == .sdxl
        let started = Date()
        do {
            let box = try await Task.detached(priority: .userInitiated) { () throws -> PipelineBox in
                let config = MLModelConfiguration()
                config.computeUnits = units
                let pipe: any StableDiffusionPipelineProtocol
                if isXL {
                    pipe = try StableDiffusionXLPipeline(
                        resourcesAt: url,
                        configuration: config,
                        reduceMemory: ImageGenerator.reduceMemory
                    )
                } else if options.multilingual {
                    pipe = try StableDiffusionPipeline(
                        resourcesAt: url,
                        controlNet: options.controlNets,
                        configuration: config,
                        disableSafety: true,
                        reduceMemory: ImageGenerator.reduceMemory,
                        useMultilingualTextEncoder: true,
                        script: options.script.script
                    )
                } else {
                    pipe = try StableDiffusionPipeline(
                        resourcesAt: url,
                        controlNet: options.controlNets,
                        configuration: config,
                        disableSafety: true,
                        reduceMemory: ImageGenerator.reduceMemory
                    )
                }
                try pipe.loadResources()
                return PipelineBox(pipe)
            }.value
            pipeline = box
            loadedModel = model
            loadedComputeUnits = options.computeUnits
            loadedOptions = options
            lastLoadDuration = Date().timeIntervalSince(started)
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
            throw error
        }
    }

    /// Reloads the current model, for example after the compute units changed
    func reload() async throws {
        guard let model = loadedModel else { return }
        var options = loadedOptions ?? PipelineOptions()
        options.computeUnits = .current
        loadedOptions = nil
        try await load(model, options: options)
    }

    /// Rebuilds the pipeline with a different ControlNet or text encoder, keeping the same model
    func reconfigure(controlNet: String?, multilingual: Bool, script: PromptScriptOption) async throws {
        guard let model = loadedModel else { return }
        var options = loadedOptions ?? PipelineOptions()
        options.controlNets = controlNet.map { [$0] } ?? []
        options.multilingual = multilingual
        options.script = script
        try await load(model, options: options)
    }

    func unload() {
        pipeline?.pipeline.unloadResources()
        pipeline = nil
        loadedModel = nil
        loadedComputeUnits = nil
        loadedOptions = nil
        phase = .idle
    }

    func clearFailure() {
        if case .failed = phase { phase = .idle }
    }

    func generate(_ original: GenerationRequest) async throws -> GeneratedImage {
        guard let box = pipeline, let model = loadedModel else { throw GeneratorError.noModel }
        if original.startingImage != nil, !supportsImageToImage { throw GeneratorError.noEncoder }
        // Pictures must match the model's resolution exactly (512 for SD 1.x, 768 or 1024 for others)
        var request = original
        let width = model.capabilities.width, height = model.capabilities.height
        if let start = request.startingImage { request.startingImage = try BaseImage.fitted(start, width: width, height: height) }
        if let guide = request.controlNetImage { request.controlNetImage = try BaseImage.fitted(guide, width: width, height: height) }
        let flag = StopFlag()
        stopFlag = flag
        previewImage = nil
        // Image-to-image skips the first part of the schedule, so fewer steps actually run
        phase = .generating(step: 0, total: request.steps)
        let seed = request.seed ?? UInt32.random(in: 0...UInt32.max)
        let started = Date()
        generationStarted = started
        let isXL = model.capabilities.family == .sdxl
        let hasRefiner = model.capabilities.hasRefiner
        let size = model.capabilities.width
        let isControlled = !(loadedOptions?.controlNets.isEmpty ?? true)

        do {
            let image = try await Task.detached(priority: .userInitiated) { [weak self] () throws -> CGImage in
                var config = StableDiffusionPipeline.Configuration(prompt: request.prompt)
                config.negativePrompt = request.negativePrompt
                config.stepCount = request.steps
                config.seed = seed
                config.guidanceScale = request.guidance
                config.imageCount = 1
                config.disableSafety = true
                config.rngType = request.rng.rng
                // Intermediate previews look cleaner from the denoised estimate than from raw latents
                config.useDenoisedIntermediates = request.livePreview
                if let start = request.startingImage {
                    config.startingImage = start
                    config.strength = min(max(request.strength, 0.05), 0.99)
                }
                // DPM++ gives clean results in 20 steps; the default PNDM over-saturates at that count
                config.schedulerType = request.sampler.scheduler
                config.schedulerTimestepSpacing = request.sampler.timestepSpacing
                if let guide = request.controlNetImage, isControlled {
                    config.controlNetInputs = [guide]
                }
                if isXL {
                    // SDXL is conditioned on the output size; match the model's own resolution
                    config.originalSize = Float32(size)
                    config.targetSize = Float32(size)
                    config.refinerStart = hasRefiner ? request.refinerStart : 1
                    // SDXL's VAE uses a different latent scale than SD 1.x/2.x
                    config.encoderScaleFactor = 0.13025
                    config.decoderScaleFactor = 0.13025
                }
                let images = try box.pipeline.generateImages(configuration: config) { progress in
                    let step = progress.step + 1
                    let total = progress.stepCount
                    // Decoding costs about one extra step, so only refresh the preview every fourth step
                    var preview: CGImage?
                    if request.livePreview, step % 4 == 0, step < total, !flag.isSet {
                        preview = progress.currentImages.first ?? nil
                    }
                    let now = Date()
                    Task { @MainActor in
                        guard let self, case .generating = self.phase else { return }
                        self.phase = .generating(step: step, total: total)
                        self.secondsPerStep = now.timeIntervalSince(started) / Double(max(step, 1))
                        if let preview { self.previewImage = preview }
                    }
                    return !flag.isSet
                }
                if flag.isSet { throw GeneratorError.cancelled }
                guard let first = images.first, let cgImage = first else { throw GeneratorError.noImage }
                return cgImage
            }.value
            finish()
            return GeneratedImage(image: image, request: request, seed: seed, modelName: model.url.lastPathComponent, duration: Date().timeIntervalSince(started))
        } catch {
            if case GeneratorError.cancelled = error {
                finish()
            } else {
                finish(failure: error.localizedDescription)
            }
            throw error
        }
    }

    private func finish(failure: String? = nil) {
        stopFlag = nil
        previewImage = nil
        generationStarted = nil
        phase = failure.map { .failed($0) } ?? .idle
    }

    func stop() {
        stopFlag?.set()
    }
}
