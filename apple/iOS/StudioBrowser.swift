import Foundation
import Network
import Observation

/// Lists the Macs on this Wi-Fi that are sharing their studio (announced by the Mac app with Bonjour)
@MainActor
@Observable
final class StudioBrowser {
    struct Mac: Identifiable, Hashable {
        let name: String
        let host: String
        let port: Int
        var id: String { "\(name)|\(host):\(port)" }
        /// What goes in the address field: "192.168.1.20" or "192.168.1.20:1421"
        var address: String { port == StudioDiscovery.defaultPort ? host : "\(host):\(port)" }
    }

    private(set) var macs: [Mac] = []
    private(set) var isSearching = false
    @ObservationIgnored private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: StudioDiscovery.serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = results.compactMap(Self.mac(from:))
            Task { @MainActor in
                self?.macs = Array(Set(found)).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .ready: self?.isSearching = true
                case .failed, .cancelled: self?.isSearching = false
                default: break
                }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
        isSearching = false
    }

    /// The TXT record carries the studio's Wi-Fi address and port
    private nonisolated static func mac(from result: NWBrowser.Result) -> Mac? {
        guard case .service(let name, _, _, _) = result.endpoint,
              case .bonjour(let txt) = result.metadata,
              let host = txt[StudioDiscovery.hostKey], !host.isEmpty else { return nil }
        let port = txt[StudioDiscovery.portKey].flatMap(Int.init) ?? StudioDiscovery.defaultPort
        return Mac(name: name, host: host, port: port)
    }
}
