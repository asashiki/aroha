#if os(macOS)
import CFNetwork
import Darwin
import Foundation

/// Where ani-rss sends its requests. The downloads themselves never go through it.
public struct AniRssProxy: Equatable, Sendable {
    public var host: String
    public var port: Int
    public var isSocks: Bool
    /// The sites it is used for. nil: those that ani-rss knows.
    public var sites: [String]?

    public init(host: String, port: Int, isSocks: Bool = false, sites: [String]? = nil) {
        self.host = host; self.port = port; self.isSocks = isSocks; self.sites = sites
    }

    /// As set in System Settings. Neither program looks there by itself.
    static func system() -> AniRssProxy? {
        from(CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] ?? [:])
    }

    static func from(_ settings: [String: Any]) -> AniRssProxy? {
        for name in ["HTTPS", "HTTP", "SOCKS"] {
            guard settings[name + "Enable"] as? Int == 1, let host = settings[name + "Proxy"] as? String, !host.isEmpty,
                  let port = settings[name + "Port"] as? Int, (1...65535).contains(port) else { continue }
            return AniRssProxy(host: host, port: port, isSocks: name == "SOCKS")
        }
        return nil
    }
}

enum AniRssSystem {
    /// Does traffic to the outside go through a tunnel (`utun`), as with the TUN mode of proxy tools? Sends nothing:
    /// connecting a UDP socket only looks up the route. An ordinary VPN counts too.
    static func usesTunnel() -> Bool {
        let descriptor = socket(AF_INET, SOCK_DGRAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(443).bigEndian
        address.sin_addr.s_addr = inet_addr("1.1.1.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isRouted = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, length) == 0 && getsockname(descriptor, $0, &length) == 0 }
        }
        guard isRouted else { return false }
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return false }
        defer { freeifaddrs(list) }
        return sequence(first: list, next: { $0?.pointee.ifa_next }).contains { entry in
            guard let entry, let own = entry.pointee.ifa_addr, own.pointee.sa_family == sa_family_t(AF_INET) else { return false }
            let ip = own.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            return ip == address.sin_addr.s_addr && String(cString: entry.pointee.ifa_name).hasPrefix("utun")
        }
    }

    /// Tells this Mac from another one with the same data, as after moving to a new Mac.
    static var hardwareID: String? {
        var id = [UInt8](repeating: 0, count: 16), limit = timespec(tv_sec: 1, tv_nsec: 0)
        guard gethostuuid(&id, &limit) == 0 else { return nil }
        return id.map { String(format: "%02x", $0) }.joined()
    }

    /// Bytes that can still be written to the disk of a file or folder, or of its nearest parent that exists.
    static func space(at url: URL) -> Int64? {
        var url = url
        while !FileManager.default.fileExists(atPath: url.path), url.path != "/" { url.deleteLastPathComponent() }
        // A fresh URL: the values of a used one are cached.
        let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        // The first is 0 on disks that don't support it.
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    static func gigabytes(_ bytes: Int64) -> String { bytes < 1_000_000_000 ? "不到 1 GB" : " \(bytes / 1_000_000_000) GB" }

    /// Where an ani-rss of the user's own may answer on this Mac, and the key from its settings.
    static func ownInstallation(_ home: URL) -> (addresses: [URL], key: String?) {
        func object(_ file: URL) -> [String: Any]? {
            (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        // The desktop version chooses its port and folder.
        let desktop = object(home.appendingPathComponent("ani-rss-desktop/settings.json"))?["settings"] as? [String: Any]
        let written = desktop?["port"] as? String, chosen: Int? = (desktop?["port"] as? NSNumber)?.intValue ?? written.flatMap { Int($0) }
        var ports = [7789]
        if let chosen, (1...65535).contains(chosen), chosen != 7789 { ports.insert(chosen, at: 0) }
        var folders = [home.appendingPathComponent("ani-rss")]
        if let folder = desktop?["dataDir"] as? String, !folder.isEmpty { folders.insert(URL(fileURLWithPath: folder), at: 0) }
        let keys: [String] = folders.compactMap { object($0.appendingPathComponent("config.v2.json"))?["apiKey"] as? String }
        return (ports.map { URL(string: "http://127.0.0.1:\($0)")! }, keys.first { !$0.isEmpty })
    }
}
#endif
