import SwiftUI

/// One picture at a time, with everything it was made with and what you can do with it.
/// Swipe (iPhone) or use the arrow keys (Mac) to move through the gallery.
struct GalleryDetailView: View {
    @State private var items: [GalleryStore.Item]
    @State private var currentURL: URL

    @Environment(GalleryStore.self) private var gallery
    @Environment(CreateSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.layoutDirection) private var layoutDirection

    @State private var image: CGImage?
    @State private var zoom: CGFloat = 1
    @State private var showsInfo = true
    @State private var confirmDelete = false
    @State private var copiedPrompt = false
    @State private var savedToPhotos = false
    @State private var errorMessage: String?
    @State private var runningTool: ImageTool?
    @State private var missingTool: ImageTool?
    @State private var toolTask: Task<Void, Never>?
    @Environment(ModelStore.self) private var store

    init(items: [GalleryStore.Item], initial: GalleryStore.Item) {
        _items = State(initialValue: items.contains(initial) ? items : [initial] + items)
        _currentURL = State(initialValue: initial.url)
    }

    private var index: Int { items.firstIndex { $0.url == currentURL } ?? 0 }
    /// The live item (favorites and metadata may have changed since the list was captured)
    private var item: GalleryStore.Item? { gallery.item(for: currentURL) ?? items.first { $0.url == currentURL } }

