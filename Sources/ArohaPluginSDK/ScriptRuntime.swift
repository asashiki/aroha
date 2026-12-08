import Foundation
@preconcurrency import JavaScriptCore
import Observation
import SwiftUI
import ArohaCore
import ArohaPlayer

// JavaScriptCore runtime of `.arohaplugin` script plugins. One `JSContext` per plugin, created in `activate` and
// dropped in `deactivate`, used only on the main actor. Script errors are logged (and kept in `lastError`), never
// thrown into the app.
//
// JS API (global `aroha`):
//   aroha.manifest                                  the plugin's manifest.json as an object
//   aroha.settings.get(key) / .set(key, value)      plugin settings (manifest `config` defaults apply)
//   aroha.toast(message)                            short message on the player OSD / app toast
//   aroha.log(...)  console.log(...)                to the app log, tagged with the plugin id
//   aroha.fetch(url, {method, headers, body})       → Promise<{status, text, headers}> (http / https only)
//   aroha.player.position / .duration / .paused / .speed / .title / .playing
//   aroha.player.seek(s) / .pause() / .play() / .setProperty(name, value) / .command([...])
//   aroha.onPlayback(fn)                            fn({type: "started", title, position, duration, item, ...})
//   aroha.menu.add({id, title, placement: "more" | "context" | "both"}, fn)
//   aroha.overlay.text(id, text | null)             a small text HUD over the video (null removes the line)
//   aroha.tracks.provide(fn)                        fn(info) → [{kind: "subtitle" | "audio", url, title, language,
//                                                   select}] or a Promise of it, asked on every load
//   setTimeout(fn, ms) / clearTimeout(id)

/// Lines a script plugin shows over the video (`aroha.overlay.text`).
@MainActor @Observable
final class ScriptOverlayModel {
    var lines: [(id: String, text: String)] = []

    func set(_ id: String, _ text: String?) {
        if let text, !text.isEmpty {
            if let i = lines.firstIndex(where: { $0.id == id }) { lines[i].text = text } else { lines.append((id, text)) }
        } else {
            lines.removeAll { $0.id == id }
        }
    }
}

struct ScriptOverlayView: View {
    let model: ScriptOverlayModel

    var body: some View {
        VStack {
            HStack {
                if !model.lines.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(model.lines, id: \.id) { line in
                            Text(line.text).font(.system(size: 12.5, weight: .medium)).lineLimit(2)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                Spacer()
            }
            Spacer()
        }
        .padding(.top, 56)
        .padding(.leading, 20)
        .allowsHitTesting(false)
    }
}

/// A script plugin instance.
@MainActor
final class ScriptPlugin: ArohaPlugin {
    let manifest: PluginManifest
    let folder: URL

    private(set) var jsContext: JSContext?
    private var context: PluginContext?
    private var playbackHandlers: [JSValue] = []
    private var menuHandlers: [String: JSValue] = [:]
    private(set) var trackProviders: [JSValue] = []
    private var timers: [Int: Task<Void, Never>] = [:]
    private var nextTimer = 1
    private var observing = false
    private var overlay: ScriptOverlayModel?
    /// The last uncaught script error (shown nowhere yet; for the self-check and debugging).
    private(set) var lastError: String?

    init(manifest: PluginManifest, folder: URL) { self.manifest = manifest; self.folder = folder }

    private var tag: String { "script.\(manifest.id)" }

    // MARK: Lifecycle

    func activate(_ context: PluginContext) async {
        self.context = context
        guard let js = JSContext() else { Log.error(tag, "JavaScriptCore unavailable"); return }
        js.name = manifest.id
        js.exceptionHandler = { [weak self] _, exception in
            let text = exception?.toString() ?? "unknown error"
            let line = exception?.objectForKeyedSubscript("line")?.toString() ?? "?"
            MainActor.assumeIsolated {
                guard let self else { return }
                self.lastError = "\(text) (line \(line))"
                Log.warn(self.tag, "script error: \(text) (line \(line))")
            }
        }
        jsContext = js
        installAPI(js)
        let main = folder.appendingPathComponent("main.js")
        guard let source = try? String(contentsOf: main, encoding: .utf8) else {
            Log.warn(tag, "missing main.js")
            lastError = "missing main.js"
            return
        }
        js.evaluateScript(source, withSourceURL: main)
        Log.info(tag, "script loaded")
    }

