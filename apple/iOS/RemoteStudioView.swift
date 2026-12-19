import SwiftUI

/// The full studio (chat, transcribe, voice, all image models) running on the Mac, used over Wi-Fi.
struct RemoteStudioView: View {
    @AppStorage(SettingsKey.remoteAddress) private var address = ""
    @AppStorage(SettingsKey.remoteRecents) private var recentsText = ""
    @State private var connectedURL: URL?
    @State private var reloadToken = 0
    @State private var checking = false
    @State private var errorMessage: String?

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
    }

    private var connectForm: some View {
        Form {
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
                Text("Your Mac's address")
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
                Label("On the Mac, open Terminal in the studio folder and run: UAIS_HOST=0.0.0.0 ./mac.sh", systemImage: "1.circle")
                Label("Find the Mac's address in System Settings › Wi-Fi › Details (for example 192.168.1.20).", systemImage: "2.circle")
                Label("Keep both devices on the same Wi-Fi, enter the address above and tap Connect.", systemImage: "3.circle")
                Text("Anyone on the same network can open the studio while it's shared this way, so only do it on networks you trust.")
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
            errorMessage = String(localized: "Couldn't reach the studio. Check that it's running with UAIS_HOST=0.0.0.0 and that both devices are on the same Wi-Fi.")
        }
    }
}
