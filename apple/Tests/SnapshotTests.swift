import XCTest
import SwiftUI
import AppKit
@testable import Underss

/// Renders real screens to PNGs (English LTR and Arabic RTL) so they can be looked at.
/// Output goes to `$SNAPSHOT_DIR` (default: `NSTemporaryDirectory()/underss-snapshots`), never into the repo.
/// Views are hosted in an off-screen window because `ImageRenderer` draws AppKit-backed controls (List, Form, TextField) as placeholders.
/// Note: `.environment(\.locale)` localizes `Text("…")` literals; strings built with `String(localized:)` use the process language instead.
@MainActor
final class SnapshotTests: XCTestCase {
    struct Variant { let name: String; let locale: Locale; let direction: LayoutDirection }
    static let variants = [
        Variant(name: "en", locale: Locale(identifier: "en"), direction: .leftToRight),
        Variant(name: "ar", locale: Locale(identifier: "ar"), direction: .rightToLeft),
    ]

    // Isolated state created by the tests, removed in tearDown so nothing accumulates between runs.
    private static var suiteNames: [String] = []
    private static var tempDirectories: [URL] = []
    private var savedMature: Any?

    static func makeSuite() -> UserDefaults {
        let name = "underss.snapshot.\(UUID().uuidString)"
        suiteNames.append(name)
        return UserDefaults(suiteName: name)!
    }

    override func setUp() {
        super.setUp()
        // Tests that read `.standard` (settings sections, the real browser sheet) must never show a developer's mature setting.
        savedMature = UserDefaults.standard.object(forKey: SettingsKey.showMaturePrompts)
        UserDefaults.standard.set(false, forKey: SettingsKey.showMaturePrompts)
    }

    override func tearDown() {
        if let savedMature {
            UserDefaults.standard.set(savedMature, forKey: SettingsKey.showMaturePrompts)
        } else {
            UserDefaults.standard.removeObject(forKey: SettingsKey.showMaturePrompts)
        }
        for name in Self.suiteNames { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        Self.suiteNames.removeAll()
        for dir in Self.tempDirectories { try? FileManager.default.removeItem(at: dir) }
        Self.tempDirectories.removeAll()
        super.tearDown()
    }

    static var outputDirectory: URL {
        let path = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("underss-snapshots")
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Hosts `view` in an off-screen window and returns PNG data.
    func renderPNG<V: View>(_ view: V, size: CGSize, locale: Locale, layoutDirection: LayoutDirection, dark: Bool = false, chrome: Bool = false, wait: TimeInterval = 0.5) -> Data? {
        let root = view
            .environment(\.locale, locale)
            .environment(\.layoutDirection, layoutDirection)
            .frame(width: size.width, height: size.height)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(wait))
        host.layoutSubtreeIfNeeded()
        // `chrome` captures the whole window (title bar and toolbar), not only the content view
        let target: NSView = chrome ? (window.contentView?.superview ?? host) : host
        guard let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) else { return nil }
        target.cacheDisplay(in: target.bounds, to: rep)
        window.orderOut(nil)
        return rep.representation(using: .png, properties: [:])
    }

    /// Renders one view for every variant, writes the PNGs and asserts they are real captures.
    func snapshot<V: View>(_ name: String, size: CGSize = CGSize(width: 600, height: 700), dark: Bool = false, chrome: Bool = false, wait: TimeInterval = 0.5,
                           file: StaticString = #filePath, line: UInt = #line,
                           @ViewBuilder _ content: () -> V) throws {
        try FileManager.default.createDirectory(at: Self.outputDirectory, withIntermediateDirectories: true)
        for variant in Self.variants {
            let data = try XCTUnwrap(renderPNG(content(), size: size, locale: variant.locale, layoutDirection: variant.direction, dark: dark, chrome: chrome, wait: wait),
                                     "\(name)-\(variant.name): no image", file: file, line: line)
            let url = Self.outputDirectory.appendingPathComponent("\(name)-\(variant.name).png")
            try data.write(to: url)
            XCTAssertGreaterThan(data.count, 5_000, "\(name)-\(variant.name) is suspiciously small", file: file, line: line)
            XCTAssertFalse(Self.isFlat(data), "\(name)-\(variant.name) is a single flat color", file: file, line: line)
        }
    }

