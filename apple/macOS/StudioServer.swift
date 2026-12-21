import Foundation
import AppKit
import Observation

/// Starts and stops the studio's Node server (scripts/server/serve.cjs) and reports when it's reachable.
/// If a server is already running on the port (for example from ./mac.sh), the app just uses it.
@MainActor
@Observable
final class StudioServer {
    enum State: Equatable {
        case stopped
        case starting
        case running(external: Bool)
        case needsSetup(String)
        case failed(String)
    }

    private(set) var state: State = .stopped
    private(set) var log: [String] = []
    var root: URL

    let port: Int
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private let advertiser = StudioAdvertiser()

    static let rootDefaultsKey = "studioRoot"
    static let shareDefaultsKey = "studio.shareOnNetwork"

    /// Whether the iPhone and iPad apps on the same Wi-Fi can use this studio
    enum Sharing: Equatable {
        case off
        /// Reachable on the network at this address and announced with Bonjour
        case on(address: String)
        /// Sharing is wanted but the studio can't be reached on the network
        case unavailable(String)
    }

    private(set) var sharing: Sharing = .off

    /// The person's choice; changing it rebinds the studio and starts or stops the announcement
    var shareOnNetwork: Bool = UserDefaults.standard.bool(forKey: StudioServer.shareDefaultsKey) {
        didSet {
            guard shareOnNetwork != oldValue else { return }
            UserDefaults.standard.set(shareOnNetwork, forKey: Self.shareDefaultsKey)
            Task { await applySharingChange() }
        }
    }

    init(port: Int = 1420) {
        self.port = port
        self.root = StudioServer.initialRoot()
    }

    var baseURL: URL { URL(string: "http://localhost:\(port)/")! }

