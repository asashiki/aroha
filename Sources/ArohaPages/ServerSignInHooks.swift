import Foundation
import ArohaCore

public enum ServerSignInHooks {
    /// Which kind of server answers at `url` (nil = could not tell).
    public static func detectKind(url: String) async -> ServerKind? {
        await ServerDetection.detectKind(url: url)
    }

    public static func normalised(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.contains("://") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
}
