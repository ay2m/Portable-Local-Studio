import SwiftUI

/// The big square that shows the empty state, live progress, and finished pictures with their actions
struct ResultCanvas: View {
    @Environment(CreateSession.self) private var session
    @Environment(ImageGenerator.self) private var generator
    @State private var isComparing = false
    @State private var savedToPhotos = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            canvas
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)

            if session.results.count > 1 { batchStrip }
            if let result = session.selectedResult, !generator.isGenerating { actions(for: result) }
        }
    }

    // MARK: Canvas

    @ViewBuilder
    private var canvas: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.cornerRadius + 4, style: .continuous)
                .fill(.quaternary.opacity(0.5))

            if let preview = generator.previewImage, generator.isGenerating {
                Image(decorative: preview, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .blur(radius: 2)
                    .transition(.opacity)
            } else if let result = session.selectedResult {
                if isComparing, let base = result.request.startingImage {
                    CompareSlider(before: base, after: result.image)
                } else {
                    Image(decorative: result.image, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .transition(.opacity)
                        .accessibilityLabel(Text(verbatim: result.request.userPrompt ?? result.request.prompt))
                }
            } else if !generator.isGenerating {
                placeholder
            }

            if generator.isGenerating || session.isRunning, generator.phase != .idle {
                progressOverlay
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius + 4, style: .continuous))
        .animation(.smooth, value: session.selectedResultID)
        .animation(.smooth, value: generator.previewImage != nil)
    }

    private var placeholder: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.accentGradient).frame(width: 72, height: 72)
                Image(systemName: "sparkles")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolEffect(.pulse, options: .repeating, isActive: generator.loadedModel != nil)
            }
            Text("Your picture appears here")
                .font(.headline)
            Text("Describe it, pick a style, then tap Generate.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
    }

    private var progressOverlay: some View {
        VStack(spacing: 12) {
            if case .generating(let step, let total) = generator.phase {
                ZStack {
                    Circle().stroke(.white.opacity(0.25), lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: generator.progress ?? 0)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.2), value: generator.progress)
                    Text(verbatim: "\(Int(((generator.progress ?? 0) * 100).rounded()))%")
                        .font(.headline.monospacedDigit())
                        .forceLeftToRight()
                }
                .frame(width: 76, height: 76)
                Text("Step \(step) of \(total)").font(.subheadline.monospacedDigit())
                if session.batchCount > 1, session.batchPosition > 0 {
                    Text("Image \(session.batchPosition) of \(session.batchCount)").font(.caption)
                }
                if let left = generator.estimatedSecondsLeft {
                    Text("About \(Format.duration(left)) left").font(.caption).foregroundStyle(.secondary)
                }
            } else if case .loading(let name) = generator.phase {
                ProgressView().controlSize(.large)
                Text("Loading \(name)…").font(.subheadline)
            }
        }
        .padding(20)
        .glassPanel()
        .padding()
        // VoiceOver reads the progress as one sentence instead of separate fragments
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
    }

    // MARK: Batch strip

    private var batchStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(session.results) { result in
                    Button {
                        session.selectedResultID = result.id
                    } label: {
                        Image(decorative: result.image, scale: 1)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(session.selectedResult?.id == result.id ? Theme.accent : .clear, lineWidth: 2.5)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Seed \(String(result.seed))"))
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: Actions

    @ViewBuilder
    private func actions(for result: GeneratedImage) -> some View {
        let image = Image(decorative: result.image, scale: 1)
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actionButtons(result, image: image) }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { actionButtons(result, image: image) }.padding(.vertical, 2)
                }
            }
            .adaptiveGlassButtonStyle()
            .controlSize(.regular)

            HStack(spacing: 6) {
                Text("\(result.duration, specifier: "%.1f") s · seed \(String(result.seed))")
                if result.savedURL != nil {
                    Text(verbatim: "·")
                    Label("Saved to the gallery", systemImage: "checkmark.circle.fill")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(.green)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .forceLeftToRight()
        }
    }

    @ViewBuilder
    private func actionButtons(_ result: GeneratedImage, image: Image) -> some View {
        if let url = result.savedURL {
            ShareLink(item: url, preview: SharePreview(Text("Generated image"), image: image)) {
                Label("Share or save", systemImage: "square.and.arrow.up")
            }
        } else {
            ShareLink(item: image, preview: SharePreview(Text("Generated image"), image: image)) {
                Label("Share or save", systemImage: "square.and.arrow.up")
            }
            Button {
                session.save(result)
            } label: {
                Label("Save to gallery", systemImage: "tray.and.arrow.down")
            }
        }
        ShareCardButton(
            image: result.image,
            prompt: result.request.userPrompt ?? result.request.prompt,
            styleID: result.request.styleID,
            id: result.id
        )
        Button {
            Task { await session.variations(of: result) }
        } label: {
            Label("Variations", systemImage: "square.grid.2x2")
        }
        .disabled(!session.canGenerate)
        Button {
            session.reuseSeed(result.seed)
        } label: {
            Label("Reuse seed", systemImage: "dice")
        }
        Button {
            session.useAsBase(result.image)
        } label: {
            Label("Use as base", systemImage: "photo.on.rectangle")
        }
        if result.request.startingImage != nil {
            Toggle(isOn: $isComparing.animation(.snappy)) {
                Label("Compare", systemImage: "rectangle.split.2x1")
            }
            .toggleStyle(.button)
        }
        Menu {
            Button {
                PlatformActions.copy(result.image)
            } label: {
                Label("Copy image", systemImage: "doc.on.doc")
            }
            Button {
                PlatformActions.copy(result.request.prompt)
            } label: {
                Label("Copy prompt", systemImage: "text.quote")
            }
            if let url = result.savedURL {
                #if os(macOS)
                Button {
                    PlatformActions.revealInFinder(url)
                } label: {
                    Label("Show in Finder", systemImage: "folder")
                }
                #else
                Button {
                    Task {
                        do {
                            try await PlatformActions.saveToPhotos(fileURL: url)
                            savedToPhotos.toggle()
                        } catch {
                            session.errorMessage = error.localizedDescription
                        }
                    }
                } label: {
                    Label("Save to Photos", systemImage: "photo.badge.arrow.down")
                }
                #endif
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        #if os(iOS)
        .sensoryFeedback(.success, trigger: savedToPhotos)
        #endif
    }
}

/// Drag the handle to compare the starting picture with the result
struct CompareSlider: View {
    let before: CGImage
    let after: CGImage
    @State private var position: CGFloat = 0.5

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Image(decorative: after, scale: 1).resizable().scaledToFit()
                Image(decorative: before, scale: 1).resizable().scaledToFit()
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: width * position)
                    }
                Rectangle()
                    .fill(.white)
                    .frame(width: 2)
                    .shadow(radius: 2)
                    .offset(x: width * position - 1)
                Circle()
                    .fill(.white)
                    .frame(width: 30, height: 30)
                    .overlay(Image(systemName: "arrow.left.and.right").font(.caption.bold()).foregroundStyle(.black))
                    .shadow(radius: 3)
                    .offset(x: width * position - 15)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                position = min(max(value.location.x / max(width, 1), 0), 1)
            })
            .overlay(alignment: .topLeading) { tag("Before").padding(10) }
            .overlay(alignment: .topTrailing) { tag("After").padding(10) }
        }
        // The slider is about pictures, not reading order
        .forceLeftToRight()
        .accessibilityElement()
        .accessibilityLabel(Text("Before and after comparison"))
        .accessibilityValue(Text(verbatim: "\(Int(position * 100))%"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: position = min(position + 0.1, 1)
            case .decrement: position = max(position - 0.1, 0)
            @unknown default: break
            }
        }
    }

    private func tag(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.45), in: Capsule())
            .foregroundStyle(.white)
    }
}
