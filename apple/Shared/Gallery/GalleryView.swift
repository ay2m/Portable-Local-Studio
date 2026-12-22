import SwiftUI

/// Every saved picture: search by description, favorites, filters, sort, multi-select to share or delete
struct GalleryView: View {
    @Environment(GalleryStore.self) private var gallery
    @AppStorage(SettingsKey.gallerySort) private var sort: GalleryStore.Sort = .newest
    @AppStorage(SettingsKey.galleryGridSize) private var gridSize = 150.0
    @AppStorage("gallery.favoritesOnly") private var favoritesOnly = false
    @State private var search = ""
    @State private var viewing: GalleryStore.Item?
    @State private var isSelecting = false
    @State private var selection = Set<URL>()
    @State private var confirmDelete = false
    /// Not remembered between launches: a filter left on would make the gallery look half empty
    @State private var filter: GalleryStore.Filter

    /// The app always opens the gallery unfiltered; snapshot tests pass a filter to show those states
    init(filter: GalleryStore.Filter = GalleryStore.Filter()) {
        _filter = State(initialValue: filter)
    }

    private var visible: [GalleryStore.Item] {
        gallery.filtered(search: search, favoritesOnly: favoritesOnly, sort: sort, filter: filter)
    }

    var body: some View {
        let items = visible
        ScrollView {
            if items.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(summary(of: items))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if filter.isActive {
                            Spacer(minLength: 8)
                            Button("Clear filters") { withAnimation(.snappy) { filter = GalleryStore.Filter() } }
                                .buttonStyle(.borderless)
                                .font(.subheadline)
                        }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: gridSize), spacing: 10)], spacing: 10) {
                        ForEach(items) { item in
                            cell(item)
                        }
                    }
                }
                .padding(16)
            }
        }
        .background(Theme.backdrop)
        .navigationTitle(Text("Gallery"))
        .searchable(text: $search, prompt: Text("Search descriptions, models, seeds"))
        .toolbar { toolbarContent(items: items) }
        .refreshable { gallery.reload() }
        .sheet(item: $viewing) { item in
            GalleryDetailView(items: items, initial: item)
        }
        .confirmationDialog(Text("Delete \(selection.count) images?"), isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                gallery.delete(gallery.items.filter { selection.contains($0.url) })
                selection.removeAll()
                isSelecting = false
            }
        } message: {
            Text("They will be removed from this device. This can't be undone.")
        }
    }

    /// Count and size of the pictures showing, which is not the whole gallery while a search or filter hides some
    private func summary(of items: [GalleryStore.Item]) -> String {
        let count = items.count
        let size = Format.bytes(items.reduce(0) { $0 + $1.sizeBytes })
        return String(localized: "\(count) images · \(size)")
    }

    @ViewBuilder
    private func cell(_ item: GalleryStore.Item) -> some View {
        let isSelected = selection.contains(item.url)
        Button {
            if isSelecting {
                if isSelected { selection.remove(item.url) } else { selection.insert(item.url) }
            } else {
                viewing = item
            }
        } label: {
            ThumbnailView(url: item.url, maxPixel: gridSize > 200 ? 800 : 400)
                .overlay(alignment: .topTrailing) {
                    if gallery.isFavorite(item) {
                        Image(systemName: "heart.fill")
                            .font(.caption)
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(.black.opacity(0.35), in: Circle())
                            .padding(6)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if isSelecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, isSelected ? Theme.accent : .black.opacity(0.3))
                            .padding(8)
                    }
                }
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.accent, lineWidth: 3)
                    }
                }
        }
        .buttonStyle(.plain)
        .contextMenu { GalleryItemMenu(item: item) }
        .accessibilityLabel(Text(verbatim: item.metadata?.prompt ?? item.fileName))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var emptyState: some View {
        if gallery.items.isEmpty {
            ContentUnavailableView {
                Label("No images yet", systemImage: "photo.on.rectangle.angled")
            } description: {
                Text("Pictures you create are saved here automatically.")
            }
        } else if filter.isActive {
            ContentUnavailableView {
                Label("No matching pictures", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("No saved picture fits these filters.")
            } actions: {
                Button("Clear filters") { filter = GalleryStore.Filter() }
            }
        } else if favoritesOnly && search.isEmpty {
            ContentUnavailableView {
                Label("No favorites yet", systemImage: "heart")
            } description: {
                Text("Mark pictures you love with the heart to find them here.")
            }
        } else {
            ContentUnavailableView.search(text: search)
        }
    }

    @ToolbarContentBuilder
    private func toolbarContent(items: [GalleryStore.Item]) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if isSelecting {
                let selected = gallery.items.filter { selection.contains($0.url) }
                ShareLink(items: selected.map(\.url)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .disabled(selected.isEmpty)
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .disabled(selected.isEmpty)
                Button(selection.count == items.count ? "Select None" : "Select All") {
                    if selection.count == items.count { selection.removeAll() } else { selection = Set(items.map(\.url)) }
                }
                Button("Done") {
                    isSelecting = false
                    selection.removeAll()
                }
            } else {
                Button {
                    favoritesOnly.toggle()
                } label: {
                    Label("Favorites", systemImage: favoritesOnly ? "heart.fill" : "heart")
                }
                .help(Text("Show only favorites"))
                Menu {
                    filterPickers
                    Divider()
                    Picker(selection: $sort) {
                        Text("Newest first").tag(GalleryStore.Sort.newest)
                        Text("Oldest first").tag(GalleryStore.Sort.oldest)
                    } label: {
                        Text("Sort")
                    }
                    Picker(selection: $gridSize) {
                        Text("Small").tag(100.0)
                        Text("Medium").tag(150.0)
                        Text("Large").tag(240.0)
                    } label: {
                        Text("Thumbnail size")
                    }
                    #if os(macOS)
                    Divider()
                    Button {
                        PlatformActions.open(gallery.directory)
                    } label: {
                        Label("Open Folder in Finder", systemImage: "folder")
                    }
                    #endif
                    Divider()
                    Button {
                        gallery.reload()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                } label: {
                    // Filled while a filter is hiding pictures
                    Label("View options", systemImage: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                Button("Select") { isSelecting = true }
                    .disabled(items.isEmpty)
            }
        }
    }
}

private extension GalleryView {
    /// Narrow the gallery by how a picture was made, its model and its style.
    /// Model and style only list what the saved pictures actually use.
    @ViewBuilder
    var filterPickers: some View {
        Picker(selection: $filter.kind) {
            Text("All pictures").tag(GalleryStore.Kind?.none)
            Text("From a description").tag(GalleryStore.Kind?.some(.textToImage))
            Text("From a picture").tag(GalleryStore.Kind?.some(.imageToImage))
            Text("Enhanced").tag(GalleryStore.Kind?.some(.enhanced))
        } label: {
            Label("Show", systemImage: "square.stack")
        }
        .pickerStyle(.menu)

        let models = gallery.modelsInUse
        if models.count > 1 {
            Picker(selection: $filter.model) {
                Text("Any model").tag(String?.none)
                ForEach(models, id: \.self) { model in
                    Text(verbatim: StudioModel.displayName(forFolder: model)).tag(String?.some(model))
                }
            } label: {
                Label("Model", systemImage: "cpu")
            }
            .pickerStyle(.menu)
        }

        let styles = gallery.stylesInUse
        if !styles.isEmpty {
            Picker(selection: $filter.styleID) {
                Text("Any style").tag(String?.none)
                ForEach(styles, id: \.self) { style in
                    Text(PromptStyle.with(id: style).title).tag(String?.some(style))
                }
            } label: {
                Label("Style", systemImage: "paintpalette")
            }
            .pickerStyle(.menu)
        }
    }
}

/// Context-menu actions for one picture, used in the gallery and the Create screen's recent strip
struct GalleryItemMenu: View {
    let item: GalleryStore.Item
    @Environment(GalleryStore.self) private var gallery
    @Environment(CreateSession.self) private var session
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button {
            gallery.toggleFavorite(item)
        } label: {
            if gallery.isFavorite(item) {
                Label("Remove from favorites", systemImage: "heart.slash")
            } else {
                Label("Add to favorites", systemImage: "heart")
            }
        }
        if let metadata = item.metadata {
            Button {
                session.remix(metadata)
                router.section = .create
            } label: {
                Label("Remix", systemImage: "wand.and.stars")
            }
            if let prompt = metadata.prompt {
                Button {
                    PlatformActions.copy(prompt)
                } label: {
                    Label("Copy prompt", systemImage: "text.quote")
                }
            }
        }
        Button {
            if let image = GalleryStore.fullImage(at: item.url) {
                session.useAsBase(image)
                router.section = .create
            }
        } label: {
            Label("Use as base", systemImage: "photo.on.rectangle")
        }
        ShareLink(item: item.url) {
            Label("Share or save", systemImage: "square.and.arrow.up")
        }
        #if os(macOS)
        Button {
            PlatformActions.revealInFinder(item.url)
        } label: {
            Label("Show in Finder", systemImage: "folder")
        }
        #endif
        Divider()
        Button(role: .destructive) {
            gallery.delete(item)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }
}

/// A square, lazily decoded thumbnail
struct ThumbnailView: View {
    let url: URL
    var maxPixel = 400
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
                    .transition(.opacity)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .task(id: url) {
            let url = url
            let size = maxPixel
            let decoded = await Task.detached(priority: .utility) { GalleryStore.thumbnail(for: url, maxPixel: size) }.value
            withAnimation(.easeOut(duration: 0.15)) { image = decoded }
        }
    }
}
