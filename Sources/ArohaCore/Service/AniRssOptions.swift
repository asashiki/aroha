import AppKit
import Foundation

/// A sentence the user can read.
struct AniRssProblem: LocalizedError, Equatable {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// One pinned file. Whatever address it comes from, it counts only with this hash.
public struct AniRssPackage: Sendable {
    public var addresses: [URL]
    public var sha256: String
    public var size: Int64

    public init(addresses: [String], sha256: String, size: Int64) {
        self.addresses = addresses.map { URL(string: $0)! }
        self.sha256 = sha256; self.size = size
    }

    /// GitHub first, then the mirrors in mainland China. The first keeps every version, the others only the newest.
    static let java = AniRssPackage(
        addresses: [
            "https://github.com/adoptium/temurin25-binaries/releases/download/jdk-25.0.5.1%2B2/OpenJDK25U-jre_aarch64_mac_hotspot_25.0.5.1_2.tar.gz",
            "https://mirrors.ustc.edu.cn/adoptium/releases/temurin25-binaries/jdk-25.0.5.1%2B2/OpenJDK25U-jre_aarch64_mac_hotspot_25.0.5.1_2.tar.gz",
            "https://mirrors.tuna.tsinghua.edu.cn/Adoptium/25/jre/aarch64/mac/OpenJDK25U-jre_aarch64_mac_hotspot_25.0.5.1_2.tar.gz",
            "https://mirror.nju.edu.cn/adoptium/25/jre/aarch64/mac/OpenJDK25U-jre_aarch64_mac_hotspot_25.0.5.1_2.tar.gz",
        ],
        sha256: "70adbb3ce5cf924c8b60dd84272fdd5fba6d021014aa0c1f5cf66a198bd270c5", size: 56_303_568)

    /// 4.1.3. There is no official mirror.
    static let jar = AniRssPackage(
        addresses: ["https://github.com/wushuo894/ani-rss/releases/download/v4.1.3/ani-rss.jar"],
        sha256: "a1cd05d2f8048889f1b542c82dbc82cc22709a1df644c5cb40762b56902154ce", size: 57_311_983)
}

/// Everything a check needs to replace. The app uses the defaults.
public struct AniRssOptions: Sendable {
    /// Programs, settings and subscriptions.
    public var root: URL
    /// Where the shows go until the user chooses another folder.
    public var shows: URL
    /// `transmission-daemon`, part of the app bundle.
    public var helper: URL
    /// Where an ani-rss of the user's own keeps its settings.
    public var home: URL
    public var java = AniRssPackage.java
    public var jar = AniRssPackage.jar
    /// The downloader talks to this Mac only. For checks: nothing from outside can be downloaded then.
    public var isLoopbackOnly = false
    /// Between the start of the app and the start of the programs.
    public var startDelay = Duration.seconds(5)
    /// An address that delivers nothing for this long is given up.
    public var stall = Duration.seconds(10)
    /// How long the programs may take until they answer.
    public var patience = Duration.seconds(300)
    /// How often the downloads are looked at while all runs. Well within the hour for which ani-rss knows their names.
    public var renewal = Duration.seconds(45 * 60)
    /// Answer instead of the network in a check.
    public var protocols: [AnyClass] = []
    /// Asked before every start.
    public var proxy: @Sendable () -> AniRssProxy? = { AniRssProxy.system() }
    /// Bytes that can still be written there.
    public var space: @Sendable (URL) -> Int64? = { AniRssSystem.space(at: $0) }
    public var keys = AniRssKeys.keychain(service: "Aroha ani-rss")
    public var open: @MainActor @Sendable (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Called with the folder of the shows, nil when they are not on this Mac.
    public var folderChanged: @MainActor @Sendable (URL?) -> Void = { _ in }

    public init(root: URL, shows: URL, helper: URL, home: URL) {
        self.root = root; self.shows = shows; self.helper = helper; self.home = home
    }

    static var app: AniRssOptions {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        var options = AniRssOptions(root: ArohaPaths.appSupport.appendingPathComponent("services/ani-rss", isDirectory: true),
                                    shows: movies.appendingPathComponent("Aroha/自动追番", isDirectory: true),
                                    helper: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/transmission-daemon"),
                                    home: FileManager.default.homeDirectoryForCurrentUser)
        options.folderChanged = { LocalShows.shared.root = $0 }
        return options
    }
}

/// Where the key of the user's own ani-rss is kept.
public struct AniRssKeys: Sendable {
    public var read: @Sendable () -> String?
    /// nil removes it. false: not saved.
    public var write: @Sendable (String?) -> Bool

    public init(read: @escaping @Sendable () -> String?, write: @escaping @Sendable (String?) -> Bool) {
        self.read = read; self.write = write
    }

    static func keychain(service: String) -> AniRssKeys {
        @Sendable func query(_ more: [CFString: Any] = [:]) -> CFDictionary {
            [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "api-key"].merging(more) { a, _ in a } as CFDictionary
        }
        return AniRssKeys(read: {
            var result: CFTypeRef?
            // A build with another signature may not read it without the user's password. Asking for the key again is
            // friendlier than that dialog.
            guard SecItemCopyMatching(query([kSecReturnData: true, kSecUseAuthenticationUI: kSecUseAuthenticationUIFail]), &result) == errSecSuccess,
                  let data = result as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }, write: { key in
            SecItemDelete(query())
            guard let key else { return true }
            return SecItemAdd(query([kSecValueData: Data(key.utf8)]), nil) == errSecSuccess
        })
    }
}
