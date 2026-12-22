import SwiftUI
import Observation
import AppIntents

/// The app's main sections, shared by the iPhone tab bar and the Mac sidebar
enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case studio, create, video, gallery, models, remote, settings

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .studio: return "Studio"
        case .create: return "Create"
        case .video: return "Video"
        case .gallery: return "Gallery"
        case .models: return "Models"
        case .remote: return "Mac Studio"
        case .settings: return "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .studio: return "rectangle.3.group"
        case .create: return "sparkles"
        case .video: return "film"
        case .gallery: return "photo.on.rectangle.angled"
        case .models: return "cpu"
        case .remote: return "desktopcomputer"
        case .settings: return "gearshape"
        }
    }
}

/// Which section is showing. Lets one screen send the person to another (for example Remix → Create).
@MainActor
@Observable
final class AppRouter {
    var section: AppSection

    init(initial: AppSection) {
        section = initial
    }
}

/// Everything on the Create screen, plus the generate loop. Kept outside the view so the gallery can
/// remix into it, menu commands can start and stop it, and nothing resets when switching screens.
@MainActor
@Observable
final class CreateSession {
    // MARK: Settings the person edits (persisted)

    var prompt: String { didSet { defaults.set(prompt, forKey: SettingsKey.prompt) } }
    var negativePrompt: String { didSet { defaults.set(negativePrompt, forKey: SettingsKey.negativePrompt) } }
    var steps: Int { didSet { defaults.set(steps, forKey: SettingsKey.steps) } }
    var guidance: Double { didSet { defaults.set(guidance, forKey: SettingsKey.guidance) } }
    var strength: Double { didSet { defaults.set(strength, forKey: SettingsKey.strength) } }
    var sampler: SamplerOption { didSet { defaults.set(sampler.rawValue, forKey: SettingsKey.sampler) } }
    var rng: RNGOption { didSet { defaults.set(rng.rawValue, forKey: SettingsKey.rng) } }
    var styleID: String { didSet { defaults.set(styleID, forKey: SettingsKey.style) } }
    var batchCount: Int { didSet { defaults.set(batchCount, forKey: SettingsKey.batchCount) } }
    /// Keep the same seed for every generation instead of a new random one
    var lockSeed: Bool { didSet { defaults.set(lockSeed, forKey: SettingsKey.lockSeed) } }
    var seedText: String { didSet { defaults.set(seedText, forKey: SettingsKey.seed) } }
    /// ControlNet chosen from the model's controlnet/ folder; nil = off
    var controlNetName: String? { didSet { defaults.set(controlNetName, forKey: SettingsKey.controlNet) } }
    var useRefiner: Bool { didSet { defaults.set(useRefiner, forKey: SettingsKey.useRefiner) } }
    var refinerStart: Double { didSet { defaults.set(refinerStart, forKey: SettingsKey.refinerStart) } }
    /// Write the description in another language (models with the multilingual projection only)
    var multilingual: Bool { didSet { defaults.set(multilingual, forKey: SettingsKey.multilingual) } }
    var promptScript: PromptScriptOption { didSet { defaults.set(promptScript.rawValue, forKey: SettingsKey.promptScript) } }

    // MARK: Working state

    var baseImage: CGImage?
    /// The picture a ControlNet follows (edges, depth, pose or scribble, depending on the ControlNet)
    var guideImage: CGImage?
    /// Results of the current or last batch, newest last
    private(set) var results: [GeneratedImage] = []
    var selectedResultID: UUID?
    /// 1-based position in the running batch
    private(set) var batchPosition = 0
    private(set) var isRunning = false
    var errorMessage: String?
    /// Bumped when a batch finishes, for haptics and sounds
    private(set) var finishedCount = 0

    let generator: ImageGenerator
    let gallery: GalleryStore
    let prompts: PromptLibrary
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var stopRequested = false

    init(generator: ImageGenerator, gallery: GalleryStore, prompts: PromptLibrary, defaults: UserDefaults = .standard) {
        self.generator = generator
        self.gallery = gallery
        self.prompts = prompts
        self.defaults = defaults
        prompt = defaults.string(forKey: SettingsKey.prompt) ?? ""
        negativePrompt = defaults.string(forKey: SettingsKey.negativePrompt) ?? DefaultValue.negativePrompt
        steps = defaults.object(forKey: SettingsKey.steps) as? Int ?? DefaultValue.steps
        guidance = defaults.object(forKey: SettingsKey.guidance) as? Double ?? DefaultValue.guidance
        strength = defaults.object(forKey: SettingsKey.strength) as? Double ?? DefaultValue.strength
        sampler = SamplerOption(rawValue: defaults.string(forKey: SettingsKey.sampler) ?? "") ?? .dpmpp
        rng = RNGOption(rawValue: defaults.string(forKey: SettingsKey.rng) ?? "") ?? .numpy
        styleID = defaults.string(forKey: SettingsKey.style) ?? PromptStyle.none.id
        batchCount = min(max(defaults.object(forKey: SettingsKey.batchCount) as? Int ?? 1, 1), 8)
        lockSeed = defaults.bool(forKey: SettingsKey.lockSeed)
        seedText = defaults.string(forKey: SettingsKey.seed) ?? ""
        controlNetName = defaults.string(forKey: SettingsKey.controlNet)
        useRefiner = defaults.object(forKey: SettingsKey.useRefiner) as? Bool ?? true
        refinerStart = defaults.object(forKey: SettingsKey.refinerStart) as? Double ?? 0.8
        multilingual = defaults.bool(forKey: SettingsKey.multilingual)
        promptScript = PromptScriptOption(rawValue: defaults.string(forKey: SettingsKey.promptScript) ?? "") ?? .latin
    }

