import Foundation
import CoreGraphics
import ImageIO
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Reads a picked file, photo, pasted or dropped picture (upright, at most 2048 px), and fits it to the
/// exact size the loaded model works at when it's time to generate
enum BaseImage {
    static let side = 512
    private static let maxStoredPixels = 2048

    static func load(from data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw GeneratorError.unreadableImage }
        // Thumbnail creation applies the EXIF rotation, so phone photos aren't sideways
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxStoredPixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw GeneratorError.unreadableImage }
        return image
    }

    static func load(from url: URL) throws -> CGImage {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try load(from: Data(contentsOf: url))
    }

    /// An image already in memory (for example a generated one)
    static func load(from image: CGImage) throws -> CGImage {
        image
    }

    /// Center-crops to the target's shape, then scales to exactly width x height
    static func fitted(_ image: CGImage, width: Int, height: Int) throws -> CGImage {
        if image.width == width, image.height == height { return image }
        let targetAspect = Double(width) / Double(height)
        let sourceAspect = Double(image.width) / Double(image.height)
        var crop = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        if sourceAspect > targetAspect {
            crop.size.width = (Double(image.height) * targetAspect).rounded()
            crop.origin.x = ((Double(image.width) - crop.width) / 2).rounded()
        } else {
            crop.size.height = (Double(image.width) / targetAspect).rounded()
            crop.origin.y = ((Double(image.height) - crop.height) / 2).rounded()
        }
        guard let cropped = image.cropping(to: crop),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { throw GeneratorError.unreadableImage }
        context.interpolationQuality = .high
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = context.makeImage() else { throw GeneratorError.unreadableImage }
        return result
    }

    /// The picture on the clipboard, if there is one
    static func fromPasteboard() throws -> CGImage? {
        #if os(macOS)
        let board = NSPasteboard.general
        if let data = board.data(forType: .png) ?? board.data(forType: .tiff) { return try load(from: data) }
        if let url = (board.readObjects(forClasses: [NSURL.self]) as? [URL])?.first, url.isFileURL { return try load(from: url) }
        return nil
        #else
        guard let image = UIPasteboard.general.image, let data = image.pngData() else { return nil }
        return try load(from: data)
        #endif
    }

    static var pasteboardHasImage: Bool {
        #if os(macOS)
        return NSPasteboard.general.availableType(from: [.png, .tiff]) != nil
        #else
        return UIPasteboard.general.hasImages
        #endif
    }
}
