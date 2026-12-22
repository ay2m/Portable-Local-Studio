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
    /// Narrows every scope to one category; nil shows all. Never bypasses the mature toggle.
    var category: PromptCategory? {
        didSet { if category != oldValue { updateResults() } }
    }
    /// Strips syntax SD 1.5 can't use (Pony tags, weights, LoRA tags) and trims to the token limit when a prompt is used. On by default.
    var adaptForSD15: Bool {
        didSet {
            guard adaptForSD15 != oldValue else { return }
            defaults.set(adaptForSD15, forKey: SettingsKey.adaptPrompts)
            adaptCache.removeAll()
        }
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
        self.adaptForSD15 = defaults.object(forKey: SettingsKey.adaptPrompts) as? Bool ?? true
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

    /// The text a "Use" action should put in the prompt field. Adapted when adapting is on; the original when it is off or when
    /// adapting leaves nothing (an all-Pony prompt), so an empty prompt is never used. `adapted` is non-nil only when the text was adapted.
    /// Memoised per prompt id (cleared when the adapt toggle changes), so views can ask on every redraw without re-tokenising.
    /// Only results computed with the real tokenizer are kept (or with no counter at all, which never changes during a sheet).
    /// While the counter still answers nil (no model, or its tokenizer is loading) the character-based estimate is used and not
    /// cached, so the result is recomputed with exact token counts as soon as the tokenizer is ready.
    func textToUse(for prompt: CatalogPrompt, tokenCount: ((String) -> Int?)?) -> (text: String, adapted: AdaptedPrompt?) {
        guard adaptForSD15 else { return (prompt.text, nil) }
        if let cached = adaptCache[prompt.id] { return cached }
        var sawNil = false
        let counting: ((String) -> Int?)? = tokenCount.map { count in
            { text in
                let n = count(text)
                if n == nil { sawNil = true }
                return n
            }
        }
        let result = PromptAdapter.adapt(prompt.text, tokenCount: counting)
        let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let value: (text: String, adapted: AdaptedPrompt?) = trimmed.isEmpty ? (prompt.text, nil) : (result.text, result)
        if !sawNil { adaptCache[prompt.id] = value }
        return value
    }
    @ObservationIgnored private var adaptCache: [Int: (text: String, adapted: AdaptedPrompt?)] = [:]

    /// Replaces the list with one random prompt (honouring the mature toggle); nothing happens on an empty catalog.
    /// Switches to All, since the pick comes from the whole library.
    func shuffle() {
        guard let pick = catalog.random(includeMature: includeMature, category: category) else { return }
        debounceTask?.cancel()
        if scope != .all {
            scope = .all
        }
        results = [pick]
    }

    enum EmptyStateKind: Equatable { case noFavorites, noRecents, noMatches, catalogEmpty }

    /// Which message the list shows when `results` is empty. The "nothing yet" messages apply only with no search and no category chip.
    var emptyStateKind: EmptyStateKind {
        if totalCount == 0 { return .catalogEmpty }
        let unfiltered = query.isEmpty && category == nil
        switch scope {
        case .favorites where unfiltered: return .noFavorites
        case .recent where unfiltered: return .noRecents
        default: return .noMatches
        }
    }

    /// Recomputes `results` synchronously (cancelling any pending debounced refresh).
    func updateResults() {
        debounceTask?.cancel()
        switch scope {
        case .all:
            results = catalog.search(query, includeMature: includeMature, category: category, limit: Self.resultLimit)
        case .favorites:
            results = filtered(catalog.entries(ids: favoriteIDs, includeMature: includeMature))
        case .recent:
            results = filtered(catalog.entries(ids: recentIDs, includeMature: includeMature))
        }
    }

    /// Narrows a Favorites/Recent list by the category and the search text (or prompt number), keeping its order.
    private func filtered(_ list: [CatalogPrompt]) -> [CatalogPrompt] {
        var list = list
        if let category {
            list = list.filter { PromptCategory.classify($0.text).contains(category) }
        }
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
    let onUseAndGenerate: (String) -> Void
    /// Counts CLIP tokens with the loaded model's tokenizer; nil when none is ready or the model reads other languages
    /// (the adapter then estimates from characters).
    let tokenCount: ((String) -> Int?)?
    @Environment(\.dismiss) private var dismiss
    @State private var model: PromptBrowserModel?

    init(tokenCount: ((String) -> Int?)? = nil,
         onUse: @escaping (String) -> Void,
         onUseAndGenerate: @escaping (String) -> Void) {
        self.tokenCount = tokenCount
        self.onUse = onUse
        self.onUseAndGenerate = onUseAndGenerate
    }

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    PromptBrowserContent(model: model, tokenCount: tokenCount, onUse: { use($0, generate: false) },
                                         onUseAndGenerate: { use($0, generate: true) })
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

    private func use(_ prompt: CatalogPrompt, generate: Bool) {
        guard let model else { return }
        model.markUsed(prompt)
        let text = model.textToUse(for: prompt, tokenCount: tokenCount).text
        if generate { onUseAndGenerate(text) } else { onUse(text) }
        dismiss()
    }
}

struct PromptBrowserContent: View {
    @Bindable var model: PromptBrowserModel
    let tokenCount: ((String) -> Int?)?
    let onUse: (CatalogPrompt) -> Void
    let onUseAndGenerate: (CatalogPrompt) -> Void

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

            categoryChips

            VStack(alignment: .leading, spacing: 2) {
                Toggle("Include mature prompts", isOn: $model.includeMature)
                Toggle("Adapt for SD 1.5", isOn: $model.adaptForSD15)
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 8)

            Divider()

            if model.results.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(model.results) { item in
                        PromptRow(item: item, model: model, onUse: onUse, onUseAndGenerate: onUseAndGenerate)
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
        .frame(maxHeight: .infinity, alignment: .top)
        .navigationDestination(for: CatalogPrompt.self) { item in
            PromptDetailView(item: item, model: model, tokenCount: tokenCount, onUse: onUse, onUseAndGenerate: onUseAndGenerate)
        }
    }

    /// "All" plus one chip per category; scrolls sideways and follows the layout direction.
    private var categoryChips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Chip(title: "All", isSelected: model.category == nil) {
                        withAnimation(.snappy) { model.category = nil }
                    }
                    .id("all")
                    ForEach(PromptCategory.allCases) { category in
                        Chip(title: category.title, symbol: category.symbol, isSelected: model.category == category) {
                            withAnimation(.snappy) { model.category = category }
                        }
                        .id(category.id)
                    }
                }
                .padding(.horizontal)
            }
            // Keep the chosen chip visible (also when chosen programmatically); scrolling follows the layout direction.
            .onChange(of: model.category) { _, new in
                withAnimation(.snappy) { proxy.scrollTo(new?.id ?? "all", anchor: .center) }
            }
        }
        .padding(.top, 10)
    }

    @ViewBuilder
    private var emptyState: some View {
        switch model.emptyStateKind {
        case .noFavorites:
            ContentUnavailableView("No favorites yet", systemImage: "heart",
                                   description: Text("Tap the heart on a prompt to keep it here."))
        case .noRecents:
            ContentUnavailableView("Nothing used yet", systemImage: "clock",
                                   description: Text("Prompts you use appear here."))
        case .catalogEmpty:
            ContentUnavailableView("No prompts available", systemImage: "text.magnifyingglass")
        case .noMatches:
            ContentUnavailableView {
                Label("No matching prompts", systemImage: "text.magnifyingglass")
            } description: {
                if model.category != nil {
                    Text("Try another category or clear the filter.")
                } else {
                    Text("Try a different search.")
                }
            }
        }
    }
}