    var webURL: URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "lang", value: AppLanguage.webQuery)]
        return components.url!
    }

    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    /// True when the server was started outside the app (for example by ./mac.sh)
    var isExternal: Bool {
        if case .running(let external) = state { return external }
        return false
    }

    /// This Mac's Wi-Fi/Ethernet address, for connecting from the iPhone app
    var lanAddress: String? {
        var address: String?
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return nil }
        defer { freeifaddrs(interfaces) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            guard let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: interface.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                address = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                if name == "en0" { break }
            }
        }
        return address
    }

    func openInBrowser() {
        NSWorkspace.shared.open(webURL)
    }

    func clearLog() {
        log.removeAll()
    }

    // MARK: Studio folder

    static func isStudioRoot(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent("scripts/server/serve.cjs").path)
    }

    private static func initialRoot() -> URL {
        if let saved = UserDefaults.standard.string(forKey: rootDefaultsKey) {
            let url = URL(fileURLWithPath: saved, isDirectory: true)
            if isStudioRoot(url) { return url }
        }
        // Built from this repository: Info.plist carries $(SRCROOT)/..
        if let fromBuild = Bundle.main.object(forInfoDictionaryKey: "LSStudioRoot") as? String, !fromBuild.isEmpty {
            let url = URL(fileURLWithPath: fromBuild, isDirectory: true).standardizedFileURL
            if isStudioRoot(url) { return url }
        }
        // Next to the app (the app copied into the studio folder)
        let besideApp = Bundle.main.bundleURL.deletingLastPathComponent()
        if isStudioRoot(besideApp) { return besideApp }
        return besideApp
    }

    func setRoot(_ url: URL) {
        root = url.standardizedFileURL
        UserDefaults.standard.set(root.path, forKey: Self.rootDefaultsKey)
    }

    // MARK: Lifecycle

    func start() async {
        if case .starting = state { return }
        if await isHealthy() {
            state = .running(external: process == nil)
            await updateSharing()
            return
        }
        guard Self.isStudioRoot(root) else {
            state = .needsSetup(String(localized: "Choose the Portable AI Studio folder in Settings (the folder that contains mac.sh)."))
            return
        }
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("app/dist/index.html").path) else {
            state = .needsSetup(String(localized: "The studio hasn't been set up on this Mac yet. Run the one-time setup, then start it again."))
            return
        }
        guard let node = findNode() else {
            state = .needsSetup(String(localized: "Node.js wasn't found. Run the one-time setup; it downloads a private copy."))
            return
        }

        state = .starting
        appendLog("Starting \(node.path) scripts/server/serve.cjs in \(root.path)")
        let proc = Process()
        proc.executableURL = node
        proc.arguments = [root.appendingPathComponent("scripts/server/serve.cjs").path]
        proc.currentDirectoryURL = root
        var env = ProcessInfo.processInfo.environment
        env["PORT"] = String(port)
        // The studio only listens to this Mac unless sharing is on (it has no login)
        if shareOnNetwork {
            env["UAIS_HOST"] = "0.0.0.0"
        } else {
            env.removeValue(forKey: "UAIS_HOST")
        }
        // GUI apps start with a bare PATH; add the usual tool locations the backends may need
        let extraPath = ["/opt/homebrew/bin", "/usr/local/bin", node.deletingLastPathComponent().path]
        env["PATH"] = (extraPath + [(env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")]).joined(separator: ":")
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in self?.appendLog(text) }
        }
        proc.terminationHandler = { [weak self] finished in
            Task { @MainActor in
                guard let self, self.process === finished else { return }
                self.process = nil
                pipe.fileHandleForReading.readabilityHandler = nil
                if case .starting = self.state {
                    self.state = .failed(String(localized: "The studio server stopped while starting. See the log for details."))
                } else if case .running = self.state {
                    self.state = .stopped
                }
            }
        }

        do {
            try proc.run()
            process = proc
        } catch {
            state = .failed(error.localizedDescription)
            return
        }

        for _ in 0..<120 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard process != nil else { return }
            if await isHealthy() {
                state = .running(external: false)
                await updateSharing()
                return
            }
        }
        state = .failed(String(localized: "The studio server didn't answer within a minute. See the log for details."))
    }

    /// Stops the server this app started (SIGTERM lets it shut its model backends down too)
    func stop() {
        advertiser.stop()
        sharing = .off
        guard let proc = process else {
            state = .stopped
            return
        }
        proc.terminate()
        process = nil
        state = .stopped
    }

    // MARK: Sharing with iPhone and iPad

    private func applySharingChange() async {
        guard isRunning else {
            if !shareOnNetwork { sharing = .off }
            return
        }
        // A studio this app started is restarted so it listens on the network (or stops doing so)
        if process != nil {
            await restart()
        } else {
            await updateSharing()
        }
    }

    /// Checks the studio really answers on the Wi-Fi address before announcing it
    private func updateSharing() async {
        guard shareOnNetwork, isRunning else {
            advertiser.stop()
            sharing = .off
            return
        }
        guard let address = lanAddress else {
            advertiser.stop()
            sharing = .unavailable(String(localized: "This Mac isn't connected to Wi-Fi or Ethernet."))
            return
        }
        if await isHealthy(at: URL(string: "http://\(address):\(port)/")!) {
            advertiser.start(name: Host.current().localizedName ?? Brand.name, address: address, port: port)
            sharing = .on(address: address)
        } else {
            advertiser.stop()
            sharing = .unavailable(isExternal
                ? String(localized: "The studio was started outside the app and only listens to this Mac. Stop it, then start it from here.")
                : String(localized: "The studio doesn't answer on the network. Check that the firewall allows incoming connections for Node."))
        }
    }

    /// Blocking stop used when the app quits, so no server is left behind
    nonisolated func stopAndWait(_ proc: Process?) {
        guard let proc, proc.isRunning else { return }
        proc.terminate()
        let deadline = Date().addingTimeInterval(5)
        while proc.isRunning && Date() < deadline { usleep(100_000) }
        if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
    }

    var runningProcess: Process? { process }

    func restart() async {
        stop()
        try? await Task.sleep(nanoseconds: 800_000_000)
        await start()
    }

    /// Opens Terminal and runs ./mac.sh, which downloads Node, the engines and builds the interface
    func runSetupInTerminal() {
        let escaped = root.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = "tell application \"Terminal\"\nactivate\ndo script \"cd \\\"\(escaped)\\\" && ./mac.sh\"\nend tell"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        try? proc.run()
    }

    // MARK: Helpers

    private func isHealthy(at base: URL? = nil) async -> Bool {
        var request = URLRequest(url: (base ?? baseURL).appendingPathComponent("api/health"))
        request.timeoutInterval = 1.5
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    private func findNode() -> URL? {
        let candidates = [
            root.appendingPathComponent("app/tools/node-mac/bin/node").path,
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
        ]
        if let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return URL(fileURLWithPath: found)
        }
        // nvm installs
        let nvm = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".nvm/versions/node")
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvm.path).sorted().reversed() {
            for version in versions {
                let path = nvm.appendingPathComponent(version).appendingPathComponent("bin/node").path
                if FileManager.default.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
            }
        }
        return nil
    }

    private func appendLog(_ text: String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        log.append(contentsOf: lines)
        if log.count > 800 { log.removeFirst(log.count - 800) }
    }
}
