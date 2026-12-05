import Foundation

/// Well-known on-disk locations. Emby tokens live in support/credentials (0700 dir, 0600 files).
public enum ArohaPaths {
    public static var support: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aroha", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    /// Unix socket for the CLI / Agent control plane (JSON lines).
    public static var socket: String { support.appendingPathComponent("aroha.sock").path }
    public static var logs: URL { dir("logs") }
    public static var images: URL { dir("images") }
    public static var libraries: URL { dir("libraries") }
    /// Interpolation runtime files (generated .vpy + stats.json).
    public static var rife: URL { support.appendingPathComponent("rife", isDirectory: true) }

    static func dir(_ name: String) -> URL {
        let u = support.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// Open-source GLSL shaders (Anime4K, ArtCNN) downloaded by scripts/fetch-shaders.sh. AROHA_SHADERS overrides.
    public static var shaderDir: String? {
        if let e = ProcessInfo.processInfo.environment["AROHA_SHADERS"], !e.isEmpty { return e }
        let d = support.appendingPathComponent("shaders")
        return FileManager.default.fileExists(atPath: d.appendingPathComponent("Anime4K").path) ? d.path : nil
    }
}
