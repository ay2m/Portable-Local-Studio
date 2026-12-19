import Foundation
import CoreML
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Vision

/// Helper models from the Model Store that change an existing picture (or video frames)
enum ImageTool: String, CaseIterable, Identifiable, Hashable {
    case upscale, upscaleAnime, faceRestore, denoise, removeBackground, depth, interpolate

    var id: String { rawValue }

    /// The tools offered on a single picture (frame interpolation only makes sense for video)
    static let pictureTools: [ImageTool] = [.upscale, .upscaleAnime, .faceRestore, .denoise, .removeBackground, .depth]

    var title: String {
        switch self {
        case .upscale: return String(localized: "Upscale ×4")
        case .upscaleAnime: return String(localized: "Anime upscale ×4")
        case .faceRestore: return String(localized: "Restore faces")
        case .denoise: return String(localized: "Remove noise")
        case .removeBackground: return String(localized: "Remove background")
        case .depth: return String(localized: "Depth map")
        case .interpolate: return String(localized: "Smooth video")
        }
    }

    var symbol: String {
        switch self {
        case .upscale, .upscaleAnime: return "arrow.up.left.and.arrow.down.right"
        case .faceRestore: return "face.smiling"
        case .denoise: return "sparkles"
        case .removeBackground: return "person.crop.rectangle"
        case .depth: return "square.3.layers.3d"
        case .interpolate: return "film.stack"
        }
    }

    /// Written into the new picture's details
    var metadataName: String { rawValue }

    /// RMBG was only verified on the CPU (half precision on the GPU/Neural Engine can overflow)
    var computeUnits: MLComputeUnits { self == .removeBackground ? .cpuOnly : .all }

    var isAvailableOnThisSystem: Bool {
        guard self == .interpolate else { return true }
        if #available(iOS 18.0, macOS 15.0, *) { return true }
        return false
    }
}

enum ImageToolError: LocalizedError {
    case notInstalled(ImageTool)
    case noFaces
    case needsNewerSystem
    case unexpectedModel

    var errorDescription: String? {
        switch self {
        case .notInstalled(let tool): return String(localized: "Get “\(tool.title)” in Models › Tools first.")
        case .noFaces: return String(localized: "No faces were found in this picture.")
        case .needsNewerSystem: return String(localized: "This tool needs iOS 18 or macOS 15.")
        case .unexpectedModel: return String(localized: "This tool's model doesn't have the inputs the app expects.")
        }
    }
}

/// Installs, loads and runs the helper models. Everything heavy runs off the main thread.
enum ImageToolRunner {
    // MARK: Install

    static func compiledURL(_ tool: ImageTool) -> URL {
        ModelLibrary.toolsDirectory.appendingPathComponent("\(tool.rawValue).mlmodelc", isDirectory: true)
    }

    static func isInstalled(_ tool: ImageTool) -> Bool {
        FileManager.default.fileExists(atPath: compiledURL(tool).appendingPathComponent("coremldata.bin").path)
            || FileManager.default.fileExists(atPath: compiledURL(tool).path)
    }

    /// Compiles an .mlmodel/.mlpackage (or takes an .mlmodelc as-is) into the Tools folder
    static func install(_ tool: ImageTool, modelAt source: URL) async throws {
        let fm = FileManager.default
        let compiled: URL
        if source.pathExtension == "mlmodelc" {
            compiled = source
        } else {
            compiled = try await MLModel.compileModel(at: source)
        }
        let destination = compiledURL(tool)
        try? fm.removeItem(at: destination)
        try fm.moveItem(at: compiled, to: destination)
        cache.remove(tool)
    }

    static func uninstall(_ tool: ImageTool) {
        cache.remove(tool)
        try? FileManager.default.removeItem(at: compiledURL(tool))
    }

    static var installedSize: Int64 { ModelLibrary.folderSize(ModelLibrary.toolsDirectory) }

    // MARK: Run

    /// Applies a picture tool and returns the new picture
    static func apply(_ tool: ImageTool, to image: CGImage) async throws -> CGImage {
        try await Task.detached(priority: .userInitiated) {
            let model = try loadModel(tool)
            switch tool {
            case .upscale, .upscaleAnime:
                // ×4 output: keep the result at most 4096 px on its longest side
                return try tiled(downscaled(image, maxSide: 1024), model: model)
            case .denoise:
                return try tiled(downscaled(image, maxSide: 2048), model: model)
            case .faceRestore:
                return try restoreFaces(image, model: model)
            case .removeBackground:
                return try removeBackground(image, model: model)
            case .depth:
                return try depthMap(image, model: model)
            case .interpolate:
                throw ImageToolError.unexpectedModel
            }
        }.value
    }