    func deactivate() {
        timers.values.forEach { $0.cancel() }
        timers = [:]
        playbackHandlers = []
        menuHandlers = [:]
        trackProviders = []
        overlay = nil
        observing = false
        jsContext?.exceptionHandler = nil
        jsContext = nil
        context = nil
    }

    // MARK: API

    private func installAPI(_ js: JSContext) {
        let native = JSValue(newObjectIn: js)!
        func def(_ name: String, _ block: Any) { native.setObject(block as AnyObject, forKeyedSubscript: name as NSString) }

        let toast: @convention(block) (JSValue) -> Void = { [weak self] v in
            MainActor.assumeIsolated { self?.context?.toast(v.toString() ?? "") }
        }
        def("toast", toast)

        let log: @convention(block) (JSValue) -> Void = { [weak self] v in
            MainActor.assumeIsolated { if let self { Log.info(self.tag, v.toString() ?? "") } }
        }
        def("log", log)

        let settingsGet: @convention(block) (JSValue) -> JSValue = { [weak self] key in
            MainActor.assumeIsolated {
                guard let self, let js = JSContext.current(), let key = key.toString() else { return JSValue(undefinedIn: JSContext.current()) }
                return self.settingValue(key, in: js)
            }
        }
        def("settingsGet", settingsGet)

        let settingsSet: @convention(block) (JSValue, JSValue) -> Void = { [weak self] key, value in
            MainActor.assumeIsolated {
                guard let self, let key = key.toString() else { return }
                let obj: Any? = value.isUndefined || value.isNull ? nil : value.toObject()
                if let obj, !PropertyListSerialization.propertyList(obj, isValidFor: .binary) {
                    self.lastError = "settings.set(\(key)): value can't be stored"
                    return
                }
                PluginSettings(pluginId: self.manifest.id).set(key, obj)
            }
        }
        def("settingsSet", settingsSet)

        let fetch: @convention(block) (JSValue, JSValue, JSValue, JSValue) -> Void = { [weak self] url, opts, resolve, reject in
            MainActor.assumeIsolated { self?.fetch(url, opts, resolve, reject) }
        }
        def("fetch", fetch)

        let playerGet: @convention(block) (JSValue) -> JSValue = { name in
            MainActor.assumeIsolated {
                let p = PlayerModel.shared
                let js = JSContext.current()
                switch name.toString() ?? "" {
                case "position": return JSValue(double: p.position, in: js)
                case "duration": return JSValue(double: p.duration, in: js)
                case "paused": return JSValue(bool: p.isPaused, in: js)
                case "speed": return JSValue(double: p.speed, in: js)
                case "playing": return JSValue(bool: p.isActive, in: js)
                case "title": return p.request.map { JSValue(object: $0.title, in: js) } ?? JSValue(nullIn: js)
                default: return JSValue(undefinedIn: js)
                }
            }
        }
        def("playerGet", playerGet)

        let playerCmd: @convention(block) (JSValue, JSValue) -> Void = { name, arg in
            MainActor.assumeIsolated {
                let p = PlayerModel.shared
                switch name.toString() ?? "" {
                case "seek": p.seek(to: arg.toDouble())
                case "pause": p.pause()
                case "play": p.play()
                case "setProperty":
                    if let a = arg.toArray(), a.count == 2 { p.setProperty("\(a[0])", "\(a[1])") }
                case "command":
                    if let a = arg.toArray() { p.command(a.map { "\($0)" }) }
                default: break
                }
            }
        }
        def("playerCmd", playerCmd)

        let onPlayback: @convention(block) (JSValue) -> Void = { [weak self] fn in
            MainActor.assumeIsolated { self?.addPlaybackHandler(fn) }
        }
        def("onPlayback", onPlayback)

        let menuAdd: @convention(block) (JSValue, JSValue) -> Void = { [weak self] item, fn in
            MainActor.assumeIsolated { self?.addMenu(item, fn) }
        }
        def("menuAdd", menuAdd)

        let overlayText: @convention(block) (JSValue, JSValue) -> Void = { [weak self] id, text in
            MainActor.assumeIsolated {
                guard let self, let id = id.toString() else { return }
                self.overlayModel().set(id, text.isNull || text.isUndefined ? nil : text.toString())
            }
        }
        def("overlayText", overlayText)

        let provideTracks: @convention(block) (JSValue) -> Void = { [weak self] fn in
            MainActor.assumeIsolated { self?.addTrackProvider(fn) }
        }
        def("provideTracks", provideTracks)

        let setTimeout: @convention(block) (JSValue, JSValue) -> Int = { [weak self] fn, ms in
            MainActor.assumeIsolated { self?.setTimer(fn, ms: ms.isUndefined ? 0 : ms.toDouble()) ?? 0 }
        }
        def("setTimeout", setTimeout)

        let clearTimeout: @convention(block) (JSValue) -> Void = { [weak self] id in
            MainActor.assumeIsolated { _ = self?.timers.removeValue(forKey: Int(id.toInt32()))?.cancel() }
        }
        def("clearTimeout", clearTimeout)

        let manifestObject: Any = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(manifest))) ?? [:]
        let prelude = """
        (function (native, manifest) {
          const aroha = {
            manifest: manifest,
            settings: { get: (k) => native.settingsGet(String(k)), set: (k, v) => native.settingsSet(String(k), v) },
            toast: (m) => native.toast(String(m)),
            log: (...a) => native.log(a.map((x) => typeof x === "object" ? JSON.stringify(x) : String(x)).join(" ")),
            fetch: (url, opts) => new Promise((resolve, reject) => native.fetch(String(url), opts || {}, resolve, reject)),
            player: {
              get position() { return native.playerGet("position"); },
              get duration() { return native.playerGet("duration"); },
              get paused() { return native.playerGet("paused"); },
              get speed() { return native.playerGet("speed"); },
              get playing() { return native.playerGet("playing"); },
              get title() { return native.playerGet("title"); },
              seek: (s) => native.playerCmd("seek", Number(s)),
              pause: () => native.playerCmd("pause"),
              play: () => native.playerCmd("play"),
              setProperty: (n, v) => native.playerCmd("setProperty", [String(n), String(v)]),
              command: (args) => native.playerCmd("command", (args || []).map(String)),
            },
            onPlayback: (fn) => native.onPlayback(fn),
            menu: { add: (item, fn) => native.menuAdd(item || {}, fn) },
            overlay: { text: (id, text) => native.overlayText(String(id), text == null ? null : String(text)) },
            tracks: { provide: (fn) => native.provideTracks(fn) },
          };
          Object.freeze(aroha.player);
          globalThis.aroha = aroha;
          globalThis.console = { log: aroha.log, info: aroha.log, warn: aroha.log, error: aroha.log };
          globalThis.setTimeout = (fn, ms) => native.setTimeout(fn, ms || 0);
          globalThis.clearTimeout = (id) => native.clearTimeout(id);
        })
        """
        js.evaluateScript(prelude)?.call(withArguments: [native, manifestObject])
    }

    private func settingValue(_ key: String, in js: JSContext) -> JSValue {
        if let v = UserDefaults.standard.object(forKey: "plugin.\(manifest.id).\(key)") { return JSValue(object: v, in: js) }
        guard let field = manifest.config.first(where: { $0.key == key }), let d = field.defaultValue else { return JSValue(undefinedIn: js) }
        switch field.type {
        case .toggle: return JSValue(bool: d == "true", in: js)
        case .number, .slider: return Double(d).map { JSValue(double: $0, in: js) } ?? JSValue(object: d, in: js)
        default: return JSValue(object: d, in: js)
        }
    }

    // MARK: Calling into JS

    /// Calls a JS function; errors land in the exception handler, never in the app.
    @discardableResult
    private func call(_ fn: JSValue, _ args: [Any]) -> JSValue? {
        guard jsContext != nil, !fn.isUndefined, !fn.isNull else { return nil }
        return fn.call(withArguments: args)
    }

    private func setTimer(_ fn: JSValue, ms: Double) -> Int {
        let id = nextTimer
        nextTimer += 1
        timers[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(max(0, ms))))
            guard let self, !Task.isCancelled, self.timers.removeValue(forKey: id) != nil else { return }
            self.call(fn, [])
        }
        return id
    }

    private func fetch(_ url: JSValue, _ opts: JSValue, _ resolve: JSValue, _ reject: JSValue) {
        guard let s = url.toString(), let u = URL(string: s), u.scheme == "http" || u.scheme == "https" else {
            call(reject, ["fetch: only http(s) URLs"])
            return
        }
        var r = URLRequest(url: u)
        r.timeoutInterval = 30
        r.setValue("Aroha-ScriptPlugin/\(manifest.id)", forHTTPHeaderField: "User-Agent")
        if let method = opts.forProperty("method"), method.isString { r.httpMethod = method.toString().uppercased() }
        if let headers = opts.forProperty("headers")?.toDictionary() {
            for (k, v) in headers { r.setValue("\(v)", forHTTPHeaderField: "\(k)") }
        }
        if let body = opts.forProperty("body"), !body.isUndefined, !body.isNull {
            r.httpBody = Data((body.isString ? body.toString() : body.toObject().flatMap { try? JSONSerialization.data(withJSONObject: $0) }
                .map { String(decoding: $0, as: UTF8.self) } ?? body.toString()).utf8)
        }
        let request = r
        Task { @MainActor [weak self] in
            do {
                let (data, resp) = try await URLSession.shared.data(for: request)
                guard let self, self.jsContext != nil else { return }
                let http = resp as? HTTPURLResponse
                var headers: [String: String] = [:]
                for (k, v) in http?.allHeaderFields ?? [:] { headers["\(k)".lowercased()] = "\(v)" }
                self.call(resolve, [["status": http?.statusCode ?? 0, "text": String(decoding: data, as: UTF8.self), "headers": headers]])
            } catch {
                guard let self, self.jsContext != nil else { return }
                self.call(reject, [error.localizedDescription])
            }
        }
    }

    // MARK: Playback events

    private func addPlaybackHandler(_ fn: JSValue) {
        playbackHandlers.append(fn)
        guard !observing, let context else { return }
        observing = true
        context.onPlayback { [weak self] event in self?.dispatch(event) }
    }

    /// Sends a player event to the script's `onPlayback` handlers (also used by the self-check).
    func dispatch(_ event: PlaybackEvent) {
        guard jsContext != nil, !playbackHandlers.isEmpty else { return }
        let object = Self.eventObject(event)
        for fn in playbackHandlers { call(fn, [object]) }
    }

    static func itemObject(_ request: PlaybackRequest) -> [String: Any] {
        var o: [String: Any] = ["title": request.title]
        if let s = request.subtitle { o["subtitle"] = s }
        if request.source == nil { o["file"] = request.url.isFileURL ? request.url.path : request.url.absoluteString }
        if let item = request.item {
            var i: [String: Any] = ["serverId": item.ref.serverId, "id": item.ref.itemId, "kind": item.kind.rawValue,
                                    "title": item.title, "providerIds": item.providerIds]
            if let v = item.seriesTitle { i["seriesTitle"] = v }
            if let v = item.parentIndex { i["season"] = v }
            if let v = item.index { i["episode"] = v }
            if let v = item.year { i["year"] = v }
            if let v = item.originalTitle { i["originalTitle"] = v }
            if let v = item.runtime { i["runtime"] = v }
            o["item"] = i
        }
        return o
    }

    static func eventObject(_ event: PlaybackEvent) -> [String: Any] {
        let p = PlayerModel.shared
        switch event {
        case .willLoad(let r):
            return itemObject(r).merging(["type": "willLoad", "position": r.startPosition]) { a, _ in a }
        case .started(let r, let v):
            return itemObject(r).merging([
                "type": "started", "position": p.position, "duration": p.duration,
                "width": v.width, "height": v.height, "fps": v.fps, "hdr": v.isHDR,
            ]) { a, _ in a }
        case .paused(let b): return ["type": "paused", "paused": b, "position": p.position]
        case .seeked(let s): return ["type": "seeked", "position": s]
        case .speedChanged(let s): return ["type": "speed", "speed": s]
        case .tick(let pos, let dur): return ["type": "tick", "position": pos, "duration": dur]
        case .nearlyFinished(let r): return itemObject(r).merging(["type": "nearlyFinished", "position": p.position]) { a, _ in a }
        case .ended(let r, let pos, let completed):
            return itemObject(r).merging(["type": "ended", "position": pos, "completed": completed]) { a, _ in a }
        }
    }

    // MARK: Menus, overlay, tracks

    private func addMenu(_ item: JSValue, _ fn: JSValue) {
        guard let context else { return }
        let localId = item.forProperty("id").flatMap { $0.isUndefined ? nil : $0.toString() } ?? "item\(menuHandlers.count + 1)"
        let title = item.forProperty("title").flatMap { $0.isUndefined ? nil : $0.toString() } ?? manifest.name
        let symbol = item.forProperty("symbol").flatMap { $0.isUndefined ? nil : $0.toString() }
        let placement: MenuPlacement
        switch item.forProperty("placement").flatMap({ $0.isUndefined ? nil : $0.toString() }) ?? "both" {
        case "more": placement = .moreMenu
        case "context": placement = .contextMenu
        default: placement = .both
        }
        let id = "\(manifest.id).\(localId)"
        guard menuHandlers[id] == nil else { return }
        menuHandlers[id] = fn
        context.add(PlayerMenuEntry(id: id, placement: placement) { [weak self] _ in
            PluginMenuItem(id: id, title: title, symbol: symbol, kind: .action { self?.runMenu(id) })
        })
    }

    /// Runs a menu item's handler (also used by the self-check).
    func runMenu(_ id: String) {
        guard let fn = menuHandlers[id] ?? menuHandlers["\(manifest.id).\(id)"] else { return }
        call(fn, [])
    }

    func overlayModel() -> ScriptOverlayModel {
        if let overlay { return overlay }
        let model = ScriptOverlayModel()
        overlay = model
        context?.add(PlayerOverlay(id: "\(manifest.id).overlay", layer: .hud) { _ in ScriptOverlayView(model: model) })
        return model
    }

    private func addTrackProvider(_ fn: JSValue) {
        trackProviders.append(fn)
        context?.provideTracks { [weak self] request in
            guard let self else { return [] }
            return await self.tracks(from: fn, request)
        }
    }

    /// Asks one provider; accepts an array or a Promise of one. Gives up after 15 s.
    func tracks(from fn: JSValue, _ request: PlaybackRequest) async -> [ExternalTrack] {
        guard jsContext != nil, let result = call(fn, [Self.itemObject(request)]), !result.isUndefined, !result.isNull else { return [] }
        let value: JSValue
        if result.hasProperty("then") {
            value = await withCheckedContinuation { (cont: CheckedContinuation<JSValue, Never>) in
                let box = ContinuationBox(cont)
                let ok: @convention(block) (JSValue) -> Void = { v in box.resume(v) }
                let fail: @convention(block) (JSValue) -> Void = { e in
                    MainActor.assumeIsolated { [weak self] in
                        if let self { Log.warn(self.tag, "track provider failed: \(e.toString() ?? "")") }
                    }
                    box.resume(JSValue(undefinedIn: e.context))
                }
                result.invokeMethod("then", withArguments: [ok, fail])
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(15))
                    box.resume(JSValue(undefinedIn: result.context))
                }
            }
        } else {
            value = result
        }
        return Self.tracks(value.toArray() ?? [])
    }

    static func tracks(_ list: [Any]) -> [ExternalTrack] {
        list.compactMap { any in
            guard let d = any as? [String: Any], let s = d["url"] as? String, let url = URL(string: s) else { return nil }
            let kind: ExternalTrack.Kind = (d["kind"] as? String) == "audio" ? .audio : .subtitle
            return ExternalTrack(kind: kind, url: url, title: d["title"] as? String ?? url.lastPathComponent,
                                 language: d["language"] as? String, select: d["select"] as? Bool ?? false)
        }
    }
}

