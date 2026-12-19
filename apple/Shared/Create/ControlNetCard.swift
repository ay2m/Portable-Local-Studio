import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Photos, Files and Paste buttons that hand back a loaded picture. Used by the base image and ControlNet cards.
struct ImageSourceButtons: View {
    let onImage: (CGImage) -> Void
    let onError: (String) -> Void
    var photosTitle: LocalizedStringKey = "Add base image"

    @State private var photoItem: PhotosPickerItem?
    @State private var isPickingFile = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { buttons }
            VStack(alignment: .leading, spacing: 8) { buttons }
        }
        .adaptiveGlassButtonStyle()
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.image], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { load { try BaseImage.load(from: url) } }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            load { try BaseImage.load(from: try await item.loadTransferable(type: Data.self) ?? Data()) }
            photoItem = nil
        }
    }

    @ViewBuilder
    private var buttons: some View {
        PhotosPicker(selection: $photoItem, matching: .images) {
            Label(photosTitle, systemImage: "photo.badge.plus")
        }
        Button { isPickingFile = true } label: {
            Label("From a file…", systemImage: "folder")
        }
        Button {
            load {
                guard let image = try BaseImage.fromPasteboard() else { throw GeneratorError.unreadableImage }
                return image
            }
        } label: {
            Label("Paste", systemImage: "doc.on.clipboard")
        }
    }

    private func load(_ work: @escaping () async throws -> CGImage) {
        Task {
            do {
                let image = try await work()
                withAnimation(.snappy) { onImage(image) }
            } catch {
                onError(error.localizedDescription)
            }
        }
    }
}

/// ControlNet: steer the layout with a guide picture. Only shown for models that ship ControlNets.
struct ControlNetCard: View {
    @Environment(CreateSession.self) private var session
    @Environment(ImageGenerator.self) private var generator
    @State private var isDropTargeted = false

    var body: some View {
        if let controlNets = session.capabilities?.controlNets, !controlNets.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("ControlNet", symbol: "point.topleft.down.to.point.bottomright.curvepath") {
                    if session.guideImage != nil {
                        Button(role: .destructive) {
                            withAnimation(.snappy) { session.guideImage = nil }
                        } label: {
                            Label("Remove guide picture", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                    }
                }

                HStack {
                    Text("Guide type").font(.subheadline.weight(.medium))
                    Spacer(minLength: 8)
                    Picker("Guide type", selection: Binding(
                        get: { session.controlNetName.flatMap { controlNets.contains($0) ? $0 : nil } },
                        set: { session.controlNetName = $0 }
                    )) {
                        Text("Off").tag(String?.none)
                        ForEach(controlNets, id: \.self) { name in
                            Text(verbatim: Self.displayName(name)).tag(Optional(name))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }

                if session.controlNetName != nil {
                    if let guide = session.guideImage {
                        HStack(alignment: .top, spacing: 14) {
                            Image(decorative: guide, scale: 1)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 96, height: 96)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.smallCornerRadius, style: .continuous))
                            Text("The picture keeps its layout while your description sets the content and style.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        ImageSourceButtons(
                            onImage: { session.guideImage = $0 },
                            onError: { session.errorMessage = $0 },
                            photosTitle: "Add guide picture"
                        )
                        if let base = session.baseImage {
                            Button {
                                session.guideImage = base
                            } label: {
                                Label("Use the base image", systemImage: "arrow.turn.down.right")
                            }
                            .buttonStyle(.borderless)
                            .font(.subheadline)
                        }
                        Text(Self.hint(for: session.controlNetName))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if session.controlNetName != generator.loadedOptions?.controlNets.first, session.guideImage != nil {
                        Label("The model reloads with this ControlNet when you generate.", systemImage: "arrow.clockwise")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Pick a guide type to steer the composition with a picture, like edges, depth or a pose.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .card()
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                        .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                }
            }
            .onImageDrop(isTargeted: $isDropTargeted) { data in
                if let image = try? BaseImage.load(from: data) {
                    withAnimation(.snappy) { session.guideImage = image }
                }
            }
        }
    }

    /// "LllyasvielSdControlnetCanny" or "lllyasviel_sd-controlnet_canny" -> "Canny"
    static func displayName(_ name: String) -> String {
        let lower = name.lowercased()
        for (key, title) in [("canny", "Canny edges"), ("depth", "Depth"), ("openpose", "Pose"), ("pose", "Pose"),
                             ("scribble", "Scribble"), ("lineart", "Line art"), ("mlsd", "Straight lines"),
                             ("seg", "Segmentation"), ("normal", "Normal map"), ("softedge", "Soft edges"),
                             ("hed", "Soft edges"), ("tile", "Tile"), ("inpaint", "Inpaint"), ("shuffle", "Shuffle")]
            where lower.contains(key) {
            return title
        }
        return name
    }

    private static func hint(for name: String?) -> LocalizedStringKey {
        let lower = name?.lowercased() ?? ""
        if lower.contains("canny") || lower.contains("lineart") || lower.contains("scribble") || lower.contains("mlsd") {
            return "Use a black picture with white lines (an edge map or a sketch)."
        }
        if lower.contains("depth") { return "Use a depth map: near is bright, far is dark." }
        if lower.contains("pose") { return "Use a pose skeleton picture." }
        return "Use a guide picture made for this ControlNet."
    }
}
