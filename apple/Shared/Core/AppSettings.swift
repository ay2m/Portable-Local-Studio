import SwiftUI
import CoreML
import StableDiffusion

/// The app's name and version, in one place so the rename only ever happens here
enum Brand {
    static let name = "Underss"

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}

/// UserDefaults keys. Older keys ("create.*", "remote.address", "mac.*") are kept so nothing resets on update.
enum SettingsKey {
    static let lastModel = "create.lastModel"
    static let prompt = "create.prompt"
    static let negativePrompt = "create.negativePrompt"
    static let steps = "create.steps"
    static let guidance = "create.guidance"
    static let strength = "create.strength"
    static let sampler = "create.sampler"
    static let rng = "create.rng"
    static let style = "create.style"
    static let batchCount = "create.batchCount"
    static let lockSeed = "create.lockSeed"
    static let seed = "create.seed"
    static let controlNet = "create.controlNet"
    static let useRefiner = "create.useRefiner"
    static let refinerStart = "create.refinerStart"
    static let multilingual = "create.multilingual"
    static let promptScript = "create.promptScript"

    static let computeUnits = "settings.computeUnits"
    static let livePreview = "settings.livePreview"
    static let autoLoadModel = "settings.autoLoadModel"
    static let feedbackOnFinish = "settings.feedbackOnFinish"
    static let autoSave = "settings.autoSave"

    static let promptHistory = "prompts.history"
    static let showMaturePrompts = "prompts.showMature"
    static let adaptPrompts = "prompts.adapt"
    static let savedPrompts = "prompts.saved"
    static let catalogFavorites = "prompts.catalogFavorites"
    static let catalogRecent = "prompts.catalogRecent"
    static let favorites = "gallery.favorites"
    static let gallerySort = "gallery.sort"
    static let galleryGridSize = "gallery.gridSize"

    static let remoteAddress = "remote.address"
    static let remoteRecents = "remote.recents"
}

enum DefaultValue {
    static let negativePrompt = "blurry, low quality, deformed, watermark, text"
    static let steps = 20
    static let guidance = 7.0
    static let strength = 0.7
}

/// Which chips Core ML may run the model on
enum ComputeUnitsOption: String, CaseIterable, Identifiable {
    case neuralEngine, gpu, all, cpu

    var id: String { rawValue }

    var mlComputeUnits: MLComputeUnits {
        switch self {
        case .neuralEngine: return .cpuAndNeuralEngine
        case .gpu: return .cpuAndGPU
        case .all: return .all
        case .cpu: return .cpuOnly
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .neuralEngine: return "Neural Engine"
        case .gpu: return "GPU"
        case .all: return "All (automatic)"
        case .cpu: return "CPU only"
        }
    }

    var detail: LocalizedStringKey {
        switch self {
        case .neuralEngine: return "Fastest and coolest on most iPhones, iPads and Apple silicon Macs. Recommended."
        case .gpu: return "Can be faster on Macs with a large GPU. Uses more power."
        case .all: return "Lets Core ML decide. The first load can take longer."
        case .cpu: return "Slowest, but works everywhere. Useful for troubleshooting."
        }
    }

    static var current: ComputeUnitsOption {
        ComputeUnitsOption(rawValue: UserDefaults.standard.string(forKey: SettingsKey.computeUnits) ?? "") ?? .neuralEngine
    }
}

/// The denoising method
enum SamplerOption: String, CaseIterable, Identifiable {
    case dpmpp, dpmppKarras, pndm

    var id: String { rawValue }

    var scheduler: StableDiffusionScheduler {
        switch self {
        case .dpmpp, .dpmppKarras: return .dpmSolverMultistepScheduler
        case .pndm: return .pndmScheduler
        }
    }

    /// Karras spacing puts more of the steps at the end, where fine detail is formed
    var timestepSpacing: TimeStepSpacing {
        self == .dpmppKarras ? .karras : .linspace
    }

    var title: LocalizedStringKey {
        switch self {
        case .dpmpp: return "DPM++ 2M (fast, recommended)"
        case .dpmppKarras: return "DPM++ 2M Karras (sharper detail)"
        case .pndm: return "PNDM (classic, needs 40+ steps)"
        }
    }

    /// Name written into the image's metadata (same names the web studio uses)
    var metadataName: String {
        switch self {
        case .dpmpp: return "dpm++2m"
        case .dpmppKarras: return "dpm++2m_karras"
        case .pndm: return "pndm"
        }
    }

    var displayName: String {
        switch self {
        case .dpmpp: return "DPM++ 2M"
        case .dpmppKarras: return "DPM++ 2M Karras"
        case .pndm: return "PNDM"
        }
    }

    init(metadataName: String?) {
        self = Self.allCases.first { $0.metadataName == metadataName } ?? .dpmpp
    }
}

/// The writing system for Apple's multilingual text encoder (only for models that include its projection)
enum PromptScriptOption: String, CaseIterable, Identifiable {
    case latin, cyrillic, cjk

    var id: String { rawValue }

    var script: Script {
        switch self {
        case .latin: return .latin
        case .cyrillic: return .cyrillic
        case .cjk: return .cjk
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .latin: return "Latin (French, Spanish, German…)"
        case .cyrillic: return "Cyrillic (Russian, Ukrainian…)"
        case .cjk: return "Chinese, Japanese, Korean"
        }
    }
}

/// The random number generator that turns a seed into noise. Torch matches seeds from PC tools.
enum RNGOption: String, CaseIterable, Identifiable {
    case numpy, torch, nvidia

    var id: String { rawValue }

    var rng: StableDiffusionRNG {
        switch self {
        case .numpy: return .numpyRNG
        case .torch: return .torchRNG
        case .nvidia: return .nvidiaRNG
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .numpy: return "Core ML (default)"
        case .torch: return "PyTorch CPU"
        case .nvidia: return "NVIDIA GPU"
        }
    }
}

/// How many steps to use, as friendly choices
enum QualityPreset: Int, CaseIterable, Identifiable {
    case fast = 12, balanced = 20, detailed = 32

    var id: Int { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .fast: return "Fast"
        case .balanced: return "Balanced"
        case .detailed: return "Detailed"
        }
    }

    var symbol: String {
        switch self {
        case .fast: return "hare"
        case .balanced: return "scalemass"
        case .detailed: return "wand.and.stars"
        }
    }
}
