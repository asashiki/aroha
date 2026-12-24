import CryptoKit
import Foundation

/// The invitation to a room. The room number and the key both come from its secret; only the room number is ever sent.
public struct WatchInvite: Equatable, Sendable {
    public static let defaultHost = "watch.aroha.win"

    /// `host` or `host:port` of the room server.
    public let host: String
    let secret: Data

    /// A new room on the public server.
    public init() {
        self.init(secret: Self.randomSecret(), host: Self.defaultHost)
    }

    /// A new room on a server of one's own; nil when `host` is not `host` or `host:port`.
    public init?(host: String) {
        guard let host = Self.normalized(host) else { return nil }
        self.init(secret: Self.randomSecret(), host: host)
    }

    /// The first invitation in a pasted text, as a web or an app link. A link with a bad server is refused, not moved to the default one.
    public init?(_ text: String) {
        let link = /(?:https:\/\/(?:www\.)?aroha\.win\/watch\/?#|aroha:\/\/watch\/)([A-Za-z0-9_\-]{22})(?![A-Za-z0-9_\-])\/?([?&][!-;=?-_a-z~]*)?/
            .ignoresCase()
        guard let match = text.firstMatch(of: link), let secret = Data(base64URL: String(match.1)), secret.count == 16 else { return nil }
        var host = Self.defaultHost
        // `&amp;` comes from the source of a web page.
        for item in (match.2 ?? "").replacingOccurrences(of: "&amp;", with: "&").split(whereSeparator: { "?&".contains($0) }) {
            guard item.hasPrefix("s=") else {
                // Some other spelling of `&`: a server is meant, but which one is not clear.
                if item.contains(";s=") { return nil }
                continue
            }
            guard !Self.goesOnBeyondASCII(match.0, text[match.range.upperBound...]),
                  let own = Self.normalized(Self.trimmed(item.dropFirst(2).removingPercentEncoding ?? "")) else { return nil }
            host = own
        }
        self.init(secret: secret, host: host)
    }

    init(secret: Data, host: String) {
        self.secret = secret
        self.host = host
    }

    public var webURL: URL { URL(string: "https://aroha.win/watch#\(secret.base64URL)" + (isDefault ? "" : "&s=\(host)"))! }
    public var appURL: URL { URL(string: "aroha://watch/\(secret.base64URL)" + (isDefault ? "" : "?s=\(host)"))! }

    var room: String { derive("aroha-watch room", 16).withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() } }
    var key: SymmetricKey { derive("aroha-watch key", 32) }

    func socketURL(member: String) -> URL {
        URL(string: "\(isLocal ? "ws" : "wss")://\(host)/v1/rooms/\(room)?member=\(member)")!
    }

    private var isDefault: Bool { host == Self.defaultHost }

    private var isLocal: Bool {
        let name = host.hasPrefix("[") ? String(host.prefix { $0 != "]" }) + "]" : String(host.prefix { $0 != ":" })
        return ["localhost", "127.0.0.1", "[::1]"].contains(name)
    }

    private func derive(_ info: String, _ count: Int) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), info: Data(info.utf8), outputByteCount: count)
    }

    private static func randomSecret() -> Data {
        SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
    }

    /// Without what belongs to the sentence around the link. `]` stays when it closes an IPv6 address.
    private static func trimmed(_ host: String) -> String {
        let sentence = CharacterSet(charactersIn: ".,;!?)\"'")
        let host = host.trimmingCharacters(in: sentence)
        guard host.hasSuffix("]"), !host.contains("[") else { return host }
        return String(host.dropLast()).trimmingCharacters(in: sentence)
    }

    /// True for `nas.例子.cn`, of which the link's pattern has only seen `nas.`. Words after a finished name are fine.
    private static func goesOnBeyondASCII(_ link: Substring, _ rest: Substring) -> Bool {
        let letters = rest.prefix { !$0.isASCII && ($0.isLetter || $0.isNumber) }
        guard !letters.isEmpty else { return false }
        let next = rest[letters.endIndex...].prefix(2)
        return link.hasSuffix(".") || next.count == 2 && next.first == "." && (next.last!.isLetter || next.last!.isNumber)
    }

    /// Only a name, an IPv4 or a bracketed IPv6 address and a port: no user, path or scheme can hide in it.
    private static func normalized(_ host: String) -> String? {
        let host = host.lowercased()
        guard let match = host.wholeMatch(of: /([a-z0-9](?:[a-z0-9.\-]{0,251}[a-z0-9])?|\[[0-9a-f:.]{2,45}\])(?::([0-9]{1,5}))?/),
              !match.1.contains(".."), URL(string: "wss://\(host)/")?.host() != nil else { return nil }
        if let port = match.2 {
            guard let number = Int(port), (1...65535).contains(number) else { return nil }
        }
        return host
    }
}

// The secret is the whole protection of a room, so it must not end up in a log by accident.
extension WatchInvite: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "WatchInvite(\(host))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["host": host]) }
}

extension Data {
    init?(base64URL text: String) {
        guard text.utf8.allSatisfy({ $0 != UInt8(ascii: "+") && $0 != UInt8(ascii: "/") && $0 != UInt8(ascii: "=") }) else { return nil }
        let standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: standard + String(repeating: "=", count: (4 - standard.count % 4) % 4))
    }

    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