/// Resumes a continuation once (a Promise may settle after the timeout, or the other way round).
private final class ContinuationBox: @unchecked Sendable {
    private var cont: CheckedContinuation<JSValue, Never>?
    private let lock = NSLock()
    init(_ c: CheckedContinuation<JSValue, Never>) { cont = c }
    func resume(_ v: JSValue) {
        lock.lock(); let c = cont; cont = nil; lock.unlock()
        c?.resume(returning: v)
    }
}

/// Loads a `.arohaplugin` folder, activates it, runs a playback event and its first menu item through it, and
/// reports what happened. Used by the runtime check (`Examples/script-check`); nothing in the app calls it.
public enum ScriptPluginSelfCheck {
    @MainActor
    public static func run(folder: URL) async -> [String] {
        var out: [String] = []
        let host = PluginHost.shared
        guard let manifest = ScriptPlugins.registerFolder(folder, host: host) else { return ["FAIL manifest"] }
        out.append("manifest: \(manifest.id) v\(manifest.version)")
        let plugin = ScriptPlugin(manifest: manifest, folder: folder)
        let ctx = PluginContext(pluginId: manifest.id)
        await plugin.activate(ctx)
        out.append("context: \(plugin.jsContext != nil ? "ok" : "FAIL")")
        let menus = host.playerMenu.filter { $0.pluginId == manifest.id }
        out.append("menu entries: \(menus.map(\.id))")
        if let entry = menus.first, let item = entry.make(PlayerModel.shared), case .action(let run) = item.kind {
            run()
            out.append("menu '\(item.title)' → toast: \(host.toast ?? "nil")")
        }
        var request = PlaybackRequest(url: URL(fileURLWithPath: "/tmp/test.mkv"), title: "测试视频 第1话")
        request.subtitle = "S1E1"
        host.toast = nil
        plugin.dispatch(.started(request, VideoInfo()))
        out.append("started event → toast: \(host.toast ?? "nil"), overlay: \(plugin.overlayModel().lines.map(\.text))")
        out.append("overlays registered: \(host.playerOverlays.filter { $0.pluginId == manifest.id }.count)")
        plugin.jsContext?.evaluateScript("""
            aroha.tracks.provide((i) => new Promise((ok) => setTimeout(() => ok([
              { kind: "subtitle", url: "https://example.com/" + encodeURIComponent(i.title) + ".ass", title: "示例字幕", language: "chi" }]), 50)))
            """)
        if let fn = plugin.trackProviders.first {
            let tracks = await plugin.tracks(from: fn, request)
            out.append("track provider (async Promise): \(tracks.map { "\($0.kind.rawValue) \($0.title) \($0.language ?? "-")" })")
        }
        // A deliberate script error must be caught, not crash.
        plugin.jsContext?.evaluateScript("aroha.nope.boom()")
        out.append("error caught: \(plugin.lastError ?? "none")")
        plugin.deactivate()
        ctx.tearDown()
        out.append("after deactivate: context \(plugin.jsContext == nil ? "released" : "LEAKED"), menu entries \(host.playerMenu.filter { $0.pluginId == manifest.id }.count)")
        return out
    }
}
