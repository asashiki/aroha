import Foundation
import ImageIO
import os
import UniformTypeIdentifiers
import ArohaCore
@testable import ArohaPluginSDK

// Shared by the page checks: made-up sites, pictures, and a host that runs one script.

/// Answers for made-up sites, given to the plugin through `protocols:`. Unknown addresses answer 404.
final class StubSite: URLProtocol {
    private struct State {
        var answers: [String: (status: Int, body: Data, type: String)] = [:]
        var asked: [String: Int] = [:]
    }
    private static let state = OSAllocatedUnfairLock(initialState: State())

    static func answer(_ url: String, status: Int = 200, _ body: Data, type: String = "application/json") {
        state.withLock { $0.answers[url] = (status, body, type) }
    }
    static func requests(_ url: String) -> Int { state.withLock { $0.asked[url] ?? 0 } }
    static func reset() { state.withLock { $0 = State() } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let found = Self.state.withLock { state in
            state.asked[url.absoluteString, default: 0] += 1
            return state.answers[url.absoluteString]
        }
        let response = HTTPURLResponse(url: url, statusCode: found?.status ?? 404, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": found?.type ?? "text/plain"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: found?.body ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// A plain PNG.
func picture(_ width: Int, _ height: Int) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}

/// Writes a `.arohaplugin` into a folder of its own.
func writeModule(_ script: String, id: String, _ manifest: [String: Any] = [:]) throws -> (manifest: PluginManifest, folder: URL) {
    let folder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("rig-\(UUID().uuidString)/\(id).arohaplugin", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let base: [String: Any] = ["id": id, "name": "检查页面", "summary": "", "symbol": "star", "tint": "#112233", "version": "1.0",
                               "kind": "script", "enabledByDefault": true, "config": [Any](), "category": "工具",
                               "requires": ["pages", "settings", "fetch"]]
    let data = try JSONSerialization.data(withJSONObject: base.merging(manifest) { $1 })
    try data.write(to: folder.appendingPathComponent("manifest.json"))
    try Data(script.utf8).write(to: folder.appendingPathComponent("main.js"))
    return (try JSONDecoder().decode(PluginManifest.self, from: data), folder)
}

/// One `PluginHost` whose scripts reach only `StubSite` and whose browser is a list.
@MainActor final class PageRig {
    let host: PluginHost
    private(set) var opened: [URL] = []
    private let resolver = HostResolver(addresses: { _ in [[1, 1, 1, 1]] }, proxied: { _ in false })

    /// `service`: the program its modules share.
    init(service: @escaping @MainActor () -> AniRssService = { .shared }) {
        final class Browser { var open: (URL) -> Void = { _ in } }
        let browser = Browser()
        host = PluginHost(startMarker: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("starting-\(UUID().uuidString)"),
                          resolver: resolver, protocols: [StubSite.self], openURL: { browser.open($0) }, service: service,
                          allowsLocalServices: true)
        browser.open = { [weak self] in self?.opened.append($0) }
    }

    /// Writes a `.arohaplugin` and activates it on `host`. The host does not track the instance: switch it off with
    /// `plugin.deactivate()`. A script error is left in `plugin.lastError`.
    func start(_ script: String, id: String, _ manifest: [String: Any] = [:]) throws -> ScriptPlugin {
        let module = try writeModule(script, id: id, manifest)
        let plugin = ScriptPlugin(manifest: module.manifest, folder: module.folder, resolver: resolver, protocols: [StubSite.self],
                                  usesService: host.allowsService(module.manifest, nil))
        plugin.activate(PluginContext(pluginId: id, host: host))
        return plugin
    }
}

/// Polls, and returns as soon as `done` is true.
@MainActor func settle(_ seconds: Double = 2, until done: () -> Bool) async {
    let end = ContinuousClock.now + .seconds(seconds)
    while !done(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(10)) }
}
