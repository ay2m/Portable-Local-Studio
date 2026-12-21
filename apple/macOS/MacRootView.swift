import SwiftUI
import AppKit

struct MacRootView: View {
    static let sections: [AppSection] = [.studio, .create, .video, .gallery, .models]

    /// The section from last time ("mac.tab" used to hold "studio" or "create")
    static var restoredSection: AppSection {
        let saved = UserDefaults.standard.string(forKey: "mac.tab") ?? AppSection.studio.rawValue
        return AppSection(rawValue: saved).flatMap { sections.contains($0) ? $0 : nil } ?? .studio
    }

    @Environment(StudioServer.self) private var server
    @Environment(GalleryStore.self) private var gallery
    @Environment(AppRouter.self) private var router
    @AppStorage("mac.tab") private var savedTab = AppSection.studio.rawValue
    @AppStorage("mac.autoStart") private var autoStart = true
    @State private var reloadToken = 0

    var body: some View {
        @Bindable var router = router
        NavigationSplitView {
            List(selection: Binding<AppSection?>(get: { router.section }, set: { if let value = $0 { router.section = value } })) {
                Section {
                    ForEach(Self.sections) { section in
                        Label(section.title, systemImage: section.symbol)
                            .badge(badge(for: section))
                            .tag(section)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
            .safeAreaInset(edge: .bottom) { SidebarStatus().padding(12) }
        } detail: {
            NavigationStack {
                detail
            }
        }
        .navigationTitle(Text(verbatim: Brand.name))
        .task {
            useStudioOutputs()
            if autoStart { await server.start() }
        }
        .onChange(of: server.root) { _, _ in useStudioOutputs() }
        .onChange(of: router.section) { _, section in savedTab = section.rawValue }
        .onReceive(NotificationCenter.default.publisher(for: .reloadStudio)) { _ in reloadToken += 1 }
    }

    private func badge(for section: AppSection) -> Int {
        section == .gallery ? gallery.items.count : 0
    }

    /// Native images go into the studio's gallery folder, so both interfaces share one history
    private func useStudioOutputs() {
        let outputs = server.root.appendingPathComponent("app/outputs", isDirectory: true)
        if StudioServer.isStudioRoot(server.root) { gallery.use(directory: outputs) }
    }

    @ViewBuilder
    private var detail: some View {
        switch router.section {
        case .create:
            CreateView(studioRoot: server.root)
                .navigationTitle(Text("Create"))
        case .video:
            VideoStudioView()
        case .gallery:
            GalleryView()
        case .models:
            ModelsView()
        default:
            studioTab
                .navigationTitle(Text("Studio"))
                .toolbar { studioToolbar }
        }
    }

    @ToolbarContentBuilder
    private var studioToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if server.isRunning {
                Button {
                    reloadToken += 1
                } label: {
                    Label("Reload Studio", systemImage: "arrow.clockwise")
                }
                Button {
                    server.openInBrowser()
                } label: {
                    Label("Open in Browser", systemImage: "safari")
                }
                if !server.isExternal {
                    Button {
                        Task { await server.restart() }
                    } label: {
                        Label("Restart", systemImage: "arrow.triangle.2.circlepath")
                    }
                    Button {
                        server.stop()
                    } label: {
                        Label("Stop", systemImage: "stop.circle")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var studioTab: some View {
        switch server.state {
        case .running:
            StudioWebView(url: server.webURL, reloadToken: reloadToken)
        case .starting:
            VStack(spacing: 14) {
                ProgressView().controlSize(.large)
                Text("Starting the studio…").font(.title3)
                Text("This takes a few seconds.").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .stopped:
            ServerMessageView(
                icon: "power",
                title: "The studio is off",
                message: Text("Start it to chat, generate, transcribe and more. Create works without it."),
                primary: ("Start Studio", { Task { await server.start() } }),
                secondary: ("Open Create", { router.section = .create })
            )
        case .needsSetup(let message):
            ServerMessageView(
                icon: "wrench.and.screwdriver",
                title: "One-time setup needed",
                message: Text(verbatim: message),
                primary: ("Run Setup in Terminal", { server.runSetupInTerminal() }),
                secondary: ("Try Again", { Task { await server.start() } })
            )
        case .failed(let message):
            ServerMessageView(
                icon: "exclamationmark.triangle",
                title: "The studio couldn't start",
                message: Text(verbatim: message),
                primary: ("Try Again", { Task { await server.start() } }),
                showLog: true
            )
        }
    }
}

/// Server and model status at the bottom of the sidebar
private struct SidebarStatus: View {
    @Environment(StudioServer.self) private var server
    @Environment(ImageGenerator.self) private var generator

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(serverColor).frame(width: 7, height: 7)
                Text(serverText).lineLimit(1)
            }
            HStack(spacing: 6) {
                Circle().fill(generator.loadedModel == nil ? Color.secondary.opacity(0.5) : .green).frame(width: 7, height: 7)
                if let model = generator.loadedModel {
                    Text(verbatim: model.name).lineLimit(1).truncationMode(.middle)
                } else {
                    Text("No model loaded")
                }
            }
            if let progress = generator.progress {
                ProgressView(value: progress).controlSize(.small)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .glassPanel(cornerRadius: 12)
    }

    private var serverColor: Color {
        switch server.state {
        case .running: return .green
        case .starting: return .yellow
        case .failed, .needsSetup: return .orange
        case .stopped: return Color.secondary.opacity(0.5)
        }
    }

    private var serverText: LocalizedStringKey {
        switch server.state {
        case .running: return "Studio running"
        case .starting: return "Studio starting…"
        case .failed: return "Studio failed"
        case .needsSetup: return "Studio needs setup"
        case .stopped: return "Studio off"
        }
    }
}

private struct ServerMessageView: View {
    let icon: String
    let title: LocalizedStringKey
    let message: Text
    var primary: (LocalizedStringKey, () -> Void)
    var secondary: (LocalizedStringKey, () -> Void)? = nil
    var showLog = false
    @Environment(StudioServer.self) private var server

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 76, height: 76)
                .background(Theme.accentGradient, in: Circle())
            Text(title).font(.title2.bold())
            message
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 460)
            HStack {
                Button(primary.0, action: primary.1).buttonStyle(.borderedProminent)
                if let secondary { Button(secondary.0, action: secondary.1) }
            }
            .controlSize(.large)
            if showLog, !server.log.isEmpty {
                LogView(lines: Array(server.log.suffix(60)))
                    .frame(maxWidth: 720, maxHeight: 220)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.backdrop)
    }
}

/// The server's output in a monospaced, selectable box
private struct LogView: View {
    let lines: [String]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(verbatim: lines.joined(separator: "\n"))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .forceLeftToRight()
                    .id("end")
            }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: lines.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct MacSettingsView: View {
    var body: some View {
        TabView {
            StudioSettingsTab()
                .tabItem { Label("Studio", systemImage: "rectangle.3.group") }
            Form {
                GenerationSettingsSection()
                PromptSettingsSection()
            }
            .formStyle(.grouped)
            .tabItem { Label("Create", systemImage: "sparkles") }
            Form {
                StorageSettingsSection()
                AboutSection()
            }
            .formStyle(.grouped)
            .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(minHeight: 460)
    }
}

private struct StudioSettingsTab: View {
    @Environment(StudioServer.self) private var server
    @AppStorage("mac.autoStart") private var autoStart = true
    @State private var showsLog = false

    var body: some View {
        Form {
            Section("Studio folder") {
                LabeledContent("Folder") {
                    Text(verbatim: server.root.path)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .forceLeftToRight()
                }
                if !StudioServer.isStudioRoot(server.root) {
                    Text("This folder doesn't contain the studio. Choose the folder that has mac.sh in it.")
                        .foregroundStyle(.orange)
                }
                HStack {
                    Button("Choose…") { chooseFolder() }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([server.root]) }
                    Button("Open Models Folder") {
                        NSWorkspace.shared.open(server.root.appendingPathComponent("app/models", isDirectory: true))
                    }
                }
            }
            Section("Server") {
                Toggle("Start the studio when the app opens", isOn: $autoStart)
                LabeledContent("Address") {
                    Text(verbatim: server.baseURL.absoluteString).textSelection(.enabled).forceLeftToRight()
                }
                if let lan = server.lanAddress {
                    LabeledContent("This Mac on Wi-Fi") {
                        HStack {
                            Text(verbatim: lan).textSelection(.enabled).forceLeftToRight()
                            Button {
                                PlatformActions.copy(lan)
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            .help(Text("Copy address"))
                        }
                    }
                }
                HStack {
                    if server.isRunning {
                        Button("Restart") { Task { await server.restart() } }
                        Button("Stop") { server.stop() }
                        Button("Open in Browser") { server.openInBrowser() }
                    } else {
                        Button("Start") { Task { await server.start() } }
                    }
                    Button("Run Setup in Terminal") { server.runSetupInTerminal() }
                }
            }
            Section {
                @Bindable var server = server
                Toggle("Share with iPhone and iPad", isOn: $server.shareOnNetwork)
                switch server.sharing {
                case .on(let address):
                    Label {
                        Text("Shared on Wi-Fi at \(address). Open Underss on your iPhone or iPad › Settings › Mac Studio and tap this Mac.")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    .font(.caption)
                case .unavailable(let reason):
                    Label {
                        Text(verbatim: reason)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .font(.caption)
                case .off:
                    Text(server.shareOnNetwork
                         ? "Start the studio to share it."
                         : "Lets your iPhone and iPad on the same Wi-Fi use the full studio. The studio has no password, so only share on networks you trust.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("iPhone and iPad")
            }
            Section {
                DisclosureGroup("Server log", isExpanded: $showsLog) {
                    if server.log.isEmpty {
                        Text("Nothing logged yet.").foregroundStyle(.secondary)
                    } else {
                        LogView(lines: Array(server.log.suffix(200)))
                            .frame(height: 200)
                        HStack {
                            Button("Copy Log") { PlatformActions.copy(server.log.joined(separator: "\n")) }
                            Button("Clear") { server.clearLog() }
                        }
                    }
                }
            }
            Section("Language") {
                Text("The app follows your Mac's language. To use Arabic just for this app, go to System Settings › General › Language & Region › Applications.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = server.root
        panel.prompt = String(localized: "Use This Folder")
        if panel.runModal() == .OK, let url = panel.url {
            server.setRoot(url)
            Task { await server.restart() }
        }
    }
}
