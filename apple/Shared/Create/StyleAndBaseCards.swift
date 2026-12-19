import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// One-tap looks that add words to the description
struct StyleCard: View {
    @Environment(CreateSession.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Style", symbol: "paintpalette") {
                if session.styleID != PromptStyle.none.id {
                    Button("Clear") { withAnimation(.snappy) { session.styleID = PromptStyle.none.id } }
                        .buttonStyle(.borderless)
                        .font(.subheadline)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PromptStyle.all) { style in
                        Chip(title: style.title, symbol: style.symbol, isSelected: session.styleID == style.id) {
                            withAnimation(.snappy) { session.styleID = style.id }
                        }
                    }
                }
                .padding(.vertical, 2)
                .padding(.horizontal, 6)
            }
            .padding(.horizontal, -6)
            .horizontalScrollFade()
            if session.styleID != PromptStyle.none.id {
                Text(verbatim: session.effectivePrompt)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .forceLeftToRight()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
        }
        .card()
    }
}

/// Image-to-image: start from a photo, file, pasted or dropped picture
struct BaseImageCard: View {
    @Environment(CreateSession.self) private var session
    @Environment(ImageGenerator.self) private var generator
    @State private var isDropTargeted = false

    var body: some View {
        @Bindable var session = session
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Base image", symbol: "photo.badge.plus") {
                if session.baseImage != nil {
                    Button(role: .destructive) {
                        withAnimation(.snappy) { session.baseImage = nil }
                    } label: {
                        Label("Remove base image", systemImage: "xmark.circle.fill")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Remove base image"))
                }
            }

            if let baseImage = session.baseImage {
                HStack(alignment: .top, spacing: 14) {
                    Image(decorative: baseImage, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.smallCornerRadius, style: .continuous))
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Starting from your picture").font(.subheadline.weight(.medium))
                        LabeledSlider(title: "Strength", value: $session.strength, range: 0.1...0.95, step: 0.05,
                                      hint: "Low keeps your picture; high repaints it more.") {
                            Text(session.strength, format: .number.precision(.fractionLength(2)))
                        }
                    }
                }
                if session.hasBaseImageProblem {
                    Label("This model has no VAEEncoder, so it can't start from a picture.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
            } else {
                ImageSourceButtons(
                    onImage: { session.baseImage = $0 },
                    onError: { session.errorMessage = $0 }
                )
                Text("Optional: start from your own picture and let the model change it.")
                    .font(.caption).foregroundStyle(.secondary)
                #if os(macOS)
                Text("You can also drop a picture here.")
                    .font(.caption).foregroundStyle(.secondary)
                #endif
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
            setBaseImage { try BaseImage.load(from: data) }
        }
    }

    private func setBaseImage(_ load: @escaping () async throws -> CGImage) {
        Task {
            do {
                let image = try await load()
                withAnimation(.snappy) { session.baseImage = image }
            } catch {
                session.errorMessage = error.localizedDescription
            }
        }
    }
}
