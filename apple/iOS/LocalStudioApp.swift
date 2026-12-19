import SwiftUI
import AppIntents

@main
struct LocalStudioApp: App {
    @State private var environment: AppEnvironment

    init() {
        let environment = AppEnvironment(initialSection: .create)
        _environment = State(initialValue: environment)
        // Siri and Shortcuts can launch the app straight into an intent, so register before any UI exists
        AppDependencyManager.shared.add(dependency: environment)
    }

    var body: some Scene {
        WindowGroup {
            IOSRootView()
                .appEnvironment(environment)
                .tint(Theme.accent)
                .modifier(GenerationActivityModifier(environment: environment))
                .onOpenURL { open($0) }
        }
    }

    /// underss:// links from the widgets and the Live Activity
    private func open(_ url: URL) {
        guard let link = DeepLink(url: url) else { return }
        switch link {
        case .create:
            environment.router.section = .create
        case .gallery:
            environment.router.section = .gallery
        case .daily:
            environment.router.section = .create
            // Don't overwrite a description while pictures are being made from it
            if !environment.session.isRunning {
                environment.session.prompt = PromptLibrary.dailyIdea
            }
        }
    }
}

struct IOSRootView: View {
    @Environment(AppRouter.self) private var router
    @AppStorage("ios.tab") private var savedTab = "create"

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.section) {
            NavigationStack {
                CreateView(studioRoot: nil)
                    .navigationTitle(Text(verbatim: Brand.name))
                    .toolbarTitleDisplayMode(.inline)
            }
            .tabItem { Label("Create", systemImage: AppSection.create.symbol) }
            .tag(AppSection.create)

            NavigationStack {
                VideoStudioView()
            }
            .tabItem { Label("Video", systemImage: AppSection.video.symbol) }
            .tag(AppSection.video)

            NavigationStack {
                GalleryView()
            }
            .tabItem { Label("Gallery", systemImage: AppSection.gallery.symbol) }
            .tag(AppSection.gallery)

            NavigationStack {
                ModelsView()
            }
            .tabItem { Label("Models", systemImage: AppSection.models.symbol) }
            .tag(AppSection.models)

            NavigationStack {
                IOSSettingsView()
            }
            .tabItem { Label("Settings", systemImage: AppSection.settings.symbol) }
            .tag(AppSection.settings)
        }
        .modifier(AdaptiveTabStyle())
        .onAppear {
            // Mac Studio ("remote", once "studio") was a tab; it lives in Settings now
            let restored = ["studio", "remote"].contains(savedTab) ? AppSection.settings : AppSection(rawValue: savedTab)
            if let restored { router.section = restored }
        }
        .onChange(of: router.section) { _, section in savedTab = section.rawValue }
    }
}

/// A sidebar on iPad where the system supports it
private struct AdaptiveTabStyle: ViewModifier {
    func body(content: Content) -> some View {
        // The tab bar stays full size: a minimized tab button floats over the last lines of text
        if #available(iOS 18.0, *) {
            content.tabViewStyle(.sidebarAdaptable)
        } else {
            content
        }
    }
}

struct IOSSettingsView: View {
    var body: some View {
        Form {
            // iOS shows at most five tabs, so the Mac studio is reached from here
            Section {
                NavigationLink {
                    RemoteStudioView()
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Mac Studio")
                            Text("Use the full studio on your Mac over Wi-Fi")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: AppSection.remote.symbol)
                    }
                }
            }
            GenerationSettingsSection()
            PromptSettingsSection()
            StorageSettingsSection()
            Section("Language") {
                Text("The app follows your iPhone's language. To use Arabic just for this app, open the Settings app › Apps › \(Brand.name) › Language.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
            AboutSection()
        }
        .themedListBackground()
        .navigationTitle(Text("Settings"))
    }
}
