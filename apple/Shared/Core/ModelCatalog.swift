import Foundation
import Observation

/// The models available on this device, plus loading, importing and deleting them.
/// Shared by the Create screen's model menu and the Models screen.
@MainActor
@Observable
final class ModelCatalog {
    private(set) var models: [StudioModel] = []
    private(set) var isImporting = false
    private(set) var hasScanned = false
    var errorMessage: String?

    /// The studio folder on the Mac (its app/models are offered too); nil on iPhone/iPad
    var studioRoot: URL?

    let generator: ImageGenerator
    @ObservationIgnored private let defaults: UserDefaults

    init(generator: ImageGenerator, defaults: UserDefaults = .standard) {
        self.generator = generator
        self.defaults = defaults
    }

    var lastModelName: String {
        get { defaults.string(forKey: SettingsKey.lastModel) ?? "" }
        set { defaults.set(newValue, forKey: SettingsKey.lastModel) }
    }

    var totalSize: Int64 { models.reduce(0) { $0 + $1.sizeBytes } }

    func refresh(autoLoad: Bool) async {
        let root = studioRoot
        models = await Task.detached { ModelLibrary.discover(studioRoot: root) }.value
        hasScanned = true
        // Keep the last-used model (or the fastest one) loaded, so it's ready whenever the app is open
        let wantsAutoLoad = defaults.object(forKey: SettingsKey.autoLoadModel) as? Bool ?? true
        guard autoLoad, wantsAutoLoad, generator.loadedModel == nil, !generator.isBusy else { return }
        let preferred = models.first { $0.url.lastPathComponent == lastModelName } ?? models.first
        if let preferred { await load(preferred) }
    }

    func load(_ model: StudioModel) async {
        do {
            try await generator.load(model)
            lastModelName = model.url.lastPathComponent
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importModel(_ url: URL) async {
        isImporting = true
        defer { isImporting = false }
        do {
            let model = try await ModelLibrary.importModel(from: url)
            await refresh(autoLoad: false)
            await load(model)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Imports every model zip / folder directly inside `directory`. Models you already have are skipped;
    /// other failures are collected into `errorMessage` and don't stop the rest.
    func importAll(
        from directory: URL,
        autoLoad: Bool = true,
        importer: @escaping (URL) async throws -> StudioModel = { try await ModelLibrary.importModel(from: $0) }
    ) async {
        isImporting = true
        defer { isImporting = false }
        let scoped = directory.startAccessingSecurityScopedResource()
        defer { if scoped { directory.stopAccessingSecurityScopedResource() } }

        let items = ModelLibrary.importableItems(in: directory)
        var failures: [String] = []
        for item in items {
            do {
                _ = try await importer(item)
            } catch ModelLibraryError.alreadyExists {
                continue
            } catch {
                failures.append("\(item.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if items.isEmpty {
            errorMessage = String(localized: "No CoreML models or .zip files were found in that folder.")
        } else if !failures.isEmpty {
            errorMessage = failures.joined(separator: "\n")
        }
        await refresh(autoLoad: autoLoad)
    }

    func delete(_ model: StudioModel) async {
        if generator.loadedModel == model { generator.unload() }
        do {
            try ModelLibrary.delete(model)
        } catch {
            errorMessage = error.localizedDescription
        }
        await refresh(autoLoad: false)
    }
}
