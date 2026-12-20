import CryptoKit
import Darwin
import Foundation
import JavaScriptCore

/// The store is a fixed-origin, two-file format. Never follow redirects or unpack archives.
enum CatalogFiles {
    static let site = URL(string: "https://aroha.win/")!
    static let feed = site.appendingPathComponent("modules/catalog-v2.json")
    static let maxCatalogSize = 512 * 1024
    static let maxScriptSize = 1024 * 1024

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func download(_ url: URL, limit: Int) async throws -> Data {
        guard url == feed || matches(url.absoluteString, #"https://aroha\.win/modules/[a-z0-9][a-z0-9_-]{0,94}\.arohaplugin/main\.js"#) else {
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
        guard response.url == url, (response as? HTTPURLResponse)?.statusCode == 200 else { throw CatalogError.source }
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
            guard ids.insert(plugin.id).inserted, isPath(plugin.path), valid(plugin.manifest),
                  matches(plugin.sha256, #"[a-f0-9]{64}"#) else { throw CatalogError.invalid }
        }
        return catalog.plugins
    }

    static func version(_ value: String) -> [Int] {
        var parts = value.split(separator: ".").compactMap { Int($0) }
        while parts.last == 0 { parts.removeLast() }
        return parts
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: "\\A" + pattern + "\\z", options: .regularExpression) != nil
    }

    static func isPath(_ path: String) -> Bool {
        matches(path, #"modules/[a-z0-9][a-z0-9_-]{0,94}\.arohaplugin"#)
    }

    static func valid(_ m: PluginManifest) -> Bool {
        guard m.kind == .script, m.id.count <= 96, matches(m.id, #"[a-z][a-z0-9_-]*(?:\.[a-z0-9_-]+)+"#),
              matches(m.version, #"[0-9]{1,8}(?:\.[0-9]{1,8}){0,3}"#),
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
            guard read(destination) == old else { throw CatalogError.conflict }
        }
        let encoded = try JSONEncoder().encode(plugin.manifest)
        guard var manifest = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else { throw CatalogError.invalid }
        manifest["catalogSHA256"] = plugin.sha256
        let json = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
        try exchange(into: destination, replacing: old != nil, prepare: { staging in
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

    private struct Receipt: Decodable { let catalogSHA256: String }

    private static func isDirectory(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink == false
    }

    static func read(_ folder: URL) -> PluginManifest? {
        func readFile(_ name: String, limit: Int) -> Data? {
            let url = folder.appendingPathComponent(name)
            guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey]),
                  v.isRegularFile == true, v.isSymbolicLink == false, let size = v.fileSize, size <= limit else { return nil }
            return try? Data(contentsOf: url)
        }
        guard isDirectory(folder), isDirectory(folder.deletingLastPathComponent()),
              let json = readFile("manifest.json", limit: maxCatalogSize),
              let m = try? JSONDecoder().decode(PluginManifest.self, from: json), valid(m),
              folder.lastPathComponent == m.id + ".arohaplugin",
              let receipt = try? JSONDecoder().decode(Receipt.self, from: json),
              let script = readFile("main.js", limit: maxScriptSize), hash(script) == receipt.catalogSHA256 else { return nil }
        return m
    }
}
