import Foundation
import Observation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// "Magic prompt": turns a rough idea, in any language the on-device model supports (Arabic included),
/// into a detailed English Stable Diffusion prompt with Apple Intelligence. Runs entirely on device.
@MainActor
@Observable
final class PromptEnhancer {
    struct Result {
        var prompt: String
        var negativePrompt: String
        var styleID: String?
    }

    private(set) var isWorking = false
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Apple Intelligence is on, the model is downloaded, and the device supports it
    var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            return SystemLanguageModel.default.availability == .available
        }
        #endif
        return false
    }

    /// Streams the rewritten prompt through `onUpdate` as it is written, then delivers the final result
    func enhance(_ idea: String, onUpdate: @escaping (Result) -> Void, onError: @escaping (String) -> Void) {
        let trimmed = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isWorking else { return }
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, macOS 26.0, *) else { return }
        isWorking = true
        task = Task {
            defer { isWorking = false }
            do {
                // The person's text only ever goes in the prompt, never in the instructions
                let session = LanguageModelSession(instructions: Self.instructions)
                for try await snapshot in session.streamResponse(to: trimmed, generating: ImagePromptDraft.self) {
                    guard let prompt = snapshot.content.prompt, !prompt.isEmpty else { continue }
                    onUpdate(Result(
                        prompt: prompt,
                        negativePrompt: snapshot.content.negativePrompt ?? "",
                        styleID: snapshot.content.style?.styleID
                    ))
                }
            } catch is CancellationError {
                // Stopped on purpose
            } catch {
                onError(Self.message(for: error))
            }
        }
        #endif
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, macOS 26.0, *)
    private static var instructions: Instructions {
        Instructions {
            """
            You are an expert prompt writer for Stable Diffusion image generation. \
            The user describes an image idea, sometimes briefly and sometimes in Arabic or another language. \
            Rewrite it as one vivid, concrete prompt in English: the main subject first, then the setting, \
            lighting, mood, camera or art medium, and a few quality words. Keep every detail the user asked for \
            and do not add people, text or logos they did not mention. Pick the style that fits best.
            """
        }
    }

    @available(iOS 26.0, macOS 26.0, *)
    private static func message(for error: Error) -> String {
        if #available(iOS 27.0, macOS 27.0, *), let error = error as? LanguageModelError {
            switch error {
            case .contextSizeExceeded: return String(localized: "That idea is too long. Try a shorter one.")
            case .guardrailViolation, .refusal: return String(localized: "Apple Intelligence can't help with this idea. Try describing it differently.")
            case .rateLimited: return String(localized: "Apple Intelligence is busy. Try again in a moment.")
            case .unsupportedLanguageOrLocale: return String(localized: "Apple Intelligence doesn't support this language yet. Try English.")
            default: return error.localizedDescription
            }
        }
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize: return String(localized: "That idea is too long. Try a shorter one.")
            case .guardrailViolation, .refusal: return String(localized: "Apple Intelligence can't help with this idea. Try describing it differently.")
            case .rateLimited: return String(localized: "Apple Intelligence is busy. Try again in a moment.")
            case .unsupportedLanguageOrLocale: return String(localized: "Apple Intelligence doesn't support this language yet. Try English.")
            default: return error.localizedDescription
            }
        }
        return error.localizedDescription
    }
    #endif
}

#if canImport(FoundationModels)
/// What the model fills in. Property names and order guide it: prompt first, then what to avoid, then the look.
@available(iOS 26.0, macOS 26.0, *)
@Generable
struct ImagePromptDraft {
    @Guide(description: "The image prompt in English as comma-separated phrases, under 60 words")
    let prompt: String
    @Guide(description: "A few English comma-separated things to avoid, such as blurry or extra fingers")
    let negativePrompt: String
    let style: ImageStyleChoice
}

/// The app's styles, as a fixed set the model must choose from
@available(iOS 26.0, macOS 26.0, *)
@Generable
enum ImageStyleChoice {
    case noStyle, photo, cinematic, portrait, anime, oilPainting, watercolor, render3D, fantasy, pixelArt
    case lineArt, isometric, clay, sticker, neon, retroPoster, polaroid, lowPoly

    var styleID: String {
        switch self {
        case .noStyle: return "none"
        case .photo: return "photo"
        case .cinematic: return "cinematic"
        case .portrait: return "portrait"
        case .anime: return "anime"
        case .oilPainting: return "oil"
        case .watercolor: return "watercolor"
        case .render3D: return "render"
        case .fantasy: return "fantasy"
        case .pixelArt: return "pixel"
        case .lineArt: return "line"
        case .isometric: return "isometric"
        case .clay: return "clay"
        case .sticker: return "sticker"
        case .neon: return "neon"
        case .retroPoster: return "poster"
        case .polaroid: return "polaroid"
        case .lowPoly: return "lowpoly"
        }
    }
}
#endif
