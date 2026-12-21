import Foundation

/// How the Mac announces its studio on the local network and how the iPhone and iPad find it
enum StudioDiscovery {
    /// Bonjour service type. Also listed under NSBonjourServices in both Info.plists.
    static let serviceType = "_underss._tcp"
    /// TXT record keys: the studio's address and port on the Wi-Fi network
    static let hostKey = "host"
    static let portKey = "port"
    static let defaultPort = 1420
}
