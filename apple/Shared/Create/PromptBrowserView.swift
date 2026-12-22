import SwiftUI

/// Which part of the prompt library the browser lists.
enum PromptBrowserScope: String, CaseIterable, Identifiable {
    case all, favorites, recent

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .all: return "All"
        case .favorites: return "Favorites"
        case .recent: return "Recent"
        }
    }
}

/// Search state for the offline prompt library. Mature prompts stay hidden until the user opts in (persisted).
/// Favorites and recently used prompts are stored as prompt ids in `defaults`.
@Observable @MainActor
final class PromptBrowserModel {
    static let resultLimit = 200
    static let recentLimit = 30

    private let catalog: PromptCatalog
    private let defaults: UserDefaults

    var query = "" { didSet { if query != oldValue { scheduleRefresh() } } }
    var includeMature: Bool {
        didSet {
            guard includeMature != oldValue else { return }
            defaults.set(includeMature, forKey: SettingsKey.showMaturePrompts)
            updateResults()
        }
    }
    var scope: PromptBrowserScope = .all {
        didSet { if scope != oldValue { updateResults() } }
    }
    /// Favorite prompt ids, newest first.
    private(set) var favoriteIDs: [Int]
    /// Recently used prompt ids, newest first.
    private(set) var recentIDs: [Int]
    private var debounceTask: Task<Void, Never>?
    private(set) var results: [CatalogPrompt] = []

    init(catalog: PromptCatalog, defaults: UserDefaults = .standard) {
        self.catalog = catalog
        self.defaults = defaults
        self.includeMature = defaults.bool(forKey: SettingsKey.showMaturePrompts)
        self.favoriteIDs = defaults.array(forKey: SettingsKey.catalogFavorites) as? [Int] ?? []
        self.recentIDs = defaults.array(forKey: SettingsKey.catalogRecent) as? [Int] ?? []
        updateResults()
    }

    var totalCount: Int { catalog.count }

    func isFavorite(_ prompt: CatalogPrompt) -> Bool { favoriteIDs.contains(prompt.id) }

    func toggleFavorite(_ prompt: CatalogPrompt) {
        if let index = favoriteIDs.firstIndex(of: prompt.id) {
            favoriteIDs.remove(at: index)
        } else {
            favoriteIDs.insert(prompt.id, at: 0)
        }
        defaults.set(favoriteIDs, forKey: SettingsKey.catalogFavorites)
        if scope == .favorites { updateResults() }
    }

    /// Records that a prompt was used: it moves to the front of Recent, which keeps the newest `recentLimit`.
    func markUsed(_ prompt: CatalogPrompt) {
        recentIDs.removeAll { $0 == prompt.id }
        recentIDs.insert(prompt.id, at: 0)
        if recentIDs.count > Self.recentLimit { recentIDs.removeLast(recentIDs.count - Self.recentLimit) }
        defaults.set(recentIDs, forKey: SettingsKey.catalogRecent)
        if scope == .recent { updateResults() }
    }

    func clearRecent() {
        recentIDs = []
        defaults.removeObject(forKey: SettingsKey.catalogRecent)
        if scope == .recent { updateResults() }
    }

    /// Replaces the list with one random prompt (honouring the mature toggle); nothing happens on an empty catalog.
    /// Switches to All, since the pick comes from the whole library.
    func shuffle() {
        guard let pick = catalog.random(includeMature: includeMature) else { return }
        debounceTask?.cancel()
        if scope != .all {
            scope = .all
        }
        results = [pick]
    }

    /// Recomputes `results` synchronously (cancelling any pending debounced refresh).
    func updateResults() {
        debounceTask?.cancel()
        switch scope {
        case .all:
            results = catalog.search(query, includeMature: includeMature, limit: Self.resultLimit)
        case .favorites:
            results = filtered(catalog.entries(ids: favoriteIDs, includeMature: includeMature))
        case .recent:
            results = filtered(catalog.entries(ids: recentIDs, includeMature: includeMature))
        }
    }

    /// Narrows a Favorites/Recent list by the search text (or prompt number), keeping its order.
    private func filtered(_ list: [CatalogPrompt]) -> [CatalogPrompt] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return list }
        let number = PromptCatalog.promptNumber(in: trimmed)
        return list.filter { $0.id == number || $0.text.localizedStandardContains(trimmed) }
    }

    /// Debounces keystrokes by ~150 ms so typing stays responsive over the large catalog.
    private func scheduleRefresh() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            self?.updateResults()
        }
    }
}

/// Process-wide cache so the catalog is parsed once (off the main thread) and reused across sheet presentations.
actor PromptCatalogCache {
    static let shared = PromptCatalogCache()
    private var task: Task<PromptCatalog, Never>?

    func catalog() async -> PromptCatalog {
        if let task { return await task.value }
        let t = Task.detached(priority: .userInitiated) { PromptCatalog.bundled() }
        task = t
        return await t.value
    }
}

/// Sheet that browses the bundled prompt library on iPhone, iPad and Mac. The catalog is parsed off the main thread.
struct PromptBrowserView: View {
    let onUse: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var model: PromptBrowserModel?

