import Foundation
@preconcurrency import JavaScriptCore
import Observation
import os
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
//   aroha.markers.provide(fn)                       fn({item, duration, missing}) → [{kind, start, end}] in seconds
//   aroha.filters.add({id, title, note, shader})     register one MAIN-pass filter during startup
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
    private var fetchTasks: [UUID: Task<Void, Never>] = [:]
    private var fetchSession: URLSession?
    private var nextTimer = 1
    private var observing = false
    private var overlay: ScriptOverlayModel?
    private var filters: [VideoFilter] = []
    private var registeringFilters = false
    /// The last uncaught script error (shown nowhere yet; for the self-check and debugging).
    private(set) var lastError: String?

    nonisolated private static let maxFetchBytes = 10 * 1024 * 1024

    /// Strictly allowlisted safe mpv playback commands (blocks `run`, `subprocess`, `loadfile`, `screenshot-to-file`, etc.).
    private static let allowedCommands: Set<String> = [
        "seek", "cycle", "add", "show-text", "sub-add", "sub-reload",
    ]

    /// Strictly allowlisted safe mpv playback properties (blocks `log-file`, `script`, `screenshot-directory`, `vf`, `af`, etc.).
    private static let allowedProperties: Set<String> = [
        "pause", "speed", "volume", "mute",
        "sid", "secondary-sid", "aid", "vid",
        "sub-visibility", "sub-delay", "sub-scale", "sub-pos",
        "audio-delay",
        "ab-loop-a", "ab-loop-b", "loop-file",
        "brightness", "contrast", "saturation", "gamma", "hue",
        "video-aspect-override", "video-zoom", "video-rotate",
    ]

    init(manifest: PluginManifest, folder: URL) { self.manifest = manifest; self.folder = folder }

    private var tag: String { "script.\(manifest.id)" }

    // MARK: Lifecycle

    func activate(_ context: PluginContext) {
        self.context = context
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 60
        fetchSession = URLSession(configuration: cfg)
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
        registeringFilters = manifest.requires?.contains("video.filters") == true
        js.evaluateScript(source, withSourceURL: main)
        registeringFilters = false
        if lastError == nil, !filters.isEmpty {
            context.host.videoFilters.append(contentsOf: filters)
        }
        Log.info(tag, "script loaded")
    }

    func deactivate() {
        for filter in filters { try? FileManager.default.removeItem(at: filter.file) }
        filters = []
        timers.values.forEach { $0.cancel() }
        timers = [:]
        fetchTasks.values.forEach { $0.cancel() }
        fetchTasks = [:]
        fetchSession?.invalidateAndCancel()
        fetchSession = nil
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

        let playerCmd: @convention(block) (JSValue, JSValue) -> Void = { [weak self] name, arg in
            MainActor.assumeIsolated {
                guard let self, self.jsContext != nil else { return }
                let p = PlayerModel.shared
                switch name.toString() ?? "" {
                case "seek":
                    let s = arg.toDouble()
                    if s.isFinite { p.seek(to: s) }
                case "pause": p.pause()
                case "play": p.play()
                case "setProperty":
                    if let a = arg.toArray(), a.count == 2 {
                        let prop = "\(a[0])"
                        guard Self.allowedProperties.contains(prop.lowercased()) else {
                            self.lastError = "blocked mpv property: \(prop)"
                            Log.warn(self.tag, "blocked mpv setProperty: \(prop)")
                            return
                        }
                        p.setProperty(prop, "\(a[1])")
                    }
                case "command":
                    if let a = arg.toArray() {
                        let args = a.map { "\($0)" }
                        guard self.isAllowedCommand(args) else {
                            let head = args.first ?? ""
                            self.lastError = "blocked mpv command: \(head)"
                            Log.warn(self.tag, "blocked mpv command: \(head)")
                            return
                        }
                        p.command(args)
                    }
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

        let provideMarkers: @convention(block) (JSValue) -> Void = { [weak self] fn in
            MainActor.assumeIsolated {
                self?.context?.provideMarkers { [weak self] request, duration, missing in
                    guard let self else { return [] }
                    return await self.markers(from: fn, request, duration: duration, missing: missing)
                }
            }
        }
        def("provideMarkers", provideMarkers)

        let filterAdd: @convention(block) (JSValue) -> Void = { [weak self] item in
            MainActor.assumeIsolated { self?.addFilter(item) }
        }
        def("filterAdd", filterAdd)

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
        (function (native, manifest, version, capabilities) {
          const aroha = {
            manifest: manifest,
            apiVersion: version,
            capabilities: Object.freeze(capabilities),
            settings: { get: (k) => native.settingsGet(String(k)), set: (k, v) => native.settingsSet(String(k), v) },
            toast: (m) => native.toast(String(m)),
            log: (...a) => native.log(a.map((x) => {
              if (typeof x === "object" && x !== null) {
                try { return JSON.stringify(x); } catch (_) { return String(x); }
              }
              return String(x);
            }).join(" ")),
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
            markers: { provide: (fn) => { if (typeof fn === "function") native.provideMarkers(fn); } },
            filters: { add: (item) => native.filterAdd(item) },
          };
          Object.freeze(aroha.player);
          globalThis.aroha = aroha;
          globalThis.console = { log: aroha.log, info: aroha.log, warn: aroha.log, error: aroha.log };
          globalThis.setTimeout = (fn, ms) => native.setTimeout(fn, ms || 0);
          globalThis.clearTimeout = (id) => native.clearTimeout(id);
        })
        """
        js.evaluateScript(prelude)?.call(withArguments: [native, manifestObject, ScriptPlugins.apiVersion, ScriptPlugins.capabilities])
    }

    private func addFilter(_ item: JSValue) {
        guard registeringFilters, filters.count < 12, item.isObject,
              let key = item.forProperty("id")?.toObject() as? String,
              let title = item.forProperty("title")?.toObject() as? String,
              let shader = item.forProperty("shader")?.toObject() as? String,
              !filters.contains(where: { $0.id == manifest.id + "/" + key }) else {
            lastError = "Invalid or duplicate filter registration"
            return
        }
        do {
            let note = item.forProperty("note")?.toObject() as? String ?? ""
            filters.append(try VideoFilter(pluginId: manifest.id, key: key, title: title, note: note, shader: shader))
        } catch {
            lastError = "Cannot register filter \(key): \(error.localizedDescription)"
        }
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

    private func isAllowedCommand(_ args: [String]) -> Bool {
        guard let rawCmd = args.first else { return false }
        let cmd = rawCmd.lowercased()
        guard Self.allowedCommands.contains(cmd) else { return false }
        switch cmd {
        case "seek":
            guard args.count >= 2, let sec = Double(args[1]), sec.isFinite else { return false }
            return true
        case "cycle", "add":
            guard args.count >= 2 else { return false }
            return Self.allowedProperties.contains(args[1].lowercased())
        case "show-text":
            return args.count >= 2
        case "sub-add":
            guard args.count >= 2,
                  let u = URL(string: args[1]),
                  let scheme = u.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { return false }
            return true
        case "sub-reload":
            return args.count == 1 || (args.count == 2 && Int(args[1]) != nil)
        default:
            return false
        }
    }

    private func setTimer(_ fn: JSValue, ms: Double) -> Int {
        let id = nextTimer
        nextTimer += 1
        let safeMs: Int
        if ms.isFinite {
            safeMs = Int(min(max(0, ms), 86_400_000))
        } else {
            safeMs = 0
        }
        timers[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(safeMs))
            guard let self, !Task.isCancelled, self.timers.removeValue(forKey: id) != nil else { return }
            self.call(fn, [])
        }
        return id
    }

    private func fetch(_ url: JSValue, _ opts: JSValue, _ resolve: JSValue, _ reject: JSValue) {
        guard let s = url.toString(),
              let u = URL(string: s),
              let scheme = u.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            call(reject, ["fetch: only http(s) URLs"])
            return
        }
        guard let session = fetchSession else {
            call(reject, ["fetch: plugin inactive"])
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
        let token = UUID()
        let task = Task { @MainActor [weak self] in
            defer { self?.fetchTasks.removeValue(forKey: token) }
            do {
                let (data, resp) = try await Self.performFetch(request, session: session)
                guard let self, !Task.isCancelled, self.jsContext != nil else { return }
                let http = resp as? HTTPURLResponse
                var headers: [String: String] = [:]
                for (k, v) in http?.allHeaderFields ?? [:] { headers["\(k)".lowercased()] = "\(v)" }
                self.call(resolve, [["status": http?.statusCode ?? 0, "text": String(decoding: data, as: UTF8.self), "headers": headers]])
            } catch is CancellationError {
                return
            } catch {
                guard let self, !Task.isCancelled, self.jsContext != nil else { return }
                self.call(reject, [error.localizedDescription])
            }
        }
        fetchTasks[token] = task
    }

    nonisolated private static func performFetch(_ request: URLRequest, session: URLSession) async throws -> (Data, URLResponse) {
        final class Collector: NSObject, URLSessionDataDelegate, @unchecked Sendable {
            let maxBytes: Int
            let state = OSAllocatedUnfairLock<(
                task: URLSessionDataTask?,
                response: URLResponse?,
                data: Data,
                continuation: CheckedContinuation<(Data, URLResponse), Error>?,
                cancelled: Bool
            )>(initialState: (nil, nil, Data(), nil, false))

            init(maxBytes: Int) { self.maxBytes = maxBytes }

            func finish(_ result: Result<(Data, URLResponse), Error>) {
                let cont = state.withLock { st -> CheckedContinuation<(Data, URLResponse), Error>? in
                    let c = st.continuation
                    st.continuation = nil
                    st.task = nil
                    return c
                }
                cont?.resume(with: result)
            }

            func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
                if response.expectedContentLength > Int64(maxBytes) {
                    finish(.failure(MediaServerError.network("fetch response exceeds 10 MB limit")))
                    completionHandler(.cancel)
                    return
                }
                state.withLock { st in
                    st.response = response
                    if response.expectedContentLength > 0 {
                        st.data.reserveCapacity(min(Int(response.expectedContentLength), maxBytes))
                    }
                }
                completionHandler(.allow)
            }

            func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
                let exceeded = state.withLock { st -> Bool in
                    if st.data.count + chunk.count > maxBytes { return true }
                    st.data.append(chunk)
                    return false
                }
                if exceeded {
                    finish(.failure(MediaServerError.network("fetch response exceeds 10 MB limit")))
                    dataTask.cancel()
                }
            }

            func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
                if let error {
                    if (error as? URLError)?.code == .cancelled {
                        finish(.failure(CancellationError()))
                    } else {
                        finish(.failure(error))
                    }
                    return
                }
                let result = state.withLock { st -> (Data, URLResponse)? in
                    guard let resp = st.response else { return nil }
                    return (st.data, resp)
                }
                if let result {
                    finish(.success(result))
                } else {
                    finish(.failure(MediaServerError.network("fetch completed without response")))
                }
            }
        }

        let collector = Collector(maxBytes: maxFetchBytes)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(Data, URLResponse), Error>) in
                let task = session.dataTask(with: request)
                task.delegate = collector
                let alreadyCancelled = collector.state.withLock { st -> Bool in
                    if st.cancelled { return true }
                    st.task = task
                    st.continuation = cont
                    return false
                }
                if alreadyCancelled {
                    task.cancel()
                    cont.resume(throwing: CancellationError())
                } else {
                    task.resume()
                }
            }
        } onCancel: {
            let task = collector.state.withLock { st -> URLSessionDataTask? in
                st.cancelled = true
                return st.task
            }
            task?.cancel()
            collector.finish(.failure(CancellationError()))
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
        Self.tracks(await invokeProvider(fn, info: Self.itemObject(request), timeout: 15))
    }

    /// Resolve season-specific provider IDs without giving scripts a server URL, headers or a local path.
    func markers(from fn: JSValue, _ request: PlaybackRequest, duration: Double, missing: Set<Marker.Kind>) async -> [Marker] {
        guard let item = request.item, item.kind == .episode, duration.isFinite, duration > 0,
              !missing.isEmpty, !Task.isCancelled else { return [] }
        var metadata: [String: Any] = ["kind": item.kind.rawValue, "providerIds": item.providerIds]
        metadata["episode"] = item.index
        metadata["season"] = item.parentIndex
        metadata["seriesTitle"] = item.seriesTitle
        if let id = item.seasonId, let client = context?.servers.client(item.ref.serverId),
           let season = try? await client.item(id), season.kind == .season,
           season.index == item.parentIndex {
            metadata["seasonProviderIds"] = season.providerIds
        }
        let info: [String: Any] = ["item": metadata, "duration": duration, "missing": missing.map(\.rawValue).sorted()]
        let values = await invokeProvider(fn, info: info, timeout: 6)
        return values.prefix(16).compactMap { raw -> Marker? in
            guard let entry = raw as? [String: Any], let name = entry["kind"] as? String,
                  let kind = Marker.Kind(rawValue: name), missing.contains(kind),
                  let start = entry["start"] as? NSNumber, let end = entry["end"] as? NSNumber,
                  CFGetTypeID(start) != CFBooleanGetTypeID(), CFGetTypeID(end) != CFBooleanGetTypeID(),
                  start.doubleValue >= 0, start.doubleValue < end.doubleValue, end.doubleValue <= duration else { return nil }
            return Marker(kind: kind, start: start.doubleValue, end: end.doubleValue)
        }
    }

    private func invokeProvider(_ fn: JSValue, info: [String: Any], timeout: Int) async -> [Any] {
        guard !Task.isCancelled, jsContext != nil, let result = call(fn, [info]), !result.isUndefined, !result.isNull else { return [] }
        let value: JSValue?
        if result.hasProperty("then") {
            let cancelState = OSAllocatedUnfairLock<(box: ContinuationBox?, cancelled: Bool)>(initialState: (nil, false))
            var timeoutTask: Task<Void, Never>?
            value = await withTaskCancellationHandler {
                await withCheckedContinuation { (cont: CheckedContinuation<JSValue?, Never>) in
                    let box = ContinuationBox(cont)
                    let alreadyCancelled = cancelState.withLock { st -> Bool in
                        if st.cancelled { return true }
                        st.box = box
                        return false
                    }
                    if alreadyCancelled {
                        box.resume(nil)
                        return
                    }
                    let ok: @convention(block) (JSValue) -> Void = { v in box.resume(v) }
                    let fail: @convention(block) (JSValue) -> Void = { _ in
                        MainActor.assumeIsolated { [weak self] in
                            if let self { Log.warn(self.tag, "script provider failed") }
                        }
                        box.resume(nil)
                    }
                    result.invokeMethod("then", withArguments: [ok, fail])
                    timeoutTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(timeout))
                        box.resume(nil)
                    }
                }
            } onCancel: {
                let box = cancelState.withLock { st -> ContinuationBox? in
                    st.cancelled = true
                    return st.box
                }
                box?.resume(nil)
            }
            timeoutTask?.cancel()
        } else {
            value = result
        }
        guard jsContext != nil, !Task.isCancelled, let value, value.isArray else { return [] }
        return value.toArray() ?? []
    }

    static func tracks(_ list: [Any]) -> [ExternalTrack] {
        list.compactMap { any in
            guard let d = any as? [String: Any],
                  let s = d["url"] as? String,
                  let url = URL(string: s),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { return nil }
            let kind: ExternalTrack.Kind = (d["kind"] as? String) == "audio" ? .audio : .subtitle
            return ExternalTrack(kind: kind, url: url, title: d["title"] as? String ?? url.lastPathComponent,
                                 language: d["language"] as? String, select: d["select"] as? Bool ?? false)
        }
    }
}

/// Resumes a continuation once (a Promise may settle after the timeout, or the other way round).
private final class ContinuationBox: @unchecked Sendable {
    private var cont: CheckedContinuation<JSValue?, Never>?
    private let lock = NSLock()
    init(_ c: CheckedContinuation<JSValue?, Never>) { cont = c }
    func resume(_ v: sending JSValue?) {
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
        plugin.activate(ctx)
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
