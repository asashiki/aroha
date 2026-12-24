import CryptoKit
import Darwin
import Foundation
import JavaScriptCore

/// The store is a fixed-origin, two-file format. Never follow redirects or unpack archives.
enum CatalogFiles {
    static let site = URL(string: "https://aroha.win/")!
    static let feed = site.appendingPathComponent("modules/catalog-v2.json")
    static let communityFeed = site.appendingPathComponent("modules/community.json")
    static let takedowns = site.appendingPathComponent("modules/takedowns.json")
    static let maxCatalogSize = 512 * 1024
    static let maxCommunitySize = 1024 * 1024
    static let maxTakedownSize = 64 * 1024
    static let maxScriptSize = 1024 * 1024
    private static let idPattern = #"[a-z][a-z0-9_-]*(?:\.[a-z0-9_-]+)+"#

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func download(_ url: URL, limit: Int) async throws -> Data {
        guard [feed, communityFeed, takedowns].contains(url)
                || matches(url.absoluteString, #"https://aroha\.win/modules/[a-z0-9][a-z0-9_-]{0,94}\.arohaplugin/main\.js"#)
                || matches(url.absoluteString, #"https://aroha\.win/modules/community/"# + idPattern + #"/[a-f0-9]{40}/main\.js"#) else {
            throw CatalogError.source
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 24
        let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard response.url == url, let status = (response as? HTTPURLResponse)?.statusCode else { throw CatalogError.source }
        guard status != 404 else { throw CatalogError.missing }
        guard status == 200 else { throw CatalogError.source }
        guard response.expectedContentLength <= limit else { throw CatalogError.limit }
        var result = Data()
        for try await byte in bytes {
            guard result.count < limit else { throw CatalogError.limit }
            result.append(byte)
        }
        return result
    }

    private struct Feed: Decodable { let schema: Int; let plugins: [CatalogPlugin] }

    static func parse(_ data: Data) throws -> [CatalogPlugin] {
        guard data.count <= maxCatalogSize,
              let catalog = try? JSONDecoder().decode(Feed.self, from: data),
              catalog.schema == 1, catalog.plugins.count <= 200 else { throw CatalogError.invalid }
        var ids = Set<String>()
        for plugin in catalog.plugins {
            guard plugin.source == nil, ids.insert(plugin.id).inserted, isPath(plugin.path), valid(plugin.manifest),
                  matches(plugin.sha256, #"[a-f0-9]{64}"#) else { throw CatalogError.invalid }
        }
        return catalog.plugins
    }

    private struct CommunityFeed: Decodable {
        struct Item: Decodable {
            let plugin: CatalogPlugin?
            init(from decoder: any Decoder) { plugin = try? CatalogPlugin(from: decoder) }
        }
        let schema: Int
        let plugins: [Item]
    }

    /// Written by strangers: one bad entry must not hide the others.
    static func parseCommunity(_ data: Data) throws -> [CatalogPlugin] {
        guard data.count <= maxCommunitySize,
              let catalog = try? JSONDecoder().decode(CommunityFeed.self, from: data),
              catalog.schema == 1, catalog.plugins.count <= 300 else { throw CatalogError.invalid }
        var ids = Set<String>()
        return catalog.plugins.compactMap(\.plugin).filter { plugin in
            // Nobody reviews these, so none of them gets a program that runs beside the app.
            guard let source = plugin.source, valid(source), valid(plugin.manifest),
                  plugin.manifest.service == nil, plugin.manifest.requires?.contains("service") != true,
                  !plugin.id.hasPrefix("aroha."), !plugin.id.hasPrefix("example."),
                  plugin.path == "modules/community/\(plugin.id)/\(source.commit)",
                  matches(plugin.sha256, #"[a-f0-9]{64}"#) else { return false }
            return ids.insert(plugin.id).inserted
        }
    }

    static func parseTakedowns(_ data: Data) throws -> [Takedown] {
        struct List: Decodable { let schema: Int; let modules: [Takedown] }
        guard data.count <= maxTakedownSize, let list = try? JSONDecoder().decode(List.self, from: data), list.schema == 1,
              list.modules.allSatisfy({ item in
                  matches(item.id, idPattern) && !item.reason.isEmpty && item.reason.count <= 100
                      && item.fixedIn.map(isVersion) != false
              }) else { throw CatalogError.invalid }
        return list.modules
    }

    private static func version(_ value: String) -> [Int] {
        var parts = value.split(separator: ".").compactMap { Int($0) }
        while parts.last == 0 { parts.removeLast() }
        return parts
    }

    static func older(_ a: String, than b: String) -> Bool { version(a).lexicographicallyPrecedes(version(b)) }

    static func isVersion(_ value: String) -> Bool { matches(value, #"[0-9]{1,8}(?:\.[0-9]{1,8}){0,3}"#) }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: "\\A" + pattern + "\\z", options: .regularExpression) != nil
    }

    static func isPath(_ path: String) -> Bool {
        matches(path, #"modules/[a-z0-9][a-z0-9_-]{0,94}\.arohaplugin"#)
    }

    private static func valid(_ s: CatalogSource) -> Bool {
        matches(s.repo, #"[A-Za-z0-9_-]{1,64}/[A-Za-z0-9._-]{1,100}"#) && s.repoId > 0 && s.stars >= 0
            && matches(s.commit, #"[a-f0-9]{40}"#) && matches(s.license, #"[A-Za-z0-9.+-]{1,64}"#)
    }

    static func valid(_ m: PluginManifest) -> Bool {
        guard m.kind == .script, m.id.count <= 96, matches(m.id, idPattern), isVersion(m.version), HostAccess.valid(m),
              matches(m.symbol, #"[a-zA-Z0-9_.-]{1,100}"#), matches(m.tint, #"#[a-fA-F0-9]{6}"#),
              !m.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, m.name.count <= 80,
              m.summary.count <= 1000, m.category.count <= 32, (m.author?.count ?? 0) <= 100,
              (m.requires?.count ?? 0) <= 32, (m.apiVersion ?? 1) > 0,
              m.config.count <= 48, Set(m.config.map(\.key)).count == m.config.count else { return false }
        if let homepage = m.homepageURL {
            guard let link = URL(string: homepage), link.scheme == "https", link.host != nil,
                  link.user == nil, link.password == nil else { return false }
        }
        for field in m.config {
            guard matches(field.key, #"[a-zA-Z0-9_-]{1,80}"#), field.key != "enabled",
                  !field.title.isEmpty, field.title.count <= 100, (field.help?.count ?? 0) <= 1000 else { return false }
            switch field.type {
            case .choice:
                guard let options = field.options, !options.isEmpty, options.count <= 100,
                      Set(options.map(\.value)).count == options.count else { return false }
            case .number, .slider:
                let min = field.min ?? 0, max = field.max ?? 1, step = field.step ?? 1
                guard min.isFinite, max.isFinite, step.isFinite, step > 0,
                      abs(min) < 1e12, abs(max) < 1e12, step < 1e12,
                      (field.type != .slider && (field.min == nil || field.max == nil)) || max > min else { return false }
                if let value = field.defaultValue {
                    guard let v = Double(value), v.isFinite, abs(v) < 1e12 else { return false }
                }
            default: break
            }
        }
        return true
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func validateScript(_ data: Data, _ plugin: CatalogPlugin) throws {
        guard !data.isEmpty, data.count <= maxScriptSize else { throw CatalogError.limit }
        guard hash(data) == plugin.sha256 else { throw CatalogError.checksum }
        guard !data.contains(0), let source = String(data: data, encoding: .utf8),
              !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let js = JSContext(), let script = JSStringCreateWithCFString(source as CFString) else {
            throw CatalogError.script
        }
        defer { JSStringRelease(script) }
        guard JSCheckScriptSyntax(js.jsGlobalContextRef, script, nil, 1, nil) else { throw CatalogError.script }
    }

    /// Sibling directory exchange keeps the previous package intact until the new script starts.
    @MainActor static func stage(_ plugin: CatalogPlugin, data: Data, into destination: URL,
                                replacing old: PluginManifest?, activate: () throws -> Void) throws {
        let root = destination.deletingLastPathComponent()
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        guard isDirectory(root), isDirectory(root.deletingLastPathComponent()) else { throw CatalogError.conflict }
        if let old {
            guard read(destination)?.manifest == old else { throw CatalogError.conflict }
        }
        // The receipt's keys sit beside the manifest's own in one manifest.json.
        func object(_ value: some Encodable) throws -> [String: Any] {
            guard let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any] else {
                throw CatalogError.invalid
            }
            return object
        }
        let manifest = try object(plugin.manifest).merging(object(plugin.receipt)) { _, receipt in receipt }
        let json = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
        // Without an `old` one there can still be a package here: a local module with its id stood in for it at launch.
        try exchange(into: destination, replacing: old != nil || isDirectory(destination), prepare: { staging in
            try fm.createDirectory(at: staging, withIntermediateDirectories: false)
            try json.write(to: staging.appendingPathComponent("manifest.json"))
            try data.write(to: staging.appendingPathComponent("main.js"))
        }, activate: activate)
    }

    /// Both local and catalog installs must roll back the files before restarting the old script.
    @MainActor static func exchange(into destination: URL, replacing: Bool,
                                    prepare: (URL) throws -> Void, activate: () throws -> Void) throws {
        let staging = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: true)
        var clean = true
        defer { if clean { try? FileManager.default.removeItem(at: staging) } }
        try prepare(staging)
        let operation = UInt32(replacing ? RENAME_SWAP : RENAME_EXCL)
        guard renamex_np(staging.path, destination.path, operation) == 0 else { throw CatalogError.disk }
        do {
            try activate()
        } catch {
            // Never remove the old package if even the rollback failed.
            if renamex_np(destination.path, staging.path, operation) != 0 {
                clean = false
                throw CatalogError.disk
            }
            throw error
        }
    }

    static func modules(in root: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "arohaplugin" }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink == false
    }

    static func read(_ folder: URL) -> (manifest: PluginManifest, receipt: CatalogReceipt)? {
        func readFile(_ name: String, limit: Int) -> Data? {
            let url = folder.appendingPathComponent(name)
            guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey]),
                  v.isRegularFile == true, v.isSymbolicLink == false, let size = v.fileSize, size <= limit else { return nil }
            return try? Data(contentsOf: url)
        }
        guard isDirectory(folder), isDirectory(folder.deletingLastPathComponent()),
              let json = readFile("manifest.json", limit: maxCatalogSize),
              var m = try? JSONDecoder().decode(PluginManifest.self, from: json), valid(m),
              folder.lastPathComponent == m.id + ".arohaplugin",
              let receipt = try? JSONDecoder().decode(CatalogReceipt.self, from: json),
              let script = readFile("main.js", limit: maxScriptSize), hash(script) == receipt.catalogSHA256 else { return nil }
        // Installed before `hosts` existed. Without this, updating the app would cut AniSkip off the network.
        if m.id == "aroha.aniskip", m.hosts == nil { m.hosts = ["api.aniskip.com"] }
        return (m, receipt)
    }
}