    /// The frame halfway between two frames (RIFE). Both frames must be the same size.
    static func middleFrame(_ first: CGImage, _ second: CGImage) throws -> CGImage {
        guard ImageTool.interpolate.isAvailableOnThisSystem else { throw ImageToolError.needsNewerSystem }
        let model = try loadModel(.interpolate)
        // The model takes 960×544 or 544×960; frames are stretched in and back out
        let portrait = first.height > first.width
        let width = portrait ? 544 : 960, height = portrait ? 960 : 544
        let a = try tensor(from: first, width: width, height: height)
        let b = try tensor(from: second, width: width, height: height)
        let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "frame0": MLFeatureValue(multiArray: a),
            "frame1": MLFeatureValue(multiArray: b),
        ]))
        guard let name = model.modelDescription.outputDescriptionsByName.keys.first,
              let array = output.featureValue(for: name)?.multiArrayValue else { throw ImageToolError.unexpectedModel }
        let middle = try image(fromRGBTensor: array)
        return try resized(middle, width: first.width, height: first.height)
    }

    // MARK: Model cache

    private final class ModelCache: @unchecked Sendable {
        private let lock = NSLock()
        private var models: [ImageTool: MLModel] = [:]

        func model(_ tool: ImageTool) -> MLModel? { lock.lock(); defer { lock.unlock() }; return models[tool] }
        func insert(_ model: MLModel, for tool: ImageTool) { lock.lock(); models[tool] = model; lock.unlock() }
        func remove(_ tool: ImageTool) { lock.lock(); models[tool] = nil; lock.unlock() }
    }

    private static let cache = ModelCache()
    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    private static func loadModel(_ tool: ImageTool) throws -> MLModel {
        if let cached = cache.model(tool) { return cached }
        guard isInstalled(tool) else { throw ImageToolError.notInstalled(tool) }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = tool.computeUnits
        let model = try MLModel(contentsOf: compiledURL(tool), configuration: configuration)
        cache.insert(model, for: tool)
        return model
    }

    // MARK: Model plumbing

    private static func imageInput(of model: MLModel) throws -> (name: String, constraint: MLImageConstraint) {
        for (name, description) in model.modelDescription.inputDescriptionsByName {
            if let constraint = description.imageConstraint { return (name, constraint) }
        }
        throw ImageToolError.unexpectedModel
    }

    private static func outputName(of model: MLModel) throws -> String {
        guard let name = model.modelDescription.outputDescriptionsByName.keys.sorted().first else { throw ImageToolError.unexpectedModel }
        return name
    }

    /// Runs an image-in model; the picture is stretched to the model's input size
    private static func predict(_ model: MLModel, _ image: CGImage) throws -> MLFeatureValue {
        let input = try imageInput(of: model)
        let value = try MLFeatureValue(
            cgImage: image,
            constraint: input.constraint,
            options: [.cropAndScale: VNImageCropAndScaleOption.scaleFill.rawValue]
        )
        let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [input.name: value]))
        guard let result = output.featureValue(for: try outputName(of: model)) else { throw ImageToolError.unexpectedModel }
        return result
    }

    private static func predictImage(_ model: MLModel, _ image: CGImage) throws -> CGImage {
        guard let buffer = try predict(model, image).imageBufferValue else { throw ImageToolError.unexpectedModel }
        let ciImage = CIImage(cvPixelBuffer: buffer)
        guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else { throw ImageToolError.unexpectedModel }
        return cgImage
    }

    // MARK: Upscale and denoise

    /// Runs a fixed-size model over overlapping tiles and stitches the centers together, so any picture
    /// size works and tile seams don't show
    private static func tiled(_ image: CGImage, model: MLModel) throws -> CGImage {
        let tile = try imageInput(of: model).constraint.pixelsWide
        let width = image.width, height = image.height
        let overlap = 16
        let step = tile - overlap * 2
        var scale = 0
        var context: CGContext?

        for y in stride(from: 0, to: height, by: step) {
            for x in stride(from: 0, to: width, by: step) {
                try Task.checkCancellation()
                // The tile around this core, kept inside the picture
                let originX = min(max(x - overlap, 0), max(width - tile, 0))
                let originY = min(max(y - overlap, 0), max(height - tile, 0))
                let tileWidth = min(tile, width - originX), tileHeight = min(tile, height - originY)
                guard let crop = image.cropping(to: CGRect(x: originX, y: originY, width: tileWidth, height: tileHeight)) else { continue }
                let output = try predictImage(model, padded(crop, to: tile))

                if context == nil {
                    scale = max(output.width / tile, 1)
                    context = makeContext(width: width * scale, height: height * scale, alpha: false)
                }
                guard let context else { throw ImageToolError.unexpectedModel }
                let coreWidth = min(step, width - x), coreHeight = min(step, height - y)
                let source = CGRect(x: (x - originX) * scale, y: (y - originY) * scale, width: coreWidth * scale, height: coreHeight * scale)
                guard let piece = output.cropping(to: source) else { continue }
                // CGContext draws bottom-up; image coordinates are top-down
                context.draw(piece, in: CGRect(x: x * scale, y: (height - y - coreHeight) * scale, width: coreWidth * scale, height: coreHeight * scale))
            }
        }
        guard let result = context?.makeImage() else { throw ImageToolError.unexpectedModel }
        return result
    }

    /// Places a smaller crop in the top-left of a square canvas
    private static func padded(_ image: CGImage, to side: Int) throws -> CGImage {
        if image.width == side, image.height == side { return image }
        guard let context = makeContext(width: side, height: side, alpha: false) else { throw ImageToolError.unexpectedModel }
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.draw(image, in: CGRect(x: 0, y: side - image.height, width: image.width, height: image.height))
        guard let result = context.makeImage() else { throw ImageToolError.unexpectedModel }
        return result
    }

    // MARK: Faces

    private static func restoreFaces(_ image: CGImage, model: MLModel) throws -> CGImage {
        let request = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        let faces = request.results ?? []
        guard !faces.isEmpty else { throw ImageToolError.noFaces }

        let width = image.width, height = image.height
        guard let context = makeContext(width: width, height: height, alpha: false),
              let mask = featherMask() else { throw ImageToolError.unexpectedModel }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(image, in: bounds)

        for face in faces {
            try Task.checkCancellation()
            // Vision's boxes are bottom-up, like CGContext. GFPGAN expects the whole head with some margin.
            let box = VNImageRectForNormalizedRect(face.boundingBox, width, height)
            let side = max(box.width, box.height) * 1.8
            let square = CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side, height: side)
                .intersection(bounds).integral
            guard square.width > 16, square.height > 16 else { continue }
            let topDown = CGRect(x: square.minX, y: CGFloat(height) - square.maxY, width: square.width, height: square.height)
            guard let crop = image.cropping(to: topDown) else { continue }
            let restored = try predictImage(model, crop)
            context.saveGState()
            context.clip(to: square, mask: mask)
            context.interpolationQuality = .high
            context.draw(restored, in: square)
            context.restoreGState()
        }
        guard let result = context.makeImage() else { throw ImageToolError.unexpectedModel }
        return result
    }

    /// White in the middle fading to black at the edges, so restored faces blend in
    private static func featherMask() -> CGImage? {
        let side = 256
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(),
                                        colors: [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 1), CGColor(gray: 0, alpha: 1)] as CFArray,
                                        locations: [0, 0.6, 1]) else { return nil }
        let center = CGPoint(x: side / 2, y: side / 2)
        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(side) / 2, options: [])
        return context.makeImage()
    }

    // MARK: Background

    private static func removeBackground(_ image: CGImage, model: MLModel) throws -> CGImage {
        let plane = try floatPlane(from: predict(model, image))
        guard let mask = grayImage(normalized(plane.values), width: plane.width, height: plane.height),
              let scaledMask = try? resizedGray(mask, width: image.width, height: image.height),
              let context = makeContext(width: image.width, height: image.height, alpha: true) else { throw ImageToolError.unexpectedModel }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.clear(bounds)
        context.clip(to: bounds, mask: scaledMask)
        context.draw(image, in: bounds)
        guard let result = context.makeImage() else { throw ImageToolError.unexpectedModel }
        return result
    }

    // MARK: Depth

    /// Near is bright and far is dark, the way the Depth ControlNet expects
    private static func depthMap(_ image: CGImage, model: MLModel) throws -> CGImage {
        let plane = try floatPlane(from: predict(model, image))
        guard let gray = grayImage(normalized(plane.values), width: plane.width, height: plane.height) else { throw ImageToolError.unexpectedModel }
        // Back to the picture's size, as RGB so it can be used anywhere a picture is
        return try resized(gray, width: image.width, height: image.height)
    }

    // MARK: Pixel helpers

    /// A single-channel result as floats, from either an image buffer or a multi-array
    private static func floatPlane(from value: MLFeatureValue) throws -> (values: [Float], width: Int, height: Int) {
        if let array = value.multiArrayValue {
            let shape = array.shape.map(\.intValue)
            let strides = array.strides.map(\.intValue)
            guard shape.count >= 2 else { throw ImageToolError.unexpectedModel }
            let height = shape[shape.count - 2], width = shape[shape.count - 1]
            let rowStride = strides[strides.count - 2], columnStride = strides[strides.count - 1]
            var values = [Float](repeating: 0, count: width * height)
            let isHalf = array.dataType == .float16
            let isDouble = array.dataType == .double
            array.withUnsafeBytes { raw in
                for y in 0..<height {
                    for x in 0..<width {
                        let index = y * rowStride + x * columnStride
                        if isHalf {
                            values[y * width + x] = halfToFloat(raw.load(fromByteOffset: index * 2, as: UInt16.self))
                        } else if isDouble {
                            values[y * width + x] = Float(raw.load(fromByteOffset: index * 8, as: Double.self))
                        } else {
                            values[y * width + x] = raw.load(fromByteOffset: index * 4, as: Float.self)
                        }
                    }
                }
            }
            return (values, width, height)
        }
        if let buffer = value.imageBufferValue {
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
            let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw ImageToolError.unexpectedModel }
            var values = [Float](repeating: 0, count: width * height)
            let format = CVPixelBufferGetPixelFormatType(buffer)
            for y in 0..<height {
                let row = base.advanced(by: y * rowBytes)
                for x in 0..<width {
                    let value: Float
                    switch format {
                    case kCVPixelFormatType_OneComponent16Half:
                        value = halfToFloat(row.load(fromByteOffset: x * 2, as: UInt16.self))
                    case kCVPixelFormatType_OneComponent32Float:
                        value = row.load(fromByteOffset: x * 4, as: Float.self)
                    case kCVPixelFormatType_OneComponent8:
                        value = Float(row.load(fromByteOffset: x, as: UInt8.self))
                    default:
                        // Colour buffer: use the first channel
                        value = Float(row.load(fromByteOffset: x * 4, as: UInt8.self))
                    }
                    values[y * width + x] = value
                }
            }
            return (values, width, height)
        }
        throw ImageToolError.unexpectedModel
    }

    /// IEEE half to float, without the Float16 type (which Intel Macs don't have)
    private static func halfToFloat(_ bits: UInt16) -> Float {
        let sign = UInt32(bits & 0x8000) << 16
        let exponent = Int((bits >> 10) & 0x1F)
        let mantissa = UInt32(bits & 0x03FF)
        if exponent == 0 {
            // Zero or subnormal
            return (sign == 0 ? 1 : -1) * Float(mantissa) * powf(2, -24)
        }
        if exponent == 31 {
            return Float(bitPattern: sign | 0x7F80_0000 | (mantissa << 13))
        }
        return Float(bitPattern: sign | (UInt32(exponent + 112) << 23) | (mantissa << 13))
    }

    /// Stretches values to 0...255
    private static func normalized(_ values: [Float]) -> [UInt8] {
        let finite = values.filter { $0.isFinite }
        guard let low = finite.min(), let high = finite.max(), high > low else {
            return values.map { _ in 0 }
        }
        let range = high - low
        return values.map { value in
            guard value.isFinite else { return 0 }
            return UInt8(max(0, min(255, ((value - low) / range * 255).rounded())))
        }
    }

    private static func grayImage(_ pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func resizedGray(_ image: CGImage, width: Int, height: Int) throws -> CGImage {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw ImageToolError.unexpectedModel }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = context.makeImage() else { throw ImageToolError.unexpectedModel }
        return result
    }

    static func resized(_ image: CGImage, width: Int, height: Int) throws -> CGImage {
        if image.width == width, image.height == height, image.colorSpace?.model == .rgb { return image }
        guard let context = makeContext(width: width, height: height, alpha: false) else { throw ImageToolError.unexpectedModel }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = context.makeImage() else { throw ImageToolError.unexpectedModel }
        return result
    }

    private static func downscaled(_ image: CGImage, maxSide: Int) throws -> CGImage {
        let longest = max(image.width, image.height)
        guard longest > maxSide else { return image }
        let factor = Double(maxSide) / Double(longest)
        return try resized(image, width: Int(Double(image.width) * factor), height: Int(Double(image.height) * factor))
    }

    private static func makeContext(width: Int, height: Int, alpha: Bool) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                         bitmapInfo: alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)
    }

    /// RGBA pixels of a picture stretched to width × height
    private static func rgbaPixels(_ image: CGImage, width: Int, height: Int) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw ImageToolError.unexpectedModel }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return pixels
    }

    /// [1, 3, H, W] float tensor with RGB in 0...1
    private static func tensor(from image: CGImage, width: Int, height: Int) throws -> MLMultiArray {
        let pixels = try rgbaPixels(image, width: width, height: height)
        let array = try MLMultiArray(shape: [1, 3, NSNumber(value: height), NSNumber(value: width)], dataType: .float32)
        array.withUnsafeMutableBufferPointer(ofType: Float.self) { pointer, strides in
            let channelStride = strides[1], rowStride = strides[2], columnStride = strides[3]
            for y in 0..<height {
                for x in 0..<width {
                    let pixel = (y * width + x) * 4
                    for channel in 0..<3 {
                        pointer[channel * channelStride + y * rowStride + x * columnStride] = Float(pixels[pixel + channel]) / 255
                    }
                }
            }
        }
        return array
    }

    private static func image(fromRGBTensor array: MLMultiArray) throws -> CGImage {
        let shape = array.shape.map(\.intValue)
        guard shape.count == 4, shape[1] == 3 else { throw ImageToolError.unexpectedModel }
        let height = shape[2], width = shape[3]
        let strides = array.strides.map(\.intValue)
        let isHalf = array.dataType == .float16
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        array.withUnsafeBytes { raw in
            for y in 0..<height {
                for x in 0..<width {
                    for channel in 0..<3 {
                        let index = channel * strides[1] + y * strides[2] + x * strides[3]
                        let value = isHalf
                            ? halfToFloat(raw.load(fromByteOffset: index * 2, as: UInt16.self))
                            : raw.load(fromByteOffset: index * 4, as: Float.self)
                        pixels[(y * width + x) * 4 + channel] = UInt8(max(0, min(255, (value * 255).rounded())))
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            throw ImageToolError.unexpectedModel
        }
        return image
    }
}

/// Turns an ordinary photo into the guide picture a ControlNet expects
enum GuideMaker {
    enum Kind {
        case edges, depth
    }

    /// Which kind of guide a ControlNet wants, if the app can make it
    static func kind(for controlNet: String?) -> Kind? {
        let lower = controlNet?.lowercased() ?? ""
        if lower.contains("depth") { return .depth }
        if ["canny", "lineart", "softedge", "scribble", "mlsd", "hed"].contains(where: lower.contains) { return .edges }
        return nil
    }

    static func make(_ kind: Kind, from image: CGImage) async throws -> CGImage {
        switch kind {
        case .depth: return try await ImageToolRunner.apply(.depth, to: image)
        case .edges: return try await Task.detached(priority: .userInitiated) { try edges(image) }.value
        }
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// White edges on black (Canny), what the Canny and line ControlNets were trained on
    static func edges(_ image: CGImage) throws -> CGImage {
        let input = CIImage(cgImage: image)
        let filter = CIFilter.cannyEdgeDetector()
        filter.inputImage = input
        filter.gaussianSigma = 1.6
        filter.perceptual = true
        filter.thresholdLow = 0.02
        filter.thresholdHigh = 0.08
        filter.hysteresisPasses = 1
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let cgImage = context.createCGImage(output, from: input.extent) else { throw GeneratorError.unreadableImage }
        return try ImageToolRunner.resized(cgImage, width: image.width, height: image.height)
    }
}