    var body: some View {
        NavigationStack {
            Group {
                if let item {
                    content(item)
                } else {
                    ContentUnavailableView("This image was deleted", systemImage: "trash")
                }
            }
            .navigationTitle(Text(verbatim: "\(index + 1) / \(items.count)"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbar }
        }
        #if os(macOS)
        .frame(minWidth: 720, idealWidth: 960, minHeight: 560, idealHeight: 720)
        #endif
        .task(id: currentURL) {
            zoom = 1
            let url = currentURL
            // Show the cached thumbnail at once, then swap in the full picture
            image = GalleryStore.thumbnail(for: url)
            if let full = await Task.detached(priority: .userInitiated, operation: { GalleryStore.fullImage(at: url) }).value {
                image = full
            }
        }
        .confirmationDialog(Text("Delete this image?"), isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { deleteCurrent() }
        }
        .alert(String(localized: "Something went wrong"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: errorMessage ?? "")
        }
        #if os(iOS)
        .sensoryFeedback(.success, trigger: savedToPhotos)
        #endif
    }

    // MARK: Layout

    @ViewBuilder
    private func content(_ item: GalleryStore.Item) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                imageArea.frame(minWidth: 420)
                if showsInfo {
                    Divider()
                    ScrollView { infoPanel(item).padding(20) }
                        .frame(width: 320)
                }
            }
            ScrollView {
                VStack(spacing: 16) {
                    imageArea.aspectRatio(1, contentMode: .fit)
                    if showsInfo { infoPanel(item) }
                }
                .padding(16)
            }
        }
    }

    private var imageArea: some View {
        ZStack {
            Color.black.opacity(0.04)
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .scaleEffect(zoom)
                    .gesture(MagnifyGesture().onChanged { zoom = min(max($0.magnification, 1), 4) }.onEnded { _ in
                        withAnimation(.spring) { if zoom < 1.1 { zoom = 1 } }
                    })
                    .onTapGesture(count: 2) { withAnimation(.spring) { zoom = zoom > 1 ? 1 : 2 } }
                    .padding(16)
            } else {
                ProgressView()
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 40).onEnded { value in
                guard zoom <= 1, abs(value.translation.width) > abs(value.translation.height) else { return }
                // Swiping follows reading direction: in Arabic, swiping right moves forward
                let forward = layoutDirection == .rightToLeft ? value.translation.width > 0 : value.translation.width < 0
                step(forward ? 1 : -1)
            }
        )
        .overlay(alignment: .leading) { pagerButton(-1) }
        .overlay(alignment: .trailing) { pagerButton(1) }
    }

    @ViewBuilder
    private func pagerButton(_ delta: Int) -> some View {
        let target = index + delta
        if items.indices.contains(target) {
            Button {
                step(delta)
            } label: {
                Image(systemName: delta < 0 ? "chevron.backward" : "chevron.forward")
                    .font(.title3.weight(.semibold))
                    .frame(width: 40, height: 40)
                    .glassCapsule(interactive: true)
            }
            .buttonStyle(.plain)
            .padding(12)
            .keyboardShortcut(delta < 0 ? .leftArrow : .rightArrow, modifiers: [])
            .accessibilityLabel(Text(delta < 0 ? "Previous image" : "Next image"))
        }
    }

    private func step(_ delta: Int) {
        let target = index + delta
        guard items.indices.contains(target) else { return }
        withAnimation(.snappy) { currentURL = items[target].url }
    }

    // MARK: Info

    @ViewBuilder
    private func infoPanel(_ item: GalleryStore.Item) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            actionGrid(item)

            if let metadata = item.metadata {
                if let prompt = metadata.userPrompt ?? metadata.prompt {
                    infoBlock("Description") {
                        Text(verbatim: prompt).textSelection(.enabled).forceLeftToRight()
                    }
                }
                if let style = metadata.styleID {
                    infoBlock("Style") { Text(PromptStyle.with(id: style).title) }
                }
                if let negative = metadata.negativePrompt, !negative.isEmpty {
                    infoBlock("Things to avoid") {
                        Text(verbatim: negative).textSelection(.enabled).forceLeftToRight()
                    }
                }
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    if let seed = metadata.seed { row("Seed", String(seed)) }
                    if let steps = metadata.steps { row("Steps", String(steps)) }
                    if let guidance = metadata.guidance { row("Guidance", guidance.formatted(.number.precision(.fractionLength(1)))) }
                    if let sampler = metadata.sampler { row("Sampler", sampler) }
                    if let width = metadata.width, let height = metadata.height { row("Size", "\(width) × \(height)") }
                    if metadata.isImageToImage, let strength = metadata.strength {
                        row("Strength", strength.formatted(.number.precision(.fractionLength(2))))
                    }
                    if let model = metadata.model { row("Model", model) }
                    if let controlNet = metadata.controlNet { row("ControlNet", controlNet) }
                    if let edit = metadata.edit { row("Enhanced", ImageTool(rawValue: edit)?.title ?? edit) }
                    if let duration = metadata.duration { row("Time", "\(Format.seconds(duration)) s") }
                }
                .font(.callout)
            } else {
                Text("No details were saved with this image.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                row("Created", item.date.formatted(date: .abbreviated, time: .shortened))
                row("File", Format.bytes(item.sizeBytes))
            }
            .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionGrid(_ item: GalleryStore.Item) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
            enhanceMenu(item)
            if let metadata = item.metadata {
                Button {
                    session.remix(metadata)
                    router.section = .create
                    dismiss()
                } label: {
                    Label("Remix", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            Button {
                guard let image else { return }
                session.useAsBase(image)
                router.section = .create
                dismiss()
            } label: {
                Label("Use as base", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity)
            }
            Button {
                gallery.toggleFavorite(item)
            } label: {
                Label(gallery.isFavorite(item) ? "Favorited" : "Favorite", systemImage: gallery.isFavorite(item) ? "heart.fill" : "heart")
                    .frame(maxWidth: .infinity)
            }
            if let prompt = item.metadata?.prompt {
                Button {
                    PlatformActions.copy(prompt)
                    copiedPrompt.toggle()
                } label: {
                    Label("Copy prompt", systemImage: "text.quote").frame(maxWidth: .infinity)
                }
                #if os(iOS)
                .sensoryFeedback(.success, trigger: copiedPrompt)
                #endif
            }
            if let image {
                ShareCardButton(
                    image: image,
                    prompt: item.metadata?.userPrompt ?? item.metadata?.prompt ?? "",
                    styleID: item.metadata?.styleID,
                    // Re-render when the full-size picture replaces the thumbnail
                    id: "\(item.url.path)#\(image.width)"
                )
                .frame(maxWidth: .infinity)
                Button {
                    PlatformActions.copy(image)
                } label: {
                    Label("Copy image", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
                }
            }
            #if os(iOS)
            Button {
                Task {
                    do {
                        try await PlatformActions.saveToPhotos(fileURL: item.url)
                        savedToPhotos.toggle()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            } label: {
                Label("Save to Photos", systemImage: "photo.badge.arrow.down").frame(maxWidth: .infinity)
            }
            #else
            Button {
                PlatformActions.revealInFinder(item.url)
            } label: {
                Label("Show in Finder", systemImage: "folder").frame(maxWidth: .infinity)
            }
            #endif
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
    }

    // MARK: Enhance

    @ViewBuilder
    private func enhanceMenu(_ item: GalleryStore.Item) -> some View {
        if let runningTool {
            Button {
                toolTask?.cancel()
            } label: {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(verbatim: runningTool.title).lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
            .accessibilityHint(Text("Stops the tool"))
        } else {
            Menu {
                ForEach(ImageTool.pictureTools) { tool in
                    Button {
                        run(tool, on: item)
                    } label: {
                        if ImageToolRunner.isInstalled(tool) {
                            Label(tool.title, systemImage: tool.symbol)
                        } else {
                            Label(String(localized: "\(tool.title) (get it)"), systemImage: "arrow.down.circle")
                        }
                    }
                }
            } label: {
                Label("Enhance", systemImage: "wand.and.rays").frame(maxWidth: .infinity)
            }
            .disabled(image == nil)
            .alert(
                String(localized: "Get this tool first"),
                isPresented: Binding(get: { missingTool != nil }, set: { if !$0 { missingTool = nil } }),
                presenting: missingTool
            ) { tool in
                Button("Download (\(StoreItem.tool(tool)?.sizeLabel ?? ""))") {
                    if let storeItem = StoreItem.tool(tool) { store.install(storeItem) }
                }
                Button("Open Models") {
                    router.section = .models
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: { tool in
                Text("“\(tool.title)” runs on this device with a small model. Download it once, then it works offline.")
            }
        }
    }

    private func run(_ tool: ImageTool, on item: GalleryStore.Item) {
        guard ImageToolRunner.isInstalled(tool) else {
            missingTool = tool
            return
        }
        let url = item.url
        runningTool = tool
        toolTask = Task {
            defer { runningTool = nil; toolTask = nil }
            do {
                // Always work from the full-size file, not the thumbnail on screen
                guard let source = await Task.detached(operation: { GalleryStore.fullImage(at: url) }).value else {
                    throw GeneratorError.unreadableImage
                }
                let result = try await ImageToolRunner.apply(tool, to: source)
                try Task.checkCancellation()
                let saved = try gallery.saveEdited(result, from: url, edit: tool.metadataName)
                if let newItem = gallery.item(for: saved) {
                    items.insert(newItem, at: min(index + 1, items.count))
                    withAnimation(.snappy) { currentURL = saved }
                }
            } catch is CancellationError {
                // Stopped by the person
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func infoBlock<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content().font(.callout)
        }
    }

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(verbatim: value)
                .textSelection(.enabled)
                .lineLimit(2)
                .truncationMode(.middle)
                .forceLeftToRight()
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Done") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if let item {
                Button {
                    withAnimation(.snappy) { showsInfo.toggle() }
                } label: {
                    Label("Details", systemImage: showsInfo ? "info.circle.fill" : "info.circle")
                }
                ShareLink(item: item.url) {
                    Label("Share or save", systemImage: "square.and.arrow.up")
                }
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .keyboardShortcut(.delete, modifiers: .command)
            }
        }
    }

    private func deleteCurrent() {
        guard let item else { return }
        let position = index
        gallery.delete(item)
        items.removeAll { $0.url == item.url }
        if items.isEmpty {
            dismiss()
        } else {
            currentURL = items[min(position, items.count - 1)].url
        }
    }
}