    /// True when the image is (nearly) one color, which means a blank capture. Downsamples into a 64x64 RGBA buffer and checks the spread.
    static func isFlat(_ png: Data) -> Bool {
        guard let rep = NSBitmapImageRep(data: png), let cg = rep.cgImage else { return true }
        let n = 64
        var pixels = [UInt8](repeating: 0, count: n * n * 4)
        let drew = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .none
            // captures of views without an opaque background are transparent; composite on white
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: n, height: n))
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard drew else { return true }
        var lo = 255, hi = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let v = (Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2])) / 3
            lo = min(lo, v); hi = max(hi, v)
        }
        return hi - lo < 8
    }

    // MARK: Fixtures

    static let samplePrompts: [CatalogPrompt] = {
        let long = (1...40).map { "highly detailed ornate element \($0)" }.joined(separator: ", ")
        return [
            CatalogPrompt(id: 101, text: "portrait of an old fisherman, weathered face, soft window light, 85mm, shallow depth of field", isMature: false),
            CatalogPrompt(id: 102, text: "score_9, score_8_up, score_7_up, source_anime, rating_safe, 1girl, <lora:sparkle_style:0.8>, (red hair:1.3), school uniform, cherry blossoms", isMature: false),
            CatalogPrompt(id: 103, text: "score_9, score_8_up, score_7_up, source_pony, rating_explicit", isMature: false),
            CatalogPrompt(id: 104, text: "misty mountain landscape at sunrise, volumetric fog, pine forest, golden hour", isMature: false),
            CatalogPrompt(id: 105, text: "cozy cabin interior, warm lights, snow outside, cinematic", isMature: false),
            CatalogPrompt(id: 106, text: "a dragon perched on a ruined castle, epic fantasy, dramatic sky, detailed scales", isMature: false),
            CatalogPrompt(id: 107, text: "nsfw, boudoir portrait, soft lighting, lace, studio", isMature: true),
            CatalogPrompt(id: 108, text: "cyberpunk city street at night, neon signs, rain reflections, sci-fi, flying cars", isMature: false),
            CatalogPrompt(id: 109, text: "a bowl of ramen, steam rising, chopsticks, food photography, macro", isMature: false),
            CatalogPrompt(id: 110, text: long, isMature: false),
            CatalogPrompt(id: 111, text: "a fluffy corgi puppy playing in autumn leaves, cute animal, bokeh", isMature: false),
            CatalogPrompt(id: 112, text: "modern minimalist architecture, concrete and glass villa, blue hour", isMature: false),
        ]
    }()

    func makeBrowserModel(mature: Bool = false) -> PromptBrowserModel {
        let defaults = Self.makeSuite()
        defaults.set([102, 106], forKey: SettingsKey.catalogFavorites)
        defaults.set(mature, forKey: SettingsKey.showMaturePrompts)
        return PromptBrowserModel(catalog: PromptCatalog(entries: Self.samplePrompts), defaults: defaults)
    }

    /// A self-contained environment: a temp gallery folder, no loaded model, default settings.
    @MainActor struct Env {
        let generator = ImageGenerator()
        let gallery: GalleryStore
        let prompts = PromptLibrary()
        let catalog: ModelCatalog
        let session: CreateSession
        let tokenCounter = PromptTokenCounter()
        let router = AppRouter(initial: .create)
        let store: ModelStore
        let enhancer = PromptEnhancer()
        init() {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("underss-snap-gallery-\(UUID().uuidString)")
            SnapshotTests.tempDirectories.append(dir)
            gallery = GalleryStore(directory: dir)
            catalog = ModelCatalog(generator: generator)
            session = CreateSession(generator: generator, gallery: gallery, prompts: prompts)
            store = ModelStore(catalog: catalog)
        }
    }

    private func withEnv<V: View>(_ env: Env, _ view: V) -> some View {
        view
            .environment(env.generator).environment(env.gallery).environment(env.prompts).environment(env.catalog)
            .environment(env.session).environment(env.tokenCounter).environment(env.router).environment(env.store).environment(env.enhancer)
            .tint(Theme.accent)
    }

    // MARK: Prompt browser

    func testBrowserList() throws {
        try snapshot("browser-list") {
            NavigationStack {
                PromptBrowserContent(model: makeBrowserModel(), tokenCount: nil, onUse: { _ in }, onUseAndGenerate: { _ in })
                    .navigationTitle(Text("Browse prompts"))
            }
        }
    }

    func testBrowserListMatureAndFavorites() throws {
        try snapshot("browser-favorites-mature") {
            let model = makeBrowserModel(mature: true)
            model.scope = .favorites
            return NavigationStack {
                PromptBrowserContent(model: model, tokenCount: nil, onUse: { _ in }, onUseAndGenerate: { _ in })
                    .navigationTitle(Text("Browse prompts"))
            }
        }
    }

    func testBrowserEmptyWithChip() throws {
        try snapshot("browser-empty-chip") {
            let model = makeBrowserModel()
            model.category = .food
            model.query = "zzzz"
            model.updateResults()
            return NavigationStack {
                PromptBrowserContent(model: model, tokenCount: nil, onUse: { _ in }, onUseAndGenerate: { _ in })
                    .navigationTitle(Text("Browse prompts"))
            }
        }
    }

    func testBrowserEmptyRecents() throws {
        try snapshot("browser-empty-recent") {
            let model = makeBrowserModel()
            model.scope = .recent
            return NavigationStack {
                PromptBrowserContent(model: model, tokenCount: nil, onUse: { _ in }, onUseAndGenerate: { _ in })
                    .navigationTitle(Text("Browse prompts"))
            }
        }
    }

    func testBrowserDetailPony() throws {
        try snapshot("browser-detail-pony") {
            NavigationStack {
                PromptDetailView(item: Self.samplePrompts[1], model: makeBrowserModel(), tokenCount: nil, onUse: { _ in }, onUseAndGenerate: { _ in })
            }
        }
    }

    func testBrowserDetailAllPonyFallback() throws {
        try snapshot("browser-detail-allpony") {
            NavigationStack {
                PromptDetailView(item: Self.samplePrompts[2], model: makeBrowserModel(), tokenCount: nil, onUse: { _ in }, onUseAndGenerate: { _ in })
            }
        }
    }

    func testBrowserDetailLongMature() throws {
        try snapshot("browser-detail-long") {
            NavigationStack {
                PromptDetailView(item: Self.samplePrompts[9], model: makeBrowserModel(), tokenCount: nil, onUse: { _ in }, onUseAndGenerate: { _ in })
            }
        }
        try snapshot("browser-detail-mature") {
            NavigationStack {
                PromptDetailView(item: Self.samplePrompts[6], model: makeBrowserModel(mature: true), tokenCount: nil, onUse: { _ in }, onUseAndGenerate: { _ in })
            }
        }
    }

    /// The real sheet (bundled catalog, toolbar with Close and Random), captured with its window chrome.
    func testBrowserSheetWithToolbar() throws {
        try snapshot("browser-sheet", size: CGSize(width: 600, height: 640), chrome: true, wait: 4) {
            PromptBrowserView(onUse: { _ in }, onUseAndGenerate: { _ in })
        }
    }

    // MARK: Other screens

    func testWelcome() throws {
        try snapshot("welcome") { WelcomeView(onContinue: {}) }
    }

    func testShareCard() throws {
        let cg = Self.gradientImage()
        try snapshot("sharecard", size: CGSize(width: 1080, height: 1200)) {
            ShareCardView(image: cg, prompt: "a lighthouse on a cliff at sunset, dramatic clouds", styleTitle: "Cinematic")
        }
    }

    func testCreateView() throws {
        let env = Env()
        try snapshot("create", size: CGSize(width: 1000, height: 700)) {
            withEnv(env, CreateView(studioRoot: nil)).defaultAppStorage(Self.makeSuite())
        }
    }

    func testModelsView() throws {
        // Note: ModelsView/ModelStore read `ModelLibrary.importedModelsDirectory`, which creates (and may migrate) the real
        // Application Support models folder. That is production behavior behind a static, so this test cannot avoid it.
        let env = Env()
        try snapshot("models", size: CGSize(width: 1000, height: 700)) { withEnv(env, ModelsView()) }
    }

    func testGalleryView() throws {
        let env = Env()
        try snapshot("gallery", size: CGSize(width: 1000, height: 700)) { withEnv(env, GalleryView()) }
    }

    func testSettingsSections() throws {
        let env = Env()
        try snapshot("settings-create", size: CGSize(width: 600, height: 700)) {
            withEnv(env, Form { GenerationSettingsSection(); PromptSettingsSection() }.formStyle(.grouped))
        }
        try snapshot("settings-about", size: CGSize(width: 600, height: 700)) {
            withEnv(env, Form { StorageSettingsSection(); AboutSection() }.formStyle(.grouped))
        }
    }

    func testModelBarAndCards() throws {
        let env = Env()
        try snapshot("modelbar-cards", size: CGSize(width: 600, height: 700)) {
            withEnv(env, VStack(spacing: 16) {
                ModelBar(isImporting: .constant(false))
                StyleCard()
                BaseImageCard()
                Spacer()
            }.padding())
        }
    }

    /// The Prompt card while the description offers {a|b} choices, with a fixed seed: both hints under the field.
    /// The session gets its own defaults, so the description typed here never reaches the real app's settings.
    func testPromptCardWithVariations() throws {
        let env = Env()
        let defaults = Self.makeSuite()
        let session = CreateSession(generator: env.generator, gallery: env.gallery, prompts: PromptLibrary(defaults: defaults), defaults: defaults)
        session.prompt = "a {red|blue|green} car, {day|night}"
        session.seedText = "42"
        try snapshot("prompt-variations", size: CGSize(width: 600, height: 420)) {
            withEnv(env, PromptCard().environment(session).padding())
        }
    }

    /// A filter that matches some pictures (count and Clear filters above the grid), and one that matches none
    func testGalleryFilters() throws {
        let env = Env()
        let image = Self.gradientImage()
        var styled = GenerationRequest(prompt: "a lighthouse on a cliff at sunset", seed: 1)
        styled.styleID = "photo"
        try env.gallery.save(GeneratedImage(image: image, request: styled, seed: 1, modelName: "sd-v1-5", duration: 1))
        try env.gallery.save(GeneratedImage(image: image, request: GenerationRequest(prompt: "a fox in a snowy forest", seed: 2), seed: 2, modelName: "sd-v1-5", duration: 1))
        try snapshot("gallery-filtered", size: CGSize(width: 1000, height: 500)) {
            withEnv(env, GalleryView(filter: GalleryStore.Filter(styleID: "photo")))
        }
        try snapshot("gallery-filter-empty", size: CGSize(width: 1000, height: 500)) {
            withEnv(env, GalleryView(filter: GalleryStore.Filter(kind: .enhanced)))
        }
    }

    func testStudioSettingsAndRootSkipped() throws {
        throw XCTSkip("MacRootView/MacSettingsView need a live StudioServer (starts a local HTTP server and a WKWebView); not instantiated.")
    }

    static func gradientImage() -> CGImage {
        let w = 512, h = 512
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [CGColor(red: 0.95, green: 0.5, blue: 0.2, alpha: 1), CGColor(red: 0.2, green: 0.1, blue: 0.5, alpha: 1)] as CFArray,
                              locations: [0, 1])!
        ctx.drawLinearGradient(grad, start: .zero, end: CGPoint(x: w, y: h), options: [])
        return ctx.makeImage()!
    }
}
