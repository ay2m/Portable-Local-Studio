import SwiftUI

/// Model picker with status light, plus Add and Delete, at the top of the Create screen
struct ModelBar: View {
    @Environment(ModelCatalog.self) private var catalog
    @Environment(ImageGenerator.self) private var generator
    @Binding var isImporting: Bool
    @State private var confirmDelete: StudioModel?

    var body: some View {
        HStack(spacing: 10) {
            Menu {
                if catalog.models.isEmpty {
                    Text("No models yet")
                }
                ForEach(catalog.models) { model in
                    Button {
                        Task { await catalog.load(model) }
                    } label: {
                        if generator.loadedModel == model {
                            Label("\(model.name) · \(model.sizeLabel)", systemImage: "checkmark")
                        } else {
                            Text(verbatim: "\(model.name) · \(model.sizeLabel)")
                        }
                    }
                }
                Divider()
                Button {
                    isImporting = true
                } label: {
                    Label("Add a model…", systemImage: "plus")
                }
                if let model = generator.loadedModel {
                    Button {
                        generator.unload()
                    } label: {
                        Label("Unload to free memory", systemImage: "eject")
                    }
                    if model.canDelete {
                        Button(role: .destructive) {
                            confirmDelete = model
                        } label: {
                            Label("Delete this model", systemImage: "trash")
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    statusLight
                    if let model = generator.loadedModel {
                        Text(verbatim: model.name).lineLimit(1).truncationMode(.middle)
                    } else if case .loading(let name) = generator.phase {
                        Text("Loading \(name)…").lineLimit(1).truncationMode(.middle)
                    } else {
                        Text("Choose a model")
                    }
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .glassCapsule(interactive: true)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            // Shrink (and truncate the name) instead of forcing the page wider than the screen
            .fixedSize(horizontal: false, vertical: true)
            .disabled(generator.isBusy || catalog.isImporting)
            .accessibilityLabel(Text("Model"))

            if catalog.isImporting {
                ProgressView().controlSize(.small)
                Text("Adding the model…").font(.subheadline).foregroundStyle(.secondary)
            } else if let model = generator.loadedModel {
                // Show both badges, one, or none, whatever fits next to the name
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        if model.capabilities.family == .sdxl { Badge(text: "SDXL", tint: .purple) }
                        if let quantization = model.quantizationLabel { Badge(text: quantization) }
                        if model.supportsImageToImage {
                            Badge(text: String(localized: "Image-to-image"), symbol: "photo", tint: Theme.accent)
                        }
                    }
                    if model.supportsImageToImage {
                        Badge(text: String(localized: "Image-to-image"), symbol: "photo", tint: Theme.accent)
                    }
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            Spacer(minLength: 0)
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
    }

    private var statusLight: some View {
        let color: Color = {
            switch generator.phase {
            case .loading: return .yellow
            case .failed: return .orange
            default: return generator.loadedModel == nil ? Color.secondary.opacity(0.5) : .green
            }
        }()
        return Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .shadow(color: color.opacity(0.6), radius: 3)
    }
}
