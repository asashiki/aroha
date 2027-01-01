import Foundation

/// On-disk locations. Same Application Support folder as v1, so servers, Bangumi token, danmaku matches carry over.
public enum ArohaPaths {
    public static let appSupport: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return ensure(base.appendingPathComponent("Aroha", isDirectory: true))
    }()
    public static let caches: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return ensure(base.appendingPathComponent("Aroha", isDirectory: true))
    }()
    public static let logs: URL = {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        return ensure(base.appendingPathComponent("Logs/Aroha", isDirectory: true))
    }()
    /// Per-user 0700 folder of 0600 token files (v1 layout). A phone's stay out of its backups.
    public static let credentials: URL = {
        let folder = ensure(appSupport.appendingPathComponent("credentials", isDirectory: true), mode: 0o700)
        keepOutOfBackups(folder)
        return folder
    }()
    /// Installed script plugins (`.arohaplugin` folders).
    public static let plugins: URL = ensure(appSupport.appendingPathComponent("Plugins", isDirectory: true))
    /// Per-plugin data folders.
    public static func pluginData(_ id: String) -> URL { ensure(appSupport.appendingPathComponent("PluginData/\(id)", isDirectory: true)) }
    public static let screenshots: URL = {
        #if os(iOS)
        // An app on a phone may not write into its pictures folder. From here they go on to the photo library.
        return FileManager.default.temporaryDirectory.appendingPathComponent("Screenshots", isDirectory: true)
        #else
        let base = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Aroha", isDirectory: true)
        #endif
    }()

    /// For a phone's backups. A Mac's are the user's own business.
    public static func keepOutOfBackups(_ folder: URL) {
        #if os(iOS)
        var folder = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        #endif
    }

    @discardableResult
    public static func ensure(_ url: URL, mode: Int? = nil) -> URL {
        var attrs: [FileAttributeKey: Any]? = nil
        if let mode { attrs = [.posixPermissions: mode] }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: attrs)
        return url
    }
}