/// One list row: a link to the detail screen plus a Use button, with copy/share/favorite in the context menu.
private struct PromptRow: View {
    let item: CatalogPrompt
    let model: PromptBrowserModel
    let onUse: (CatalogPrompt) -> Void
    let onUseAndGenerate: (CatalogPrompt) -> Void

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
            Button { onUseAndGenerate(item) } label: { Label("Use & generate", systemImage: "wand.and.stars") }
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
struct PromptDetailView: View {
    let item: CatalogPrompt
    let model: PromptBrowserModel
    let tokenCount: ((String) -> Int?)?
    let onUse: (CatalogPrompt) -> Void
    let onUseAndGenerate: (CatalogPrompt) -> Void
    @State private var copied = false

    var body: some View {
        let resolved = model.textToUse(for: item, tokenCount: tokenCount)
        let adapted = resolved.adapted
        // Adapting is on but nothing usable is left (for example an all-Pony prompt): the original is used instead.
        let fellBack = model.adaptForSD15 && adapted == nil
        return ScrollView {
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
                    Text("\(resolved.text.count) characters")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                promptBox(resolved.text)

                if let adapted {
                    VStack(alignment: .leading, spacing: 4) {
                        if !adapted.removed.isEmpty {
                            Label("Removed \(adapted.removed.count) tags", systemImage: "scissors")
                        }
                        if adapted.wasTrimmed {
                            Label("Shortened to fit the 75-token limit", systemImage: "arrow.down.right.and.arrow.up.left")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    if adapted.text != item.text {
                        DisclosureGroup("Original") {
                            promptBox(item.text)
                                .padding(.top, 6)
                        }
                    }
                } else if fellBack {
                    Label("Nothing is left after adapting, so the original prompt is used.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 10) {
                    Button { onUse(item) } label: {
                        Label("Use this prompt", systemImage: "text.insert")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button { onUseAndGenerate(item) } label: {
                        Label("Use & generate", systemImage: "wand.and.stars")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .controlSize(.large)

                HStack(spacing: 12) {
                    Button {
                        PlatformActions.copy(resolved.text)
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    ShareLink(item: resolved.text) {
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

    /// Prompt text in a rounded box; always left-to-right like the prompt field.
    private func promptBox(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.body)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .forceLeftToRight()
    }
}
