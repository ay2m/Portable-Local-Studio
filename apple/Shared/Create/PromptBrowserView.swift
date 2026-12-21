import SwiftUI

/// Search state for the offline prompt library. Mature prompts stay hidden until the user opts in (persisted).
@Observable @MainActor
final class PromptBrowserModel {
    static let resultLimit = 200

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
    private var debounceTask: Task<Void, Never>?
    private(set) var results: [CatalogPrompt] = []

    init(catalog: PromptCatalog, defaults: UserDefaults = .standard) {
        self.catalog = catalog
        self.defaults = defaults
        self.includeMature = defaults.bool(forKey: SettingsKey.showMaturePrompts)
        updateResults()
    }

    var totalCount: Int { catalog.count }

    /// Replaces the list with one random prompt (honouring the mature toggle); nothing happens on an empty catalog.
    func shuffle() {
        guard let pick = catalog.random(includeMature: includeMature) else { return }
        debounceTask?.cancel()
        results = [pick]
    }

    /// Recomputes `results` synchronously (cancelling any pending debounced refresh).
    func updateResults() {
        debounceTask?.cancel()
        results = catalog.search(query, includeMature: includeMature, limit: Self.resultLimit)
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

/// Sheet that browses the bundled prompt library. The catalog is parsed off the main thread.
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
        #endif
        .task {
            guard model == nil else { return }
            let catalog = await PromptCatalogCache.shared.catalog()
            model = PromptBrowserModel(catalog: catalog, defaults: .standard)
        }
    }

    private func use(_ text: String) {
        onUse(text)
        dismiss()
    }
}

private struct PromptBrowserContent: View {
    @Bindable var model: PromptBrowserModel
    let onUse: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search prompts", text: $model.query)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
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

            Toggle("Include mature prompts", isOn: $model.includeMature)
                .font(.subheadline)
                .padding(.horizontal)
                .padding(.vertical, 8)

            Divider()

            if model.results.isEmpty {
                ContentUnavailableView {
                    Label(model.totalCount == 0 ? "No prompts available" : "No matching prompts",
                          systemImage: "text.magnifyingglass")
                } description: {
                    if model.totalCount > 0 { Text("Try a different search.") }
                }
            } else {
                List(model.results) { item in
                    HStack(alignment: .top, spacing: 12) {
                        Text(verbatim: item.text)
                            .font(.callout)
                            .lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .forceLeftToRight()
                        Button("Use") { onUse(item.text) }
                            .buttonStyle(.bordered)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.plain)
            }
        }
    }
}
