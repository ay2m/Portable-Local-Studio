import AppIntents

// Siri, Shortcuts, Spotlight and the Action button. Generation needs the model loaded in the app,
// so these intents bring the app forward and start working there.
//
// The intent type names, the style raw values and the phrases below are a published contract:
// saved shortcuts replay them. Add new ones; don't rename or remove shipped ones.

/// The app's styles for Shortcuts. Raw values are the style ids the app stores.
enum ImageStyleAppEnum: String, AppEnum {
    case none, photo, cinematic, portrait, anime, oil, watercolor, render, fantasy, pixel, line, isometric
    case clay, sticker, neon, poster, polaroid, lowpoly

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Style"

    static let caseDisplayRepresentations: [ImageStyleAppEnum: DisplayRepresentation] = [
        .none: "No style",
        .photo: "Photo",
        .cinematic: "Cinematic",
        .portrait: "Portrait",
        .anime: "Anime",
        .oil: "Oil painting",
        .watercolor: "Watercolor",
        .render: "3D render",
        .fantasy: "Fantasy art",
        .pixel: "Pixel art",
        .line: "Line art",
        .isometric: "Isometric",
        .clay: "Clay",
        .sticker: "Sticker",
        .neon: "Neon",
        .poster: "Retro poster",
        .polaroid: "Polaroid",
        .lowpoly: "Low poly",
    ]
}

/// "Create an image in Underss": fills in Create and starts generating
struct CreateImageIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Image"
    static let description = IntentDescription("Creates pictures on this device from your description.")
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Description", requestValueDialog: "What should the picture show?")
    var prompt: String

    @Parameter(title: "Style", default: ImageStyleAppEnum.none)
    var style: ImageStyleAppEnum

    @Parameter(title: "Number of images", default: 1, inclusiveRange: (1, 8))
    var count: Int

    @Dependency private var app: AppEnvironment

    static var parameterSummary: some ParameterSummary {
        Summary("Create \(\.$prompt) in \(\.$style)") {
            \.$count
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let session = app.session
        session.prompt = prompt
        session.styleID = style.rawValue
        session.batchCount = min(max(count, 1), 8)
        app.router.section = .create
        // Generating takes a while; let the intent finish and keep working in the app
        Task { await session.generateWhenReady() }
        return .result(dialog: "Creating your picture.")
    }
}

/// "Surprise me in Underss": a random idea, generated right away
struct SurpriseMeIntent: AppIntent {
    static let title: LocalizedStringResource = "Surprise Me"
    static let description = IntentDescription("Creates a picture from a random idea.")
    static var openAppWhenRun: Bool { true }

    @Dependency private var app: AppEnvironment

    @MainActor
    func perform() async throws -> some IntentResult {
        let session = app.session
        session.prompt = PromptLibrary.surprisePrompt()
        app.router.section = .create
        Task { await session.generateWhenReady() }
        return .result()
    }
}

/// "Create today's idea in Underss"
struct CreateDailyIdeaIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Today's Idea"
    static let description = IntentDescription("Creates a picture from today's idea.")
    static var openAppWhenRun: Bool { true }

    @Dependency private var app: AppEnvironment

    @MainActor
    func perform() async throws -> some IntentResult {
        let session = app.session
        session.prompt = PromptLibrary.dailyIdea
        app.router.section = .create
        Task { await session.generateWhenReady() }
        return .result()
    }
}

/// "Open my Underss gallery"
struct OpenGalleryIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Gallery"
    static let description = IntentDescription("Shows the pictures you've made.")
    static var openAppWhenRun: Bool { true }

    @Dependency private var app: AppEnvironment

    @MainActor
    func perform() async throws -> some IntentResult {
        app.router.section = .gallery
        return .result()
    }
}

struct UnderssShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CreateImageIntent(),
            phrases: [
                "Create an image in \(.applicationName)",
                "Make a picture with \(.applicationName)",
                "Create a \(\.$style) image in \(.applicationName)",
            ],
            shortTitle: "Create Image",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: SurpriseMeIntent(),
            phrases: [
                "Surprise me in \(.applicationName)",
                "Make something random with \(.applicationName)",
            ],
            shortTitle: "Surprise Me",
            systemImageName: "dice"
        )
        AppShortcut(
            intent: CreateDailyIdeaIntent(),
            phrases: [
                "Create today's idea in \(.applicationName)",
            ],
            shortTitle: "Today's Idea",
            systemImageName: "sun.max"
        )
        AppShortcut(
            intent: OpenGalleryIntent(),
            phrases: [
                "Open my \(.applicationName) gallery",
                "Show my pictures in \(.applicationName)",
            ],
            shortTitle: "Open Gallery",
            systemImageName: "photo.on.rectangle.angled"
        )
    }
}
