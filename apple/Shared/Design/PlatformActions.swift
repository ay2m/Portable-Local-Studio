import SwiftUI
import CoreGraphics
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
import Photos
#endif

/// Small things that work differently on iPhone/iPad and Mac
enum PlatformActions {
    static func copy(_ image: CGImage) {
        #if os(macOS)
        let nsImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([nsImage])
        #else
        UIPasteboard.general.image = UIImage(cgImage: image)
        #endif
    }

    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }

    #if os(macOS)
    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }
    #endif

    static var canSaveToPhotos: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }

    /// Adds the PNG (with its embedded parameters) to the photo library
    static func saveToPhotos(fileURL: URL) async throws {
        #if os(iOS)
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw CocoaError(.userCancelled)
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: fileURL, options: nil)
        }
        #endif
    }

    /// Adds a video file to the photo library
    static func saveVideoToPhotos(fileURL: URL) async throws {
        #if os(iOS)
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw CocoaError(.userCancelled)
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: fileURL, options: nil)
        }
        #endif
    }

    /// A chime and a Dock bounce when a long batch finishes while the Mac app is in the background
    static func announceFinished() {
        #if os(macOS)
        guard UserDefaults.standard.object(forKey: SettingsKey.feedbackOnFinish) as? Bool ?? true else { return }
        NSSound(named: "Glass")?.play()
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        #endif
    }
}

extension View {
    /// Accepts dropped pictures (files or image data) and hands over the first one as loaded image data
    func onImageDrop(isTargeted: Binding<Bool>? = nil, perform: @escaping (Data) -> Void) -> some View {
        onDrop(of: [.image, .fileURL], isTargeted: isTargeted) { providers in
            guard let provider = providers.first else { return false }
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadDataRepresentation(for: .fileURL) { data, _ in
                    guard let data, let url = URL(dataRepresentation: data, relativeTo: nil),
                          let contents = try? Data(contentsOf: url) else { return }
                    Task { @MainActor in perform(contents) }
                }
                return true
            }
            _ = provider.loadDataRepresentation(for: .image) { data, _ in
                guard let data else { return }
                Task { @MainActor in perform(data) }
            }
            return true
        }
    }
}