    // MARK: Derived

    var style: PromptStyle { PromptStyle.with(id: styleID) }

    var trimmedPrompt: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What the model actually receives. With {a|b} choices in the description this is the first
    /// combination; a batch gives every image its own (see `generate`).
    var effectivePrompt: String { style.apply(to: PromptVariants.resolve(trimmedPrompt, combination: 0)) }

    /// How many different descriptions the {a|b} choices make (1 = no choices)
    var variationCount: Int { PromptVariants.combinationCount(trimmedPrompt) }

    var effectiveNegativePrompt: String {
        [negativePrompt.trimmingCharacters(in: .whitespacesAndNewlines), style.negative]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    var seed: UInt32? { UInt32(seedText.trimmingCharacters(in: .whitespaces)) }

    var canGenerate: Bool {
        generator.loadedModel != nil && !generator.isBusy && !isRunning && !trimmedPrompt.isEmpty
    }

    /// A model is being loaded right now (none is ready yet, but one is on its way).
    var isModelLoading: Bool { generator.loadedModel == nil && generator.isBusy }

    var selectedResult: GeneratedImage? {
        results.first { $0.id == selectedResultID } ?? results.last
    }

    var capabilities: ModelCapabilities? { generator.loadedModel?.capabilities }

    /// The ControlNet that will actually be used: chosen, present in this model, and with a guide picture
    var activeControlNet: String? {
        guard let name = controlNetName, guideImage != nil, capabilities?.controlNets.contains(name) == true else { return nil }
        return name
    }

    var usesMultilingual: Bool {
        multilingual && capabilities?.supportsMultilingual == true && capabilities?.family != .sdxl
    }

    /// Rebuilds the pipeline if the ControlNet or text encoder choice no longer matches what's loaded
    private func preparePipeline() async throws {
        guard generator.loadedModel != nil else { return }
        let wanted = activeControlNet.map { [$0] } ?? []
        let loaded = generator.loadedOptions
        if loaded?.controlNets != wanted || loaded?.multilingual != usesMultilingual
            || (usesMultilingual && loaded?.script != promptScript) {
            try await generator.reconfigure(controlNet: activeControlNet, multilingual: usesMultilingual, script: promptScript)
        }
    }

    var hasBaseImageProblem: Bool {
        baseImage != nil && generator.loadedModel != nil && !generator.supportsImageToImage
    }

    // MARK: Generate

    /// Makes `batchCount` images one after another. A fixed seed counts up so every image differs.
    /// {a|b} choices in the description give each image the next combination.
    func generate(count: Int? = nil) async {
        guard canGenerate else { return }
        let total = count ?? batchCount
        isRunning = true
        stopRequested = false
        results = []
        selectedResultID = nil
        errorMessage = nil
        prompts.remember(trimmedPrompt)
        donateToSiri()
        defer {
            isRunning = false
            batchPosition = 0
        }

        do {
            try await preparePipeline()
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        let startSeed = seed
        // {a|b} choices: with a random seed the batch starts at a random combination, with a fixed seed at the first
        let firstVariation = startSeed == nil ? Int.random(in: 0..<PromptVariants.countLimit) : 0
        let livePreview = defaults.bool(forKey: SettingsKey.livePreview)
        let autoSave = defaults.object(forKey: SettingsKey.autoSave) as? Bool ?? true

        for index in 0..<total {
            if stopRequested { break }
            batchPosition = index + 1
            let request = batchRequest(at: index, startSeed: startSeed, firstVariation: firstVariation, livePreview: livePreview)
            do {
                var result = try await generator.generate(request)
                if autoSave { result.savedURL = try? gallery.save(result) }
                results.append(result)
                selectedResultID = result.id
                // Remember the seed when locked, so the next run repeats it
                if lockSeed, startSeed == nil { seedText = String(result.seed) }
            } catch GeneratorError.cancelled {
                break
            } catch {
                errorMessage = error.localizedDescription
                break
            }
        }
        if !results.isEmpty { finishedCount += 1 }
    }

    /// What image number `index` (0-based) of a batch is made from, with the settings as they are right now.
    /// `startSeed` is the fixed seed, if there is one; `firstVariation` is where the batch starts in the
    /// description's {a|b} combinations, each image taking the next.
    func batchRequest(at index: Int, startSeed: UInt32?, firstVariation: Int, livePreview: Bool = false) -> GenerationRequest {
        let variations = variationCount
        let described = PromptVariants.resolve(trimmedPrompt, combination: firstVariation + index)
        return GenerationRequest(
            prompt: style.apply(to: described),
            negativePrompt: effectiveNegativePrompt,
            steps: steps,
            guidance: Float(guidance),
            // Every combination is tried on the same fixed seed, so the options can be compared; the seed
            // counts up once all of them have had their turn (without choices, that is after every image)
            seed: startSeed.map { $0 &+ UInt32(index / variations) },
            startingImage: baseImage,
            strength: Float(strength),
            sampler: sampler,
            rng: rng,
            userPrompt: described,
            styleID: styleID,
            livePreview: livePreview,
            controlNetImage: activeControlNet == nil ? nil : guideImage,
            controlNetName: activeControlNet,
            refinerStart: (useRefiner && capabilities?.hasRefiner == true) ? Float(refinerStart) : 1
        )
    }

    /// For Siri and Shortcuts: the app may have just launched, so wait (up to 10 minutes) for the
    /// model to finish loading, then generate
    func generateWhenReady() async {
        for _ in 0..<1200 {
            if canGenerate { break }
            // Nothing to wait for if no model is loaded or loading
            if generator.loadedModel == nil, !generator.isBusy, catalogScanned() { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        guard canGenerate else {
            if generator.loadedModel == nil {
                errorMessage = String(localized: "Pick a model first.")
            }
            return
        }
        await generate()
    }

    /// Set by the model catalog once it has looked for models, so the wait above can give up early
    @ObservationIgnored var catalogScanned: @MainActor () -> Bool = { false }

    /// Tells the system what was just made, so Siri and Spotlight can suggest it again
    private func donateToSiri() {
        let intent = CreateImageIntent()
        intent.prompt = trimmedPrompt
        intent.style = ImageStyleAppEnum(rawValue: styleID) ?? .none
        intent.count = batchCount
        Task.detached(priority: .background) {
            _ = try? await IntentDonationManager.shared.donate(intent: intent)
        }
    }

    func stop() {
        stopRequested = true
        generator.stop()
    }

    /// Same settings, fresh random seeds
    func variations(of result: GeneratedImage) async {
        let previousSeed = seedText
        let previousLock = lockSeed
        seedText = ""
        lockSeed = false
        await generate(count: max(batchCount, 2))
        seedText = previousSeed
        lockSeed = previousLock
    }

    /// Saves a result that wasn't saved automatically
    func save(_ result: GeneratedImage) {
        guard result.savedURL == nil, let index = results.firstIndex(where: { $0.id == result.id }) else { return }
        do {
            results[index].savedURL = try gallery.save(result)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Loading settings back in

    func reuseSeed(_ seed: UInt32) {
        seedText = String(seed)
    }

    func randomizeSeed() {
        seedText = ""
        lockSeed = false
    }

    func useAsBase(_ image: CGImage) {
        do {
            baseImage = try BaseImage.load(from: image)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Fills Create with everything an existing image was made with
    func remix(_ metadata: ImageMetadata, image: CGImage? = nil, asBase: Bool = false) {
        if let userPrompt = metadata.userPrompt {
            prompt = userPrompt
            styleID = metadata.styleID ?? PromptStyle.none.id
        } else if let full = metadata.prompt {
            prompt = full
            styleID = PromptStyle.none.id
        }
        if let negative = metadata.negativePrompt {
            // Our sidecars store the negative with the style's words appended; strip them back off
            let styleNegative = PromptStyle.with(id: styleID).negative
            if !styleNegative.isEmpty, negative.hasSuffix(", " + styleNegative) {
                negativePrompt = String(negative.dropLast(styleNegative.count + 2))
            } else {
                negativePrompt = negative
            }
        }
        if let steps = metadata.steps { self.steps = min(max(steps, 5), 60) }
        if let guidance = metadata.guidance { self.guidance = min(max(guidance, 1), 15) }
        if let seed = metadata.seed { seedText = String(seed) }
        sampler = SamplerOption(metadataName: metadata.sampler)
        if let strength = metadata.strength { self.strength = strength }
        if asBase, let image { useAsBase(image) }
    }

    /// Fills Create from the settings saved with a picture: its JSON sidecar, or the text Stable Diffusion
    /// tools (this app included) write inside the PNG itself
    func loadSettings(fromPictureAt url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let metadata = ImageMetadata.read(forImageAt: url) else {
            errorMessage = String(localized: "This picture has no saved settings. Only PNG files made by Stable Diffusion apps carry them.")
            return
        }
        remix(metadata)
    }

    func resetAdvanced() {
        negativePrompt = DefaultValue.negativePrompt
        steps = DefaultValue.steps
        guidance = DefaultValue.guidance
        strength = DefaultValue.strength
        sampler = .dpmpp
        rng = .numpy
        batchCount = 1
        lockSeed = false
        seedText = ""
        useRefiner = true
        refinerStart = 0.8
    }
}
