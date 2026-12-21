import SwiftUI

/// The full studio (chat, transcribe, voice, all image models) running on the Mac, used over Wi-Fi.
struct RemoteStudioView: View {
    @AppStorage(SettingsKey.remoteAddress) private var address = ""
    @AppStorage(SettingsKey.remoteRecents) private var recentsText = ""
    @State private var connectedURL: URL?
    @State private var reloadToken = 0
    @State private var checking = false
    @State private var errorMessage: String?
    @State private var browser = StudioBrowser()

    var body: some View {
        Group {
            if let connectedURL {
                StudioWebView(url: connectedURL, reloadToken: reloadToken)
                    .ignoresSafeArea(edges: .bottom)
                    .toolbar {
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            Button {
                                reloadToken += 1
                            } label: {
                                Label("Reload", systemImage: "arrow.clockwise")
                            }
                            Menu {
                                Button {
                                    UIApplication.shared.open(connectedURL)
                                } label: {
                                    Label("Open in Safari", systemImage: "safari")
                                }
                                Button {
                                    PlatformActions.copy(connectedURL.absoluteString)
                                } label: {
                                    Label("Copy address", systemImage: "doc.on.doc")
                                }
                            } label: {
                                Label("More", systemImage: "ellipsis.circle")
                            }
                            Button("Disconnect") { self.connectedURL = nil }
                        }
                    }
                    .navigationBarTitleDisplayMode(.inline)
            } else {
                connectForm
            }
        }
        .navigationTitle(Text("Mac Studio"))
        .onAppear { browser.start() }
        .onDisappear { browser.stop() }
    }

    /// Running on a Mac (the iPad app on Apple silicon) or in the Simulator, the studio can be on this very computer
    private var canUseThisMac: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return ProcessInfo.processInfo.isiOSAppOnMac
        #endif
    }

    /// Macs that announce their studio, plus this Mac when the app runs on one
    @ViewBuilder
    private var nearbySection: some View {
        Section {
            if canUseThisMac {
                macRow(title: Text("This Mac"), detail: Text(verbatim: "localhost"), symbol: "laptopcomputer") {
                    address = "localhost"
                }
            }
            ForEach(browser.macs) { mac in
                macRow(title: Text(verbatim: mac.name), detail: Text(verbatim: mac.address), symbol: "desktopcomputer") {
                    address = mac.address
                }
            }
            if browser.macs.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Looking for Macs sharing their studio…")
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
            }
        } header: {
            Text("Nearby Macs")
        } footer: {
            if browser.macs.isEmpty {
                Text("On your Mac, open Underss › Settings › Studio and turn on Share with iPhone and iPad.")
            }
        }
    }

    private func macRow(title: Text, detail: Text, symbol: String, select: @escaping () -> Void) -> some View {
        Button {
            select()
            Task { await connect() }
        } label: {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        title.foregroundStyle(.primary)
                        detail.font(.caption).foregroundStyle(.secondary).forceLeftToRight()
                    }
                } icon: {
                    Image(systemName: symbol)
                }
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .disabled(checking)
    }

    private var connectForm: some View {
        Form {
            nearbySection

            Section {
                TextField("192.168.1.20", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)
                Button {
                    Task { await connect() }
                } label: {
                    if checking {
                        ProgressView()
                    } else {
                        Text("Connect")
                    }
                }
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || checking)
            } header: {
                Text("Or type your Mac's address")
            } footer: {
                if let errorMessage {
                    Text(verbatim: errorMessage).foregroundStyle(.red)
                }
            }

            if !recents.isEmpty {
                Section {
                    ForEach(recents, id: \.self) { recent in
                        Button {
                            address = recent
                            Task { await connect() }
                        } label: {
                            Label {
                                Text(verbatim: recent).forceLeftToRight()
                            } icon: {
                                Image(systemName: "clock.arrow.circlepath")
                            }
                        }
                        .disabled(checking)
                    }
                    .onDelete { offsets in
                        var list = recents
                        list.remove(atOffsets: offsets)
                        recentsText = list.joined(separator: "\n")
                    }
                } header: {
                    Text("Recent")
                }
            }

            Section("How to connect") {
                Label("On your Mac, open Underss › Settings › Studio and turn on Share with iPhone and iPad.", systemImage: "1.circle")
                Label("Keep both devices on the same Wi-Fi. Your Mac appears under Nearby Macs; tap it.", systemImage: "2.circle")
                Label("Not listed? Type the Mac's address shown in that same setting, then tap Connect.", systemImage: "3.circle")
                Text("Anyone on the same network can open the studio while it's shared, so only share on networks you trust.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .themedListBackground()
    }

    private var recents: [String] {
        recentsText.split(separator: "\n").map(String.init)
    }

    /// Keeps the last few addresses that worked, newest first
    private func remember(_ entry: String) {
        var list = recents.filter { $0 != entry }
        list.insert(entry, at: 0)
        recentsText = list.prefix(5).joined(separator: "\n")
    }

    private func studioURL() -> URL? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "http://" + text }
        guard var components = URLComponents(string: text), components.host?.isEmpty == false else { return nil }
        if components.port == nil { components.port = 1420 }
        components.path = "/"
        components.queryItems = [URLQueryItem(name: "lang", value: AppLanguage.webQuery)]
        return components.url
    }

    private func isLocal(_ url: URL) -> Bool {
        ["localhost", "127.0.0.1", "::1"].contains(url.host ?? "")
    }

    private func connect() async {
        errorMessage = nil
        guard let url = studioURL() else {
            errorMessage = String(localized: "That address doesn't look right. Try something like 192.168.1.20")
            return
        }
        checking = true
        defer { checking = false }
        var request = URLRequest(url: url.deletingLastPathComponent().appendingPathComponent("api/health"))
        request.timeoutInterval = 4
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            connectedURL = url
            remember(address.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            errorMessage = isLocal(url)
                ? String(localized: "The studio isn't running on this Mac. Open Underss for Mac and start the studio, then try again.")
                : String(localized: "Couldn't reach the studio. On your Mac, open Underss › Settings › Studio, turn on Share with iPhone and iPad, and keep both devices on the same Wi-Fi.")
        }
    }
}
