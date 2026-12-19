import Foundation
import AVFoundation
import CoreGraphics
import CoreVideo
import Observation

enum VideoStudioError: LocalizedError {
    case noVideo, noModel, needsEncoder, unreadableVideo, writeFailed

    var errorDescription: String? {
        switch self {
        case .noVideo: return String(localized: "Choose a video first.")
        case .noModel: return String(localized: "Load a model first (Models tab).")
        case .needsEncoder: return String(localized: "This model can't start from a picture. Pick a model with image-to-image.")
        case .unreadableVideo: return String(localized: "That video couldn't be read.")
        case .writeFailed: return String(localized: "The video couldn't be written.")
        }
    }
}

/// Video to video: every frame is repainted with image-to-image (same seed, so frames stay consistent),
/// optionally with a ControlNet guide made from the frame, then RIFE adds in-between frames.
/// Also hands single frames to Create (video to image).
@MainActor
@Observable
final class VideoStudio {
    enum Phase: Equatable {
        case idle
        case preparing
        case rendering(frame: Int, total: Int)
        case finishing
        case failed(String)
    }

    // MARK: Source

    private(set) var sourceURL: URL?
    private(set) var sourceDuration: Double = 0
    private(set) var sourceHasAudio = false
    var scrubTime: Double = 0
    private(set) var scrubFrame: CGImage?
    private(set) var isLoadingSource = false

    // MARK: Settings

    var prompt = ""
    /// How much each frame is repainted: low keeps the video, high follows the description
    var strength = 0.45
    var framesPerSecond = 8
    var maxSeconds = 5.0
    var steps = 20
    var smooth = true
    var keepAudio = true
    var useControlNet = true
    /// Fixed for the whole video so frames don't flicker; nil = pick one per render
    var seedText = ""

    // MARK: Output

    private(set) var phase: Phase = .idle
    private(set) var latestFrame: CGImage?
    private(set) var outputURL: URL?
    private(set) var startedAt: Date?

    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private let generator: ImageGenerator
    @ObservationIgnored private let session: CreateSession

    init(generator: ImageGenerator, session: CreateSession) {
        self.generator = generator
        self.session = session
    }

    var isRendering: Bool {
        switch phase {
        case .preparing, .rendering, .finishing: return true
        default: return false
        }
    }

    var frameCount: Int { max(1, Int((min(sourceDuration, maxSeconds) * Double(framesPerSecond)).rounded(.down))) }

    var canSmooth: Bool { ImageTool.interpolate.isAvailableOnThisSystem && ImageToolRunner.isInstalled(.interpolate) }

    /// The ControlNet the video will use, if one is chosen in Create and this model has it
    var controlNet: String? {
        guard useControlNet, let name = session.controlNetName,
              generator.loadedModel?.capabilities.controlNets.contains(name) == true else { return nil }
        return name
    }

