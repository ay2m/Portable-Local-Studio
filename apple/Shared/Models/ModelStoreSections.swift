import SwiftUI

/// The Model Store, shown as sections inside the Models list: models, ControlNet modules and tools
struct ModelStoreSections: View {
    @Environment(ModelStore.self) private var store
    @Environment(ModelCatalog.self) private var catalog
    @Environment(ImageGenerator.self) private var generator
    @State private var controlNetTargetURL: URL?

    var body: some View {
        Section {
            ForEach(StoreItem.diffusionModels) { item in
                StoreRow(item: item, target: nil)
            }
        } header: {
            Text("Get models")
        } footer: {
            Text("Downloads come straight from Hugging Face. Models marked ControlNet can follow a guide picture once you add modules below.")
        }

        Section {
            if store.controlNetTargets.isEmpty {
                Label("Download a model marked ControlNet above first. Modules are added to one model at a time.", systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Picker("Add to", selection: Binding(
                    get: { target?.url },
                    set: { controlNetTargetURL = $0 }
                )) {
                    ForEach(store.controlNetTargets) { model in
                        Text(verbatim: model.name).tag(Optional(model.url))
                    }
                }
                ForEach(StoreItem.controlNets) { item in
                    StoreRow(item: item, target: target)
                }
            }
        } header: {
            Text("ControlNet modules")
        } footer: {
            Text("About 640 MB each. They work with the SD 1.5 ControlNet models above.")
        }

        Section {
            ForEach(StoreItem.tools) { item in
                StoreRow(item: item, target: nil)
            }
        } header: {
            Text("Tools")
        } footer: {
            Text("Tools work on pictures in the Gallery (Enhance) and on videos in the Video tab.")
        }
    }

    /// The model ControlNet modules go into: the chosen one, else the loaded one, else the first
    private var target: StudioModel? {
        let targets = store.controlNetTargets
        if let url = controlNetTargetURL, let chosen = targets.first(where: { $0.url == url }) { return chosen }
        if let loaded = generator.loadedModel, targets.contains(loaded) { return loaded }
        return targets.first
    }
}

/// One downloadable item with its state: Get, progress with Cancel, or Installed
private struct StoreRow: View {
    let item: StoreItem
    let target: StudioModel?
    @Environment(ModelStore.self) private var store
    @State private var confirmRemove = false

    var body: some View {
        let download = store.downloads[item.id]
        let installed = store.isInstalled(item, in: target)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: item.title).font(.body.weight(.medium))
                    Text(verbatim: item.summary).font(.caption).foregroundStyle(.secondary)
                    FlowLayout(spacing: 6) {
                        ForEach(item.badges, id: \.self) { badge in
                            Badge(text: badge, tint: badge == "ControlNet" ? .blue : .secondary)
                        }
                        Badge(text: item.sizeLabel, symbol: "arrow.down.circle")
                    }
                    if let note = item.note {
                        Text(verbatim: note).font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 8)
                trailing(download: download, installed: installed)
            }
            if let download {
                ProgressView(value: download.stage == .installing ? nil : download.fraction)
                Text(progressText(download))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Link(destination: item.pageURL) { Label("Open on Hugging Face", systemImage: "safari") }
            if installed, isRemovable {
                Button("Remove", systemImage: "trash", role: .destructive) { confirmRemove = true }
            }
        }
        .confirmationDialog(Text("Remove \(item.title)?"), isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { remove() }
        }
    }

    @ViewBuilder
    private func trailing(download: ModelStore.Download?, installed: Bool) -> some View {
        if download != nil {
            Button(role: .cancel) {
                store.cancel(item)
            } label: {
                Image(systemName: "xmark.circle.fill").font(.title3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Cancel download"))
            .disabled(download?.stage == .installing)
        } else if installed {
            Label("Installed", systemImage: "checkmark.circle.fill")
                .labelStyle(.iconOnly)
                .font(.title3)
                .foregroundStyle(.green)
                .accessibilityLabel(Text("Installed"))
        } else if case .tool(let tool) = item.kind, !tool.isAvailableOnThisSystem {
            Text("Needs newer system").font(.caption).foregroundStyle(.secondary)
        } else {
            Button("Get") { store.install(item, into: target) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
    }

    private var isRemovable: Bool {
        switch item.kind {
        case .tool, .controlNet: return true
        // Downloaded models are removed from the list above, like any imported model
        case .diffusion: return false
        }
    }

    private func remove() {
        switch item.kind {
        case .tool(let tool):
            store.uninstallTool(tool)
        case .controlNet:
            guard let target, case .zip(let file) = item.payload else { return }
            let name = (file as NSString).lastPathComponent.replacingOccurrences(of: ".zip", with: "")
            Task { await store.removeControlNet(name, from: target) }
        case .diffusion:
            break
        }
    }

    private func progressText(_ download: ModelStore.Download) -> String {
        switch download.stage {
        case .installing:
            return String(localized: "Installing…")
        case .downloading:
            let received = ByteCountFormatter.string(fromByteCount: download.received, countStyle: .file)
            let total = ByteCountFormatter.string(fromByteCount: download.total, countStyle: .file)
            return "\(received) / \(total) · \(Int(download.fraction * 100))%"
        }
    }
}
