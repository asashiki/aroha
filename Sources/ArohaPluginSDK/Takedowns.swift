import Foundation

/// One line of the hand-kept `modules/takedowns.json`.
public struct Takedown: Codable, Hashable, Sendable {
    public let id: String
    /// Shown to the user as it is.
    public let reason: String
    /// Versions from here on are fine again. nil: every version is taken down.
    public let fixedIn: String?
    /// Only the collector uses this: nothing from this repository is listed, whatever its id.
    public let repo: String?

    func covers(_ manifest: PluginManifest) -> Bool {
        id == manifest.id && (fixedIn.map { CatalogFiles.older(manifest.version, than: $0) } ?? true)
    }
}

/// The local copy of the list. Its modification date is the time of the last check the server answered.
/// Nothing here needs the main actor: a module that hangs the app must still be off at the next launch.
struct TakedownFile: Sendable {
    let root: URL
    let download: @Sendable (URL, Int) async throws -> Data

    private var file: URL { root.appendingPathComponent("takedowns.json") }
    static let interval: TimeInterval = 24 * 3600

    func cached() -> [Takedown]? {
        (try? Data(contentsOf: file)).flatMap { try? CatalogFiles.parseTakedowns($0) }
    }

    /// Seconds until the next check, 0 when one is due.
    var wait: TimeInterval {
        // A fresh URL: resource values are cached per instance.
        guard let last = try? URL(fileURLWithPath: file.path).resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate else { return 0 }
        let age = Date.now.timeIntervalSince(last)
        return age < 0 ? 0 : max(0, Self.interval - age)
    }

    /// The new list, or nil when no check is due, no catalog module is installed or the check failed.
    func checkIfDue() async -> [Takedown]? {
        guard wait == 0, !CatalogFiles.modules(in: root).isEmpty else { return nil }
        return try? await refresh()
    }

    func refresh() async throws -> [Takedown] {
        do {
            let data = try await download(CatalogFiles.takedowns, CatalogFiles.maxTakedownSize)
            let list = try CatalogFiles.parseTakedowns(data)
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
            return list
        } catch let error as CatalogError {
            // The server answered with something unusable: keep the old list and ask again tomorrow.
            // Being offline throws a URLError instead and does not count.
            if !FileManager.default.fileExists(atPath: file.path) { try? Data().write(to: file) }
            try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: file.path)
            throw error
        }
    }
}