    var canRender: Bool {
        sourceURL != nil && generator.loadedModel != nil && !generator.isBusy && !session.isRunning && !isRendering
            && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: Folders

    static var videosDirectory: URL {
        let fm = FileManager.default
        #if os(iOS)
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Videos", isDirectory: true)
        #else
        let base = fm.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent(Brand.name, isDirectory: true)
        #endif
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private static var sourcesDirectory: URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("VideoSources", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: Loading a video

    /// Copies the picked video somewhere the app can keep reading it, then reads its length
    func loadVideo(from url: URL) async {
        isLoadingSource = true
        defer { isLoadingSource = false }
        do {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
            let copy = Self.sourcesDirectory.appendingPathComponent("\(UUID().uuidString).\(ext)")
            try await Task.detached { try FileManager.default.copyItem(at: url, to: copy) }.value
            try await use(copy)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Takes over a file already in a temporary location (from the photo picker)
    func use(_ url: URL) async throws {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard duration > 0, !videoTracks.isEmpty else { throw VideoStudioError.unreadableVideo }
        if let old = sourceURL, old != url, old.path.hasPrefix(Self.sourcesDirectory.path) { try? FileManager.default.removeItem(at: old) }
        sourceURL = url
        sourceDuration = duration
        sourceHasAudio = !(try await asset.loadTracks(withMediaType: .audio)).isEmpty
        scrubTime = 0
        outputURL = nil
        latestFrame = nil
        phase = .idle
        if prompt.isEmpty { prompt = session.prompt }
        await updateScrubFrame()
    }

    func clearSource() {
        if let old = sourceURL, old.path.hasPrefix(Self.sourcesDirectory.path) { try? FileManager.default.removeItem(at: old) }
        sourceURL = nil
        scrubFrame = nil
        sourceDuration = 0
    }

    func updateScrubFrame() async {
        guard let url = sourceURL else { return }
        let time = scrubTime
        scrubFrame = try? await Self.frame(of: url, at: time, maxSide: 1024)
    }

    /// One frame, upright, at most `maxSide` pixels
    nonisolated static func frame(of url: URL, at seconds: Double, maxSide: Int) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = CGSize(width: maxSide, height: maxSide)
        return try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
    }

    /// The current frame at full quality (up to 2048 px), for Create
    func currentFrameForCreate() async -> CGImage? {
        guard let url = sourceURL else { return nil }
        return try? await Self.frame(of: url, at: scrubTime, maxSide: 2048)
    }

    // MARK: Rendering

    func render() {
        guard canRender else { return }
        renderTask = Task { await run() }
    }

    func stop() {
        renderTask?.cancel()
        generator.stop()
    }

    private func run() async {
        guard let source = sourceURL else { phase = .failed(VideoStudioError.noVideo.localizedDescription); return }
        guard let model = generator.loadedModel else { phase = .failed(VideoStudioError.noModel.localizedDescription); return }
        guard model.supportsImageToImage else { phase = .failed(VideoStudioError.needsEncoder.localizedDescription); return }

        phase = .preparing
        outputURL = nil
        latestFrame = nil
        startedAt = Date()
        defer { startedAt = nil }

        let controlNet = self.controlNet
        let smooth = self.smooth && canSmooth
        let fps = framesPerSecond
        let total = frameCount
        let seed = UInt32(seedText.trimmingCharacters(in: .whitespaces)) ?? UInt32.random(in: 0...UInt32.max)
        let fullPrompt = session.style.apply(to: prompt.trimmingCharacters(in: .whitespacesAndNewlines))
        let width = model.capabilities.width, height = model.capabilities.height
        let silentURL = FileManager.default.temporaryDirectory.appendingPathComponent("render-\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: silentURL) }

        do {
            // Load the pipeline with the ControlNet this video needs (or without one)
            let wanted = controlNet.map { [$0] } ?? []
            if generator.loadedOptions?.controlNets != wanted {
                try await generator.reconfigure(controlNet: controlNet, multilingual: session.usesMultilingual, script: session.promptScript)
            }

            let writer = try FrameWriter(url: silentURL, width: width, height: height, framesPerSecond: smooth ? fps * 2 : fps)
            var previous: CGImage?
            phase = .rendering(frame: 0, total: total)

            for index in 0..<total {
                try Task.checkCancellation()
                let frame = try await Self.frame(of: source, at: Double(index) / Double(fps), maxSide: 1024)
                var guide: CGImage?
                if let controlNet {
                    if let kind = GuideMaker.kind(for: controlNet) {
                        guide = try await GuideMaker.make(kind, from: frame)
                    } else {
                        guide = frame
                    }
                }
                let request = GenerationRequest(
                    prompt: fullPrompt,
                    negativePrompt: session.effectiveNegativePrompt,
                    steps: steps,
                    guidance: Float(session.guidance),
                    seed: seed,
                    startingImage: frame,
                    strength: Float(strength),
                    sampler: session.sampler,
                    rng: session.rng,
                    userPrompt: prompt,
                    styleID: session.styleID,
                    livePreview: false,
                    controlNetImage: guide,
                    controlNetName: controlNet
                )
                let result = try await generator.generate(request).image
                try Task.checkCancellation()
                if smooth, let previous {
                    let middle = try await Task.detached(priority: .userInitiated) { try ImageToolRunner.middleFrame(previous, result) }.value
                    try await writer.append(middle)
                }
                try await writer.append(result)
                previous = result
                latestFrame = result
                phase = .rendering(frame: index + 1, total: total)
            }

            phase = .finishing
            try await writer.finish()
            let final = Self.videosDirectory.appendingPathComponent(Self.outputName())
            if keepAudio, sourceHasAudio {
                try await Self.addAudio(from: source, to: silentURL, output: final)
            } else {
                try FileManager.default.moveItem(at: silentURL, to: final)
            }
            outputURL = final
            phase = .idle
        } catch is CancellationError {
            phase = .idle
        } catch GeneratorError.cancelled {
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private static func outputName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        return "video-\(formatter.string(from: Date())).mov"
    }

    /// Puts the original soundtrack under the rendered frames (cut to the rendered length)
    nonisolated static func addAudio(from source: URL, to video: URL, output: URL) async throws {
        let videoAsset = AVURLAsset(url: video)
        let sourceAsset = AVURLAsset(url: source)
        let composition = AVMutableComposition()
        let duration = try await videoAsset.load(.duration)
        guard let videoTrack = try await videoAsset.loadTracks(withMediaType: .video).first,
              let compositionVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw VideoStudioError.writeFailed
        }
        try compositionVideo.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: videoTrack, at: .zero)
        if let audioTrack = try await sourceAsset.loadTracks(withMediaType: .audio).first,
           let compositionAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let audioDuration = try await sourceAsset.load(.duration)
            try compositionAudio.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(duration, audioDuration)), of: audioTrack, at: .zero)
        }
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw VideoStudioError.writeFailed
        }
        if #available(iOS 18.0, macOS 15.0, *) {
            try await export.export(to: output, as: .mov)
        } else {
            export.outputURL = output
            export.outputFileType = .mov
            await export.export()
            if let error = export.error { throw error }
            guard export.status == .completed else { throw VideoStudioError.writeFailed }
        }
    }
}

/// Writes CGImages as H.264 frames at a fixed rate
private final class FrameWriter: @unchecked Sendable {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let width: Int, height: Int
    private let framesPerSecond: Int32
    private var count: Int64 = 0

    init(url: URL, width: Int, height: Int, framesPerSecond: Int) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: width * height * 8],
        ])
        input.expectsMediaDataInRealTime = false
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { throw VideoStudioError.writeFailed }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? VideoStudioError.writeFailed }
        writer.startSession(atSourceTime: .zero)
        self.width = width
        self.height = height
        self.framesPerSecond = Int32(framesPerSecond)
    }

    func append(_ image: CGImage) async throws {
        while !input.isReadyForMoreMediaData {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? VideoStudioError.writeFailed }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let buffer else { throw VideoStudioError.writeFailed }
        CVPixelBufferLockBaseAddress(buffer, [])
        let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
        context?.interpolationQuality = .high
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let time = CMTime(value: count, timescale: framesPerSecond)
        guard adaptor.append(buffer, withPresentationTime: time) else { throw writer.error ?? VideoStudioError.writeFailed }
        count += 1
    }

    func finish() async throws {
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: count, timescale: framesPerSecond))
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? VideoStudioError.writeFailed }
    }
}
