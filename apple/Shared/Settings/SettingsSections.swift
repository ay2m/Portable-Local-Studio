import SwiftUI

/// Generation settings: where the model runs, previews, auto-load, auto-save, feedback
struct GenerationSettingsSection: View {
    @Environment(ImageGenerator.self) private var generator
    @AppStorage(SettingsKey.computeUnits) private var computeUnits: ComputeUnitsOption = .neuralEngine
    @AppStorage(SettingsKey.livePreview) private var livePreview = false
    @AppStorage(SettingsKey.autoLoadModel) private var autoLoadModel = true
    @AppStorage(SettingsKey.autoSave) private var autoSave = true
    @AppStorage(SettingsKey.feedbackOnFinish) private var feedbackOnFinish = true

    var body: some View {
        Section {
            Picker("Run models on", selection: $computeUnits) {
                ForEach(ComputeUnitsOption.allCases) { Text($0.title).tag($0) }
            }
            Text(computeUnits.detail).font(.caption).foregroundStyle(.secondary)
            if generator.loadedModel != nil, generator.loadedComputeUnits != computeUnits {
                Button("Reload the model to apply", systemImage: "arrow.clockwise") {
                    Task { try? await generator.reload() }
                }
                .disabled(generator.isBusy)
            }
        } header: {
            Text("Performance")
        }

        Section {
            Toggle("Show the picture while it's being made", isOn: $livePreview)
            Text("Updates every few steps. Makes each picture a little slower and uses more memory.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Load the last model when the app opens", isOn: $autoLoadModel)
            Toggle("Save every picture to the gallery", isOn: $autoSave)
            #if os(iOS)
            Toggle("Vibrate when pictures are ready", isOn: $feedbackOnFinish)
            #else
            Toggle("Play a sound when pictures are ready", isOn: $feedbackOnFinish)
            #endif
        } header: {
            Text("Creating")
        }
    }
}

/// Recent and saved descriptions
struct PromptSettingsSection: View {
    @Environment(PromptLibrary.self) private var prompts
    @State private var confirmClear = false

    var body: some View {
        Section {
            LabeledContent("Recent descriptions") { Text(verbatim: "\(prompts.history.count)") }
            Button("Clear history", role: .destructive) { confirmClear = true }
                .disabled(prompts.history.isEmpty)
            if !prompts.saved.isEmpty {
                ForEach(prompts.saved) { item in
                    Text(verbatim: item.prompt)
                        .lineLimit(2)
                        .font(.callout)
                        .forceLeftToRight()
                        .contextMenu {
                            Button("Copy", systemImage: "doc.on.doc") { PlatformActions.copy(item.prompt) }
                            Button("Delete", systemImage: "trash", role: .destructive) { prompts.delete(item) }
                        }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { prompts.delete(item) }
                        }
                }
            }
        } header: {
            Text("Descriptions")
        } footer: {
            if !prompts.saved.isEmpty {
                Text("Saved descriptions. Swipe or right-click one to remove it.")
            }
        }
        .confirmationDialog(Text("Clear all recent descriptions?"), isPresented: $confirmClear) {
            Button("Clear history", role: .destructive) { prompts.clearHistory() }
        }
    }
}

/// How much space pictures and models take
struct StorageSettingsSection: View {
    @Environment(GalleryStore.self) private var gallery
    @Environment(ModelCatalog.self) private var catalog

    var body: some View {
        Section("Storage") {
            LabeledContent("Pictures") {
                Text(verbatim: "\(gallery.items.count) · \(Format.bytes(gallery.totalSize))").forceLeftToRight()
            }
            LabeledContent("Models") {
                Text(verbatim: "\(catalog.models.count) · \(Format.bytes(catalog.totalSize))").forceLeftToRight()
            }
            #if os(macOS)
            LabeledContent("Pictures folder") {
                Text(verbatim: gallery.directory.path)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .forceLeftToRight()
            }
            HStack {
                Button("Show Pictures in Finder") { PlatformActions.open(gallery.directory) }
                Button("Show Models in Finder") { PlatformActions.open(ModelLibrary.importedModelsDirectory) }
            }
            #endif
        }
    }
}

/// Name, version and what the app does
struct AboutSection: View {
    var body: some View {
        Section("About") {
            HStack(spacing: 14) {
                Image(systemName: "sparkles")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: Brand.name).font(.headline)
                    Text("Version \(Brand.version)").font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("Creates pictures entirely on this device with Core ML. Nothing you type or make leaves it.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
