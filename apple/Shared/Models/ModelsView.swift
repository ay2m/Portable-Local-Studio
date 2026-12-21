import SwiftUI
import UniformTypeIdentifiers

/// All Core ML models on this device: what they can do, which is loaded, add and remove them
struct ModelsView: View {
    @Environment(ModelCatalog.self) private var catalog
    @Environment(ImageGenerator.self) private var generator
    @Environment(ModelStore.self) private var store
    @State private var isImporting = false
    #if os(macOS)
    @State private var isImportingFolder = false
    #endif
    @State private var confirmDelete: StudioModel?
    @State private var isDropTargeted = false

    var body: some View {
        List {
            if catalog.hasScanned, catalog.models.isEmpty, !catalog.isImporting {
                Section {
                    Label("No models yet. Get one from the list below, or add your own.", systemImage: "shippingbox")
                        .foregroundStyle(.secondary)
                }
            }
            if !catalog.models.isEmpty {
                Section {
                    ForEach(catalog.models) { model in
                        row(model)
                    }
                } header: {
                    Text("On this device")
                } footer: {
                    Text("\(catalog.models.count) models · \(Format.bytes(catalog.totalSize))")
                }
            }

            if let model = generator.loadedModel {
                Section("Loaded now") {
                    LabeledContent("Model") { Text(verbatim: model.name) }
                    LabeledContent("Type") { Text(verbatim: "\(model.capabilities.family.label) · \(model.capabilities.sizeLabel)").forceLeftToRight() }
                    if let controlNet = generator.loadedOptions?.controlNets.first {
                        LabeledContent("ControlNet") { Text(verbatim: ControlNetCard.displayName(controlNet)) }
                    }
                    if generator.loadedOptions?.multilingual == true {
                        LabeledContent("Text encoder") { Text("Multilingual") }
                    }
                    if let units = generator.loadedComputeUnits {
                        LabeledContent("Runs on") { Text(units.title) }
                    }
                    if let seconds = generator.lastLoadDuration {
                        LabeledContent("Load time") { Text(verbatim: "\(Format.seconds(seconds)) s").forceLeftToRight() }
                    }
                    Button("Unload to free memory", systemImage: "eject") { generator.unload() }
                        .disabled(generator.isBusy)
                }
            }

            Section {
                Button {
                    isImporting = true
                } label: {
                    Label("Add a model…", systemImage: "plus.circle.fill")
                }
                .disabled(catalog.isImporting)
                if catalog.isImporting {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Adding the model…").foregroundStyle(.secondary)
                    }
                }
                #if os(macOS)
                Button {
                    isImportingFolder = true
                } label: {
                    Label("Import from folder…", systemImage: "folder.badge.plus")
                }
                .disabled(catalog.isImporting)
                Button {
                    PlatformActions.open(ModelLibrary.importedModelsDirectory)
                } label: {
                    Label("Open Models Folder", systemImage: "folder")
                }
                #endif
            } header: {
                Text("Add models")
            } footer: {
                #if os(iOS)
                Text("Add a CoreML model folder or .zip (for example cyberrealistic-6bit.coreml.zip) from the Files app. You can also copy model folders into this app from Finder on your Mac.")
                #else
                Text("Add a CoreML model folder or .zip, or unzip one into the studio's app/models folder. You can also drop one onto this window.")
                #endif
            }

            ModelStoreSections()

            Section("What makes a model work here") {
                Label("A folder with TextEncoder, Unet and VAEDecoder .mlmodelc, plus vocab.json and merges.txt", systemImage: "checklist")
                Label("Models with a VAEEncoder can also start from a picture", systemImage: "photo")
                Label("6-bit and palettized models are smaller and fit on iPhone", systemImage: "iphone")
                Label("SDXL models make 1024-pixel pictures; they need a Mac or a recent iPad with plenty of memory", systemImage: "rectangle.expand.vertical")
                Label("Put ControlNet models in a controlnet folder inside the model folder", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                #if os(macOS)
                Label("Import from folder adds every CoreML model and .zip in it. .safetensors files (such as LoRAs) are skipped because Core ML can't load them without conversion", systemImage: "doc.badge.gearshape")
                #endif
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }

        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: Theme.cornerRadius)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 3, dash: [10, 8]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadDataRepresentation(for: .fileURL) { data, _ in
                guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in await catalog.importModel(url) }
            }
            return true
        }
        .themedListBackground()
        .navigationTitle(Text("Models"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await catalog.refresh(autoLoad: false) }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .refreshable { await catalog.refresh(autoLoad: false) }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.folder, .zip], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { Task { await catalog.importModel(url) } }
        }
        #if os(macOS)
        .fileImporter(isPresented: $isImportingFolder, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { Task { await catalog.importAll(from: url) } }
        }
        #endif
        .alert(String(localized: "Something went wrong"), isPresented: Binding(get: { catalog.errorMessage != nil }, set: { if !$0 { catalog.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: catalog.errorMessage ?? "")
        }
        .alert(String(localized: "Download failed"), isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: store.errorMessage ?? "")
        }
        .confirmationDialog(
            Text("Delete this model?"),
            isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
            presenting: confirmDelete
        ) { model in
            Button("Delete", role: .destructive) { Task { await catalog.delete(model) } }
        } message: { model in
            Text("\(model.name) (\(model.sizeLabel)) will be removed from this device.")
        }
        .task { if !catalog.hasScanned { await catalog.refresh(autoLoad: false) } }
    }

    @ViewBuilder
    private func badges(_ model: StudioModel) -> some View {
        let caps = model.capabilities
        Badge(text: caps.family.label, tint: caps.family == .sdxl ? .purple : .secondary)
        Badge(text: caps.sizeLabel)
        Badge(text: model.source.title, symbol: model.source.symbol)
        if let quantization = model.quantizationLabel { Badge(text: quantization) }
        if model.supportsImageToImage { Badge(text: String(localized: "Image-to-image"), tint: Theme.accent) }
        if !caps.controlNets.isEmpty {
            Badge(text: "ControlNet × \(caps.controlNets.count)", tint: .blue)
        } else if caps.acceptsControlNet {
            Badge(text: String(localized: "ControlNet ready"), tint: .blue)
        }
        if caps.hasRefiner { Badge(text: String(localized: "Refiner"), tint: .purple) }
        if caps.supportsMultilingual { Badge(text: String(localized: "Multilingual"), symbol: "globe", tint: .teal) }
    }

    @ViewBuilder
    private func row(_ model: StudioModel) -> some View {
        let isLoaded = generator.loadedModel == model
        let isLoading: Bool = {
            if case .loading(let name) = generator.phase { return name == model.name }
            return false
        }()
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isLoaded ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(.quaternary))
                    .frame(width: 42, height: 42)
                Image(systemName: isLoaded ? "checkmark" : "cpu")
                    .font(.headline)
                    .foregroundStyle(isLoaded ? .white : .secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: model.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: model.sizeLabel).font(.caption).foregroundStyle(.secondary)
                FlowLayout(spacing: 6) { badges(model) }
            }
            Spacer(minLength: 8)
            if isLoading {
                ProgressView().controlSize(.small)
            } else if !isLoaded {
                Button("Load") { Task { await catalog.load(model) } }
                    .buttonStyle(.bordered)
                    .disabled(generator.isBusy)
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            if !isLoaded {
                Button("Load", systemImage: "play") { Task { await catalog.load(model) } }
            }
            #if os(macOS)
            Button("Show in Finder", systemImage: "folder") { PlatformActions.revealInFinder(model.url) }
            #endif
            if model.canDelete {
                Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = model }
            }
        }
        .swipeActions {
            if model.canDelete {
                Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = model }
            }
        }
    }
}
