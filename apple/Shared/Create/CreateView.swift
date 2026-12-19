import SwiftUI
import UniformTypeIdentifiers

/// On-device image generation with the CoreML models: pick a model, describe the image, generate.
/// Two columns (controls | canvas) on wide windows, one scrolling column with a pinned Generate bar on iPhone.
struct CreateView: View {
    /// The studio folder on the Mac (its app/models are offered too); nil on iPhone/iPad
    var studioRoot: URL?

    @Environment(CreateSession.self) private var session
    @Environment(ImageGenerator.self) private var generator
    @Environment(ModelCatalog.self) private var catalog
    @Environment(GalleryStore.self) private var gallery
    @Environment(PromptTokenCounter.self) private var tokenCounter
    @Environment(AppRouter.self) private var router

    @AppStorage(SettingsKey.feedbackOnFinish) private var feedbackOnFinish = true
    @State private var isImportingModel = false
    @State private var viewing: GalleryStore.Item?

    var body: some View {
        GeometryReader { proxy in
            let isWide = proxy.size.width >= 860
            ZStack {
                Theme.backdrop
                if isWide { wideLayout } else { compactLayout }
            }
        }
        .fileImporter(isPresented: $isImportingModel, allowedContentTypes: [.folder, .zip], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { Task { await catalog.importModel(url) } }
        }
        .alert(String(localized: "Something went wrong"), isPresented: errorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: session.errorMessage ?? catalog.errorMessage ?? "")
        }
        .sheet(item: $viewing) { item in
            GalleryDetailView(items: gallery.items, initial: item)
        }
        .task(id: studioRoot) {
            catalog.studioRoot = studioRoot
            await catalog.refresh(autoLoad: true)
        }
        .task(id: generator.loadedModel) { await tokenCounter.prepare(for: generator.loadedModel) }
        #if os(iOS)
        .sensoryFeedback(.success, trigger: session.finishedCount) { _, _ in feedbackOnFinish }
        #endif
        .onChange(of: session.finishedCount) { _, _ in PlatformActions.announceFinished() }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { session.errorMessage != nil || catalog.errorMessage != nil },
            set: { if !$0 { session.errorMessage = nil; catalog.errorMessage = nil } }
        )
    }

    // MARK: Layouts

    private var wideLayout: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    controls
                }
                .padding(24)
            }
            .frame(minWidth: 380, idealWidth: 460, maxWidth: 520)
            .safeAreaInset(edge: .bottom) { generateBar.padding(.horizontal, 24).padding(.bottom, 16) }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    statusView
                    ResultCanvas()
                    recentImages
                }
                .padding(24)
                .frame(maxWidth: 820)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var compactLayout: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                statusView
                if showsCanvasOnCompact { ResultCanvas() }
                controls
                recentImages
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            generateBar
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
                // A solid bar so scrolled content never shows through the button
                .background(alignment: .bottom) {
                    Rectangle().fill(.bar).ignoresSafeArea()
                }
        }
    }

    /// On iPhone the canvas only takes room once there is something to show
    private var showsCanvasOnCompact: Bool {
        !session.results.isEmpty || generator.isGenerating || session.isRunning
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What should we create today?")
                .font(.largeTitle.bold())
                .frame(maxWidth: .infinity, alignment: .leading)
            ModelBar(isImporting: $isImportingModel)
        }
    }

    @ViewBuilder
    private var controls: some View {
        if catalog.hasScanned, catalog.models.isEmpty, generator.phase == .idle {
            emptyModelsHint
        }
        PromptCard()
        StyleCard()
        BaseImageCard()
        ControlNetCard()
        OptionsCard()
    }

    // MARK: Generate

    private var generateBar: some View {
        Group {
            if session.isRunning {
                Button(role: .destructive) {
                    session.stop()
                } label: {
                    Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.primary)
                .tint(.red)
                #if os(iOS)
                .keyboardShortcut(".", modifiers: .command)
                #endif
            } else {
                Button {
                    Task { await session.generate() }
                } label: {
                    Label(generateTitle, systemImage: "sparkles").frame(maxWidth: .infinity)
                }
                .buttonStyle(.primary)
                .disabled(!session.canGenerate)
                // On the Mac the Create menu owns these shortcuts
                #if os(iOS)
                .keyboardShortcut(.return, modifiers: .command)
                #endif
            }
        }
        .animation(.snappy, value: session.isRunning)
    }

    private var generateTitle: LocalizedStringKey {
        session.batchCount > 1 ? "Generate \(session.batchCount) images" : "Generate"
    }

    @ViewBuilder
    private var statusView: some View {
        switch generator.phase {
        case .loading:
            VStack(alignment: .leading, spacing: 6) {
                Text("The first load prepares the model for the Neural Engine and can take a few minutes. After that it's quick.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .card(padding: 12)
        case .failed(let message):
            HStack(alignment: .top) {
                Label {
                    Text(verbatim: message)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.callout)
                Spacer()
                Button {
                    generator.clearFailure()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Dismiss"))
            }
            .card(padding: 12)
        default:
            EmptyView()
        }
    }

    private var emptyModelsHint: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("No models yet", symbol: "shippingbox")
            #if os(iOS)
            Text("Add a CoreML model folder or .zip (for example cyberrealistic-6bit.coreml.zip) from the Files app. You can also copy model folders into this app from Finder on your Mac.")
                .foregroundStyle(.secondary)
            #else
            Text("Add a CoreML model folder or .zip, or unzip one into the studio's app/models folder.")
                .foregroundStyle(.secondary)
            #endif
            Button {
                isImportingModel = true
            } label: {
                Label("Add a model…", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
        }
        .card()
    }

    // MARK: Recent

    @ViewBuilder
    private var recentImages: some View {
        if !gallery.items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Recent images", symbol: "clock") {
                    Button("See all") { router.section = .gallery }
                        .buttonStyle(.borderless)
                        .font(.subheadline)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                    ForEach(gallery.items.prefix(24)) { item in
                        Button {
                            viewing = item
                        } label: {
                            ThumbnailView(url: item.url)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { GalleryItemMenu(item: item) }
                    }
                }
            }
        }
    }
}
