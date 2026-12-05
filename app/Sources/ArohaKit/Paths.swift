import Foundation

/// Well-known on-disk locations. Nothing here holds secrets: tokens live in the Keychain.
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
    /// RIFE plugin copies (re-signed, install names patched) produced by scripts/setup-rife.sh.
    public static var rife: URL { support.appendingPathComponent("rife", isDirectory: true) }

    static func dir(_ name: String) -> URL {
        let u = support.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// GLSL shaders are read from the local Tigerest Theater profile — never copied into the repo.
    public static var shaderDir: String? {
        if let e = ProcessInfo.processInfo.environment["AROHA_SHADERS"], !e.isEmpty { return e }
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Tigerest Theater/profiles")
        guard let profiles = try? FileManager.default.contentsOfDirectory(atPath: base.path) else { return nil }
        for p in profiles.sorted() {
            let d = base.appendingPathComponent(p).appendingPathComponent("mpv/shaders")
            if FileManager.default.fileExists(atPath: d.appendingPathComponent("Anime4K").path) { return d.path }
        }
        return nil
    }

    public static let tigerestApp = "/Applications/Tigerest Theater.app"
    public static var rifeModel: String { tigerestApp + "/Contents/Resources/rife/model" }
}
