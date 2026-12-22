import XCTest
@testable import Underss

@MainActor
final class GalleryFilterTests: XCTestCase {
    private func item(_ name: String, _ json: [String: Any]?) -> GalleryStore.Item {
        GalleryStore.Item(url: URL(fileURLWithPath: "/tmp/\(name).png"), date: .distantPast, sizeBytes: 1,
                          metadata: json.map { ImageMetadata(json: $0) })
    }

    private var items: [GalleryStore.Item] {
        [
            item("text", ["mode": "txt2img", "model": "sd-v1-5", "style": "photo"]),
            item("picture", ["mode": "img2img", "model": "Dreamshaper", "style": "anime"]),
            item("upscaled", ["mode": "img2img", "model": "sd-v1-5", "style": "photo", "edit": "upscale"]),
            item("studio", ["model": "sd-v1-5"]),
            item("bare", nil),
        ]
    }

    private func names(_ filter: GalleryStore.Filter) -> [String] {
        items.filter { filter.matches($0) }.map { $0.url.deletingPathExtension().lastPathComponent }
    }

    func testKindComesFromTheSavedDetails() {
        XCTAssertEqual(items.map(\.kind), [.textToImage, .imageToImage, .enhanced, .textToImage, nil])
    }

    func testAnEmptyFilterShowsEverything() {
        let filter = GalleryStore.Filter()
        XCTAssertFalse(filter.isActive)
        XCTAssertEqual(names(filter).count, items.count)
    }

    func testFilterByKind() {
        XCTAssertEqual(names(.init(kind: .textToImage)), ["text", "studio"])
        XCTAssertEqual(names(.init(kind: .imageToImage)), ["picture"], "an enhanced picture is not listed under its original kind")
        XCTAssertEqual(names(.init(kind: .enhanced)), ["upscaled"])
    }

    func testFilterByModelAndStyle() {
        XCTAssertEqual(names(.init(model: "sd-v1-5")), ["text", "upscaled", "studio"])
        XCTAssertEqual(names(.init(styleID: "photo")), ["text", "upscaled"])
        XCTAssertEqual(names(.init(kind: .textToImage, model: "sd-v1-5", styleID: "photo")), ["text"])
        XCTAssertEqual(names(.init(model: "missing")), [])
        XCTAssertTrue(GalleryStore.Filter(styleID: "photo").isActive)
    }

    func testModelsAndStylesInUse() {
        XCTAssertEqual(GalleryStore.models(in: items), ["Dreamshaper", "sd-v1-5"])
        XCTAssertEqual(GalleryStore.styles(in: items), ["photo", "anime"], "styles keep the order of the Create screen's chips")
        XCTAssertEqual(GalleryStore.models(in: []), [])
        XCTAssertEqual(GalleryStore.styles(in: []), [])
    }

    func testTheStoreAppliesTheFilterWithSearchAndFavorites() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("filter-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let gallery = GalleryStore(directory: directory)
        let image = ImageParametersTests.tinyImage()

        var fromText = GenerationRequest(prompt: "a falcon", seed: 1)
        fromText.styleID = "photo"
        var fromPicture = GenerationRequest(prompt: "a falcon, painted", seed: 2)
        fromPicture.startingImage = image
        try gallery.save(GeneratedImage(image: image, request: fromText, seed: 1, modelName: "model-a", duration: 1))
        try gallery.save(GeneratedImage(image: image, request: fromPicture, seed: 2, modelName: "model-b", duration: 1))

        func count(_ filter: GalleryStore.Filter, search: String = "") -> Int {
            gallery.filtered(search: search, favoritesOnly: false, sort: .newest, filter: filter).count
        }
        XCTAssertEqual(count(.init()), 2)
        XCTAssertEqual(count(.init(kind: .imageToImage)), 1)
        XCTAssertEqual(count(.init(model: "model-a")), 1)
        XCTAssertEqual(count(.init(styleID: "photo")), 1)
        XCTAssertEqual(count(.init(kind: .imageToImage), search: "painted"), 1)
        XCTAssertEqual(count(.init(kind: .textToImage), search: "painted"), 0)
        XCTAssertEqual(gallery.modelsInUse, ["model-a", "model-b"])
        XCTAssertEqual(gallery.stylesInUse, ["photo"])
    }

    func testModelFolderNamesAreShownTheWayTheModelMenuShowsThem() {
        XCTAssertEqual(StudioModel.displayName(forFolder: "cyberrealistic-6bit.coreml"), "Cyberrealistic 6bit")
        XCTAssertEqual(StudioModel.displayName(forFolder: "coreml-stable-diffusion-v1-5-palettized_split_einsum_v2_compiled"), "Stable Diffusion v1.5")
    }
}
