import XCTest
@testable import Underss

final class ImageParametersTests: XCTestCase {
    private let sample = """
    a lighthouse on a cliff, dramatic clouds
    second line of the prompt
    Negative prompt: blurry, low quality
    Steps: 28, Sampler: DPM++ 2M Karras, CFG scale: 6.5, Seed: 1234567890, Size: 512x768, Model hash: abc123, Model: dreamshaper_8, Lora hashes: "one: aa, two: bb", Version: v1.9
    """

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("parameters-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Parameters text

    func testParsesTheAutomatic1111Layout() throws {
        let metadata = try XCTUnwrap(ImageParameters.parse(sample))
        XCTAssertEqual(metadata.prompt, "a lighthouse on a cliff, dramatic clouds\nsecond line of the prompt")
        XCTAssertEqual(metadata.negativePrompt, "blurry, low quality")
        XCTAssertEqual(metadata.steps, 28)
        XCTAssertEqual(metadata.guidance, 6.5)
        XCTAssertEqual(metadata.seed, 1_234_567_890)
        XCTAssertEqual(metadata.width, 512)
        XCTAssertEqual(metadata.height, 768)
        XCTAssertEqual(metadata.model, "dreamshaper_8", "the quoted value's commas and “Model hash” must not confuse the split")
        XCTAssertEqual(metadata.sampler, SamplerOption.dpmppKarras.metadataName)
        XCTAssertEqual(metadata.source, "embedded")
        XCTAssertFalse(metadata.isImageToImage)
        XCTAssertNil(metadata.userPrompt)
        XCTAssertNil(metadata.styleID)
    }

    func testSeparateScheduleTypeSelectsKarras() throws {
        let metadata = try XCTUnwrap(ImageParameters.parse("a cat\nSteps: 20, Sampler: DPM++ 2M, Schedule type: Karras, CFG scale: 7, Seed: 1, Size: 512x512"))
        XCTAssertEqual(metadata.sampler, SamplerOption.dpmppKarras.metadataName)
        let plain = try XCTUnwrap(ImageParameters.parse("a cat\nSteps: 20, Sampler: DPM++ 2M, CFG scale: 7"))
        XCTAssertEqual(plain.sampler, SamplerOption.dpmpp.metadataName)
    }

    func testASamplerTheAppDoesNotHaveKeepsItsName() throws {
        let metadata = try XCTUnwrap(ImageParameters.parse("a cat\nSteps: 20, Sampler: Euler a, CFG scale: 7"))
        XCTAssertEqual(metadata.sampler, "Euler a")
        XCTAssertEqual(SamplerOption(metadataName: metadata.sampler), .dpmpp, "remixing falls back to the default sampler")
    }

    func testDenoisingStrengthMeansImageToImage() throws {
        let metadata = try XCTUnwrap(ImageParameters.parse("a cat\nSteps: 20, Sampler: PNDM, Denoising strength: 0.55"))
        XCTAssertTrue(metadata.isImageToImage)
        XCTAssertEqual(metadata.strength, 0.55)
        XCTAssertEqual(metadata.sampler, SamplerOption.pndm.metadataName)
    }

    func testNegativePromptMayRunOverSeveralLinesAndPromptMayBeMissing() throws {
        let metadata = try XCTUnwrap(ImageParameters.parse("Negative prompt: blurry,\nextra fingers\nSteps: 20"))
        XCTAssertNil(metadata.prompt)
        XCTAssertEqual(metadata.negativePrompt, "blurry,\nextra fingers")
        XCTAssertEqual(metadata.steps, 20)
    }

    func testOrdinaryDescriptionsAreNotParameters() {
        XCTAssertNil(ImageParameters.parse("A photo of my cat"))
        XCTAssertNil(ImageParameters.parse(""))
    }

    func testBadNumbersAreIgnoredInsteadOfTrapping() throws {
        let metadata = try XCTUnwrap(ImageParameters.parse("a cat\nSteps: nan, Sampler: PNDM, CFG scale: inf, Seed: -5, Size: 1e300x512, Denoising strength: nan"))
        XCTAssertNil(metadata.steps)
        XCTAssertNil(metadata.guidance)
        XCTAssertNil(metadata.seed)
        XCTAssertNil(metadata.width)
        XCTAssertNil(metadata.strength)
        XCTAssertEqual(metadata.prompt, "a cat")
    }

    // MARK: PNG chunks

    /// A PNG as far as the chunk reader cares: signature, the given chunks, end marker (checksums aren't read)
    private func png(_ chunks: [(type: String, body: Data)]) -> Data {
        var data = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        for chunk in chunks + [(type: "IEND", body: Data())] {
            let length = UInt32(chunk.body.count)
            data.append(contentsOf: [UInt8(length >> 24 & 0xFF), UInt8(length >> 16 & 0xFF), UInt8(length >> 8 & 0xFF), UInt8(length & 0xFF)])
            data.append(Data(chunk.type.utf8))
            data.append(chunk.body)
            data.append(contentsOf: [0, 0, 0, 0] as [UInt8])
        }
        return data
    }

    /// keyword, a zero byte, the chunk type's own header bytes, then the text
    private func body(_ keyword: String, header: [UInt8] = [], text: Data) -> Data {
        var data = Data(keyword.utf8)
        data.append(0)
        data.append(contentsOf: header)
        data.append(text)
        return data
    }

    /// A zlib stream the way PNG stores compressed text: header, deflate data, checksum (not verified by the reader)
    private func zlibStream(_ text: String) throws -> Data {
        var stream = Data([0x78, 0x9C])
        stream.append(try (Data(text.utf8) as NSData).compressed(using: .zlib) as Data)
        stream.append(contentsOf: [1, 2, 3, 4] as [UInt8])
        return stream
    }

    func testReadsAParametersTextChunk() throws {
        let file = png([(type: "tEXt", body: body("parameters", text: Data(sample.utf8)))])
        XCTAssertEqual(ImageParameters.textChunks(in: file)["parameters"], sample)
        XCTAssertEqual(ImageParameters.metadata(in: file)?.steps, 28)
    }

    func testChunkReadingWorksOnASliceOfLargerData() throws {
        // Data slices keep their parent's indices; the reader must not assume it starts at zero
        let file = png([(type: "tEXt", body: body("parameters", text: Data(sample.utf8)))])
        let padded = Data([9, 9, 9]) + file
        XCTAssertEqual(ImageParameters.metadata(in: padded.dropFirst(3))?.steps, 28)
    }

    func testParametersWinOverDescriptionAndOtherChunksAreSkipped() throws {
        let file = png([
            (type: "IHDR", body: Data(count: 13)),
            (type: "tEXt", body: body("Software", text: Data("Something".utf8))),
            (type: "tEXt", body: body("Description", text: Data("old text\nSteps: 5".utf8))),
            (type: "IDAT", body: Data(count: 40)),
            (type: "tEXt", body: body("parameters", text: Data(sample.utf8))),
        ])
        XCTAssertEqual(ImageParameters.metadata(in: file)?.steps, 28)
    }

    func testReadsInternationalTextChunks() throws {
        let arabic = "قطة على الأريكة\nSteps: 20, Seed: 9"
        // iTXt header: not compressed, method 0, empty language tag, empty translated keyword
        let plain = png([(type: "iTXt", body: body("parameters", header: [0, 0, 0, 0], text: Data(arabic.utf8)))])
        XCTAssertEqual(ImageParameters.metadata(in: plain)?.prompt, "قطة على الأريكة")
        XCTAssertEqual(ImageParameters.metadata(in: plain)?.seed, 9)

        let compressed = png([(type: "iTXt", body: body("parameters", header: [1, 0, 0, 0], text: try zlibStream(arabic)))])
        XCTAssertEqual(ImageParameters.metadata(in: compressed)?.prompt, "قطة على الأريكة")
    }

    func testReadsCompressedTextChunks() throws {
        // zTXt header: compression method 0
        let file = png([(type: "zTXt", body: body("parameters", header: [0], text: try zlibStream(sample)))])
        XCTAssertEqual(ImageParameters.metadata(in: file)?.model, "dreamshaper_8")
    }

    func testLatin1TextIsReadWhenItIsNotUTF8() throws {
        // "café" in Latin-1: the é is a lone 0xE9, which is not valid UTF-8
        let text = Data([0x63, 0x61, 0x66, 0xE9]) + Data("\nSteps: 20".utf8)
        let file = png([(type: "tEXt", body: body("parameters", text: text))])
        XCTAssertEqual(ImageParameters.metadata(in: file)?.prompt, "café")
    }

    func testAnythingElseGivesNothingAndDoesNotCrash() throws {
        XCTAssertNil(ImageParameters.metadata(in: Data()))
        XCTAssertNil(ImageParameters.metadata(in: Data("not a png at all".utf8)))
        XCTAssertNil(ImageParameters.metadata(in: png([])))
        XCTAssertNil(ImageParameters.metadata(in: png([(type: "tEXt", body: body("Description", text: Data("A photo of my cat".utf8)))])))
        // A chunk that claims to be longer than the file
        var truncated = png([(type: "tEXt", body: body("parameters", text: Data(sample.utf8)))])
        truncated.removeLast(60)
        XCTAssertNil(ImageParameters.metadata(in: truncated))
        // A text chunk with no zero byte after the keyword
        XCTAssertNil(ImageParameters.metadata(in: png([(type: "tEXt", body: Data("parameters".utf8))])))
    }

    // MARK: Through the app

    static func tinyImage() -> CGImage {
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.9, green: 0.4, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return context.makeImage()!
    }

    /// The gallery writes the parameters into every PNG; without the JSON sidecar they are read back from there
    @MainActor
    func testAPictureSavedByTheAppKeepsItsDetailsWithoutTheSidecar() throws {
        let gallery = GalleryStore(directory: directory)
        var request = GenerationRequest(prompt: "professional photo, a falcon, 85mm", negativePrompt: "blurry", steps: 24, guidance: 6.5, seed: 77)
        request.sampler = .dpmppKarras
        let url = try gallery.save(GeneratedImage(image: Self.tinyImage(), request: request, seed: 77, modelName: "test-model", duration: 1.5))

        XCTAssertEqual(ImageMetadata.read(forImageAt: url)?.source, "native-app", "the sidecar comes first")
        try FileManager.default.removeItem(at: url.deletingPathExtension().appendingPathExtension("json"))

        let embedded = try XCTUnwrap(ImageMetadata.read(forImageAt: url))
        XCTAssertEqual(embedded.source, "embedded")
        XCTAssertEqual(embedded.prompt, "professional photo, a falcon, 85mm")
        XCTAssertEqual(embedded.negativePrompt, "blurry")
        XCTAssertEqual(embedded.steps, 24)
        XCTAssertEqual(embedded.guidance, 6.5)
        XCTAssertEqual(embedded.seed, 77)
        XCTAssertEqual(embedded.sampler, SamplerOption.dpmppKarras.metadataName)
        XCTAssertEqual(embedded.model, "test-model")
        XCTAssertEqual(embedded.width, 8)
        XCTAssertEqual(embedded.height, 8)
    }

    @MainActor
    func testReadSettingsFromAPictureFillsCreate() throws {
        let suite = "underss.parameters.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = CreateSession(generator: ImageGenerator(), gallery: GalleryStore(directory: directory),
                                    prompts: PromptLibrary(defaults: defaults), defaults: defaults)
        session.styleID = "anime"

        let picture = directory.appendingPathComponent("from-another-tool.png")
        try png([(type: "tEXt", body: body("parameters", text: Data(sample.utf8)))]).write(to: picture)
        session.loadSettings(fromPictureAt: picture)
        XCTAssertNil(session.errorMessage)
        XCTAssertEqual(session.prompt, "a lighthouse on a cliff, dramatic clouds\nsecond line of the prompt")
        XCTAssertEqual(session.negativePrompt, "blurry, low quality")
        XCTAssertEqual(session.steps, 28)
        XCTAssertEqual(session.guidance, 6.5)
        XCTAssertEqual(session.seed, 1_234_567_890)
        XCTAssertEqual(session.sampler, .dpmppKarras)
        XCTAssertEqual(session.styleID, PromptStyle.none.id, "the picture's prompt already has its style words in it")

        let plain = directory.appendingPathComponent("plain.png")
        try png([]).write(to: plain)
        session.loadSettings(fromPictureAt: plain)
        XCTAssertNotNil(session.errorMessage)
        XCTAssertEqual(session.steps, 28, "nothing changes when the picture has no settings")
    }
}
