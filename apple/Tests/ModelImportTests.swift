import XCTest
@testable import Underss

final class ModelImportTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("import-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func touch(_ name: String) throws {
        try Data().write(to: dir.appendingPathComponent(name))
    }

    private func makeFolder(_ path: String) throws {
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(path, isDirectory: true), withIntermediateDirectories: true)
    }

    func testImportableItemsFindsZipsAndSkipsSafetensors() throws {
        try touch("a.zip")
        try touch("b.safetensors")
        try makeFolder("notes")
        let items = ModelLibrary.importableItems(in: dir)
        XCTAssertEqual(items.map(\.lastPathComponent), ["a.zip"])
    }

    func testImportableItemsFindsCoreMLFolder() throws {
        for sub in ["TextEncoder.mlmodelc", "VAEDecoder.mlmodelc", "Unet.mlmodelc"] { try makeFolder("model/\(sub)") }
        try Data().write(to: dir.appendingPathComponent("model/vocab.json"))
        try Data().write(to: dir.appendingPathComponent("model/merges.txt"))
        let items = ModelLibrary.importableItems(in: dir)
        XCTAssertEqual(items.map(\.lastPathComponent), ["model"])
    }

    func testImportableItemsIsCaseInsensitiveAndSorted() throws {
        try touch("b.ZIP")
        try touch("a.zip")
        XCTAssertEqual(ModelLibrary.importableItems(in: dir).map(\.lastPathComponent), ["a.zip", "b.ZIP"])
    }

    func testImportableItemsOnMissingDirectoryIsEmpty() {
        XCTAssertTrue(ModelLibrary.importableItems(in: dir.appendingPathComponent("nope")).isEmpty)
    }
}

@MainActor
final class ModelImportAllTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("importall-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private struct Boom: LocalizedError { var errorDescription: String? { "boom" } }

    func testImportAllSkipsExistingAndCollectsOtherErrors() async throws {
        for name in ["a.zip", "b.zip", "c.zip"] { try Data().write(to: dir.appendingPathComponent(name)) }
        let defaults = UserDefaults(suiteName: "importall-\(UUID().uuidString)")!
        let catalog = ModelCatalog(generator: ImageGenerator(), defaults: defaults)
        var seen: [String] = []
        await catalog.importAll(from: dir, autoLoad: false) { url in
            seen.append(url.lastPathComponent)
            switch url.lastPathComponent {
            case "a.zip": throw ModelLibraryError.alreadyExists("a")
            case "b.zip": throw Boom()
            default: return StudioModel(url: url, source: .imported, sizeBytes: 0)
            }
        }
        XCTAssertEqual(seen, ["a.zip", "b.zip", "c.zip"])
        XCTAssertEqual(catalog.errorMessage, "b.zip: boom")
        XCTAssertFalse(catalog.isImporting)
    }

    func testImportAllOnlyAlreadyExistingReportsNoError() async throws {
        try Data().write(to: dir.appendingPathComponent("a.zip"))
        let defaults = UserDefaults(suiteName: "importall-\(UUID().uuidString)")!
        let catalog = ModelCatalog(generator: ImageGenerator(), defaults: defaults)
        await catalog.importAll(from: dir, autoLoad: false) { _ in throw ModelLibraryError.alreadyExists("a") }
        XCTAssertNil(catalog.errorMessage)
    }
}