    init(onUse: @escaping (String) -> Void) { self.onUse = onUse }

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    PromptBrowserContent(model: model, onUse: use)
                } else {
                    ProgressView("Loading prompts…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(Text("Browse prompts"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        withAnimation(.snappy) { model?.shuffle() }
                    } label: {
                        Label("Random", systemImage: "dice")
                    }
                    .disabled(model == nil)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 600, minHeight: 520, idealHeight: 640)
        #else
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        #endif
        .task {
            guard model == nil else { return }
            let catalog = await PromptCatalogCache.shared.catalog()
            model = PromptBrowserModel(catalog: catalog, defaults: .standard)
        }
    }

    private func use(_ prompt: CatalogPrompt) {
        model?.markUsed(prompt)
        onUse(prompt.text)
        dismiss()
    }
}

private struct PromptBrowserContent: View {
    @Bindable var model: PromptBrowserModel
    let onUse: (CatalogPrompt) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search prompts or #number", text: $model.query)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    #endif
                    .forceLeftToRight()
                if !model.query.isEmpty {
                    Button { model.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Clear"))
                }
            }
            .padding(10)
            .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding([.horizontal, .top])

            Picker("Show", selection: $model.scope.animation(.snappy)) {
                ForEach(PromptBrowserScope.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal)
            .padding(.top, 10)

            Toggle("Include mature prompts", isOn: $model.includeMature)
                .font(.subheadline)
                .padding(.horizontal)
                .padding(.vertical, 8)

            Divider()

            if model.results.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(model.results) { item in
                        PromptRow(item: item, model: model, onUse: onUse)
                    }
                    if model.scope == .recent, model.query.isEmpty {
                        Button("Clear recent", role: .destructive) {
                            withAnimation(.snappy) { model.clearRecent() }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationDestination(for: CatalogPrompt.self) { item in
            PromptDetailView(item: item, model: model, onUse: onUse)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch model.scope {
        case .favorites where model.query.isEmpty:
            ContentUnavailableView("No favorites yet", systemImage: "heart",
                                   description: Text("Tap the heart on a prompt to keep it here."))
        case .recent where model.query.isEmpty:
            ContentUnavailableView("Nothing used yet", systemImage: "clock",
                                   description: Text("Prompts you use appear here."))
        default:
            ContentUnavailableView {
                Label(model.totalCount == 0 ? "No prompts available" : "No matching prompts",
                      systemImage: "text.magnifyingglass")
            } description: {
                if model.totalCount > 0 { Text("Try a different search.") }
            }
        }
    }
}

/// One list row: a link to the detail screen plus a Use button, with copy/share/favorite in the context menu.
private struct PromptRow: View {
    let item: CatalogPrompt
    let model: PromptBrowserModel
    let onUse: (CatalogPrompt) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            NavigationLink(value: item) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(verbatim: "#\(item.id)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if model.isFavorite(item) {
                            Image(systemName: "heart.fill")
                                .font(.caption2)
                                .foregroundStyle(.pink)
                                .accessibilityLabel(Text("Favorite"))
                        }
                    }
                    Text(verbatim: item.text)
                        .font(.callout)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .forceLeftToRight()
            }
            Button("Use") { onUse(item) }
                .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button { onUse(item) } label: { Label("Use", systemImage: "text.insert") }
            Button { PlatformActions.copy(item.text) } label: { Label("Copy", systemImage: "doc.on.doc") }
            ShareLink(item: item.text) { Label("Share", systemImage: "square.and.arrow.up") }
            Divider()
            FavoriteButton(item: item, model: model)
        }
        .swipeActions(edge: .leading) {
            Button { withAnimation(.snappy) { model.toggleFavorite(item) } } label: {
                Label(model.isFavorite(item) ? "Remove from favorites" : "Add to favorites",
                      systemImage: model.isFavorite(item) ? "heart.slash" : "heart")
            }
            .tint(.pink)
        }
        .swipeActions(edge: .trailing) {
            Button { PlatformActions.copy(item.text) } label: { Label("Copy", systemImage: "doc.on.doc") }
                .tint(.blue)
        }
    }
}

private struct FavoriteButton: View {
    let item: CatalogPrompt
    let model: PromptBrowserModel

    var body: some View {
        Button {
            withAnimation(.snappy) { model.toggleFavorite(item) }
        } label: {
            if model.isFavorite(item) {
                Label("Remove from favorites", systemImage: "heart.slash")
            } else {
                Label("Add to favorites", systemImage: "heart")
            }
        }
    }
}

/// The full text of one prompt with Use, Copy, Share and Favorite.
private struct PromptDetailView: View {
    let item: CatalogPrompt
    let model: PromptBrowserModel
    let onUse: (CatalogPrompt) -> Void
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Text(verbatim: "#\(item.id)")
                        .font(.headline.monospacedDigit())
                    if item.isMature {
                        Text("Mature")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.orange.opacity(0.2), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    Text("\(item.text.count) characters")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(verbatim: item.text)
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .forceLeftToRight()

                Button { onUse(item) } label: {
                    Label("Use this prompt", systemImage: "text.insert")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                HStack(spacing: 12) {
                    Button {
                        PlatformActions.copy(item.text)
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    ShareLink(item: item.text) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.bordered)
            }
            .padding()
        }
        .navigationTitle(Text(verbatim: "#\(item.id)"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                FavoriteButton(item: item, model: model)
                    .labelStyle(.iconOnly)
            }
        }
        .sensoryFeedback(.success, trigger: copied) { _, new in new }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            copied = false
        }
    }
}
