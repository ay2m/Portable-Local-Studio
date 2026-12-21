import Foundation
import Network

/// Announces the studio on the local network with Bonjour, so the iPhone and iPad apps list this Mac
/// without anyone typing an address. The listener only exists to carry the announcement: the studio
/// itself is served by Node, and the TXT record says where.
@MainActor
final class StudioAdvertiser {
    private var listener: NWListener?

    var isAdvertising: Bool { listener != nil }

    func start(name: String, address: String, port: Int) {
        stop()
        guard let listener = try? NWListener(using: .tcp) else { return }
        var txt = NWTXTRecord()
        txt[StudioDiscovery.hostKey] = address
        txt[StudioDiscovery.portKey] = String(port)
        listener.service = NWListener.Service(name: name, type: StudioDiscovery.serviceType, domain: nil, txtRecord: txt)
        // Nobody should connect to this listener; turn away anything that tries
        listener.newConnectionHandler = { $0.cancel() }
        listener.start(queue: .main)
        self.listener = listener
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }
}
