import Foundation
@preconcurrency import JavaScriptCore
import Observation
import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPlayer

// JavaScriptCore runtime of `.arohaplugin` script plugins. One `JSContext` per plugin, created in `activate` and
// dropped in `deactivate`, used only on the main actor. Script errors are logged (and kept in `lastError`), never
// thrown into the app.
//
// JS API (global `aroha`):
//   aroha.manifest                                  the plugin's manifest.json as an object
//   aroha.settings.get(key) / .set(key, value)      plugin settings (manifest `config` defaults apply); an address in
//                                                   `hosts` is typed by the user and read-only here
//   aroha.toast(message)                            short message on the player OSD / app toast
//   aroha.log(...)  console.log(...)                to the app log, tagged with the plugin id
//   aroha.fetch(url, {method, headers, body})       → Promise<{status, text, headers}>, only to the manifest's `hosts`
//   aroha.player.position / .duration / .paused / .speed / .title / .playing / .film
//   aroha.player.seek(s) / .pause() / .play() / .setProperty(name, value) / .command([...])
//   aroha.onPlayback(fn)                            fn({type: "started", title, position, duration, item, ...})
//   aroha.menu.add({id, title, placement: "more" | "context" | "both"}, fn)
//   aroha.overlay.text(id, text | null)             a small text HUD over the video (null removes the line)
//   aroha.tracks.provide(fn)                        fn(info) → [{url, title, language, select}] or a Promise of it, asked
//                                                   on every load; text subtitles from `hosts`, downloaded by the app
//   aroha.markers.provide(fn)                       fn({item, duration, missing}) → [{kind, start, end}] in seconds
//   aroha.filters.add({id, title, note, shader})     register one MAIN-pass filter during startup
//   aroha.pages.add({id, title, symbol}, fn)        a page in the sidebar, during startup, at most 3; fn(page) runs when
//                                                   it opens, on ⌘R, with `access` when records change and with `service`
//                                                   when that has news
//     page.show(() => parts) / .redraw() / .width / .isOpen / .scrollTo(id)      parts: `PagePart` in ArohaDesign
//   aroha.library.following()                       → Promise<[{subject, title}]>, `access`: library
//   aroha.library.watched([subject])                → Promise<{subject: [episode]}>, `access`: history
//   aroha.history.summary({from, to})               → Promise<{minutes, episodes, days, …}>, `access`: history
//   aroha.service.status() / .call(name, {query, body, timeout}) / .files()      the program in the manifest's `service`
//   aroha.service.install() / .connect() / .restart() / .openFolder() / .play({path, subject, title, season, episode})
//   aroha.ai.status() / .chat({messages, json, …}) / .translate({texts, to, sample}) / .transcribe({from, length, language, prompt}) / .cancel()
//                                                   the AI service in the settings, for official modules with `ai`
//   aroha.subtitles.list() / .read(id) / .add({id, title, language, select, cues}) / .remove(id) / .onChange(fn)
//   aroha.subtitles.panel({title}, fn)              a tab in the player's subtitle panel, during startup; fn(page) as above
//   aroha.danmaku.texts() / .replace({old: new} | null) / .onChange(fn)
//   aroha.cache.get(key) / .set(key, value) / .remove(key)      → Promise; kept until the module is uninstalled
//   aroha.actions.add({name, summary, phrases, parameters, certainty}, fn)      an entry in `PlayerActions`, during startup;
//                                                   fn(arguments) → its result or a Promise of it
//   aroha.actions.run(name, arguments)              → Promise; one of the player's own actions
//   aroha.skins.add({id, name, light, dark, panel, roundness, image, imageOpacity})      a skin to choose, during startup
//   aroha.buttons.add({id, title, symbol, panel}, fn) / .light(id, on)      a button of the player: fn() on a click, or with
//                                                   `panel` fn(page) for the small panel it opens
//   aroha.home.add({id, title, layout}, fn)         a shelf on the home page; fn(page)
//   aroha.detail.add({id, title}, fn)               a section on the page of a work; fn(page, {work})
//   aroha.open({subject, url}) / aroha.share(card)  like `service.play`: once per click on the page, within 1 s; the
//                                                   script learns nothing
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
                            Text(line.text).font(.system(size: FontSize.control, weight: .medium)).lineLimit(2)
                        }
                    }
                    .foregroundStyle(Theme.Panel.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Theme.Panel.shade.opacity(0.55), in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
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
    private let resolver: HostResolver
    /// Answer instead of the network in a check.
    private let protocols: [AnyClass]

    private(set) var jsContext: JSContext?
    private(set) var context: PluginContext?
    private var playbackHandlers: [JSValue] = []
    private var menuHandlers: [String: JSValue] = [:]
    private(set) var trackProviders: [JSValue] = []
    private var timers: [Int: Task<Void, Never>] = [:]
    private var fetchTasks: [UUID: Task<Void, Never>] = [:]
    /// When the latest of them ended.
    var lastRequestEnd: ContinuousClock.Instant?
    /// Requests are unanswered, or one only just was: a queue goes from one call to the next, and replacing the script
    /// would drop the rest of it.
    var hasRecentRequests: Bool { !fetchTasks.isEmpty || lastRequestEnd.map { $0.duration(to: .now) < .seconds(10) } == true }
    private var fetchSession: URLSession?
    /// For what the host draws. The script never sees it, so a cache shared by all modules tells it nothing.
    private var pictureSession: URLSession?
    /// Downloaded subtitles; mpv may still reload them.
    private(set) var subtitleFiles: [URL] = []
    private var nextTimer = 1
    private var observing = false
    private var overlay: ScriptOverlayModel?
    private var filters: [VideoFilter] = []
    private(set) var pages: [ScriptPage] = []
    /// Its tab in the subtitle popover.
    var panel: ScriptPage?
    private(set) lazy var subtitles = ScriptSubtitles(module: manifest.id)
    var danmakuHandlers: [JSValue] = []
    var replacesDanmaku = false
    /// Whoever waits for one of its actions.
    var actionReplies: [UUID: AsyncStream<ActionReply>.Continuation] = [:]
    /// Its pages in places of the app's own, see `ScriptPlaces`.
    var embedded: [ScriptPage] = []
    var buttonStates: [String: ScriptButtonState] = [:]
    private(set) var isStarting = false
    /// The last click on a page that hasn't been used by `aroha.open` or `aroha.share`, and the page.
    var lastClick: ContinuousClock.Instant?
    private var clickedPage: String?
    var opening: Task<Void, Never>?
    /// `PluginHost.allowsService`, as it was when this instance was made.
    let usesService: Bool
    private var isUsingService = false
    /// `PluginHost.allowsAI`, likewise.
    private let usesAI: Bool
    private(set) var ai: ScriptAI?
    /// Where the works of the last summaries are.
    private var workPlaces: [String: [WorkPlace]] = [:]
    private(set) lazy var artwork = ScriptArtwork(site: { [weak self] in await self?.picture($0) },
                                                  places: { [weak self] in self?.places(of: $0) ?? [] })
    /// The last uncaught script error (shown nowhere yet; for the self-check and debugging).
    private(set) var lastError: String?
    private var readingError = false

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

    init(manifest: PluginManifest, folder: URL, resolver: HostResolver = .system, protocols: [AnyClass] = [], usesService: Bool = false,
         usesAI: Bool = false) {
        self.manifest = manifest; self.folder = folder; self.resolver = resolver; self.protocols = protocols
        self.usesService = usesService; self.usesAI = usesAI
    }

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
        cfg.protocolClasses = protocols + (cfg.protocolClasses ?? [])
        fetchSession = URLSession(configuration: cfg)
        cfg.urlCache = ArtworkPipeline.modulePictures
        pictureSession = URLSession(configuration: cfg)
        guard let js = JSContext() else { Log.error(tag, "JavaScriptCore unavailable"); return }
        js.name = manifest.id
        js.exceptionHandler = { [weak self] _, exception in
            MainActor.assumeIsolated {
                // Reading the error can run the script's own `toString` and getters. If those throw, don't start over.
                guard let self, !self.readingError else { return }
                self.readingError = true
                defer { self.readingError = false }
                let text = (exception?.toString() ?? "unknown error").prefix(500)
                let line = (exception?.objectForKeyedSubscript("line")?.toString() ?? "?").prefix(20)
                self.lastError = "\(text) (line \(line))"
                Log.warn(self.tag, "script error: \(text) (line \(line))")
            }
        }
        jsContext = js
        if usesAI { ai = ScriptAI(context.host.ai, uses: manifest.ai ?? []) }
        installAPI(js)
        let main = folder.appendingPathComponent("main.js")
        guard let source = try? String(contentsOf: main, encoding: .utf8) else {
            Log.warn(tag, "missing main.js")
            lastError = "missing main.js"
            return
        }
        isStarting = true
        js.evaluateScript(source, withSourceURL: main)
        isStarting = false
        if lastError == nil, !filters.isEmpty {
            context.host.videoFilters.append(contentsOf: filters)
        }
        if usesService {
            isUsingService = true
            context.host.useService(manifest.id, true)
            watchService(context.host.service)
        }
        Log.info(tag, "script loaded")
    }

    func deactivate() {
        if isUsingService {
            isUsingService = false
            context?.host.useService(manifest.id, false)
        }
        ai?.close()
        ai = nil
        pages.forEach { $0.close() }
        pages = []
        panel?.close()
        panel = nil
        subtitles.close()
        closeDanmaku()
        actionReplies.values.forEach { $0.finish() }
        actionReplies = [:]
        embedded.forEach { $0.close() }
        embedded = []
        buttonStates = [:]
        artwork.close()
        opening?.cancel()
        lastClick = nil
        workPlaces = [:]
        for filter in filters { try? FileManager.default.removeItem(at: filter.file) }
        filters = []
        for file in subtitleFiles { try? FileManager.default.removeItem(at: file) }
        subtitleFiles = []
        timers.values.forEach { $0.cancel() }
        timers = [:]
        fetchTasks.values.forEach { $0.cancel() }
        fetchTasks = [:]
        fetchSession?.invalidateAndCancel()
        fetchSession = nil
        pictureSession?.invalidateAndCancel()
        pictureSession = nil
        playbackHandlers = []
        menuHandlers = [:]
        trackProviders = []
        overlay = nil
        observing = false
        // Whatever still holds one of the script's values keeps the context. Without a handler its next error crashes the app.
        jsContext?.exceptionHandler = { _, _ in }
        jsContext = nil
        context = nil
    }

    // MARK: API

    /// Only strings, numbers and functions cross into the app; the prelude turns everything else into JSON. Converting a
    /// script's object here would run its getters, and a cyclic or very deep one would end the process.
    static func text(_ value: JSValue?) -> String? { value?.isString == true ? value?.toString() : nil }
    static func number(_ value: JSValue?) -> Double? { value?.isNumber == true ? value?.toDouble() : nil }
    static func json(_ text: String?) -> Any? {
        text.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8), options: .fragmentsAllowed) }
    }

    private func installAPI(_ js: JSContext) {
        let native = JSValue(newObjectIn: js)!
        func def(_ name: String, _ block: Any) { native.setObject(block as AnyObject, forKeyedSubscript: name as NSString) }

        let toast: @convention(block) (JSValue) -> Void = { [weak self] v in
            MainActor.assumeIsolated { if let text = Self.text(v) { self?.context?.toast(String(text.prefix(500))) } }
        }
        def("toast", toast)

        let log: @convention(block) (JSValue) -> Void = { [weak self] v in
            MainActor.assumeIsolated { if let self, let text = Self.text(v) { Log.info(self.tag, String(text.prefix(4000))) } }
        }
        def("log", log)

        let settingsGet: @convention(block) (JSValue) -> JSValue = { [weak self] key in
            MainActor.assumeIsolated {
                guard let self, let js = JSContext.current(), let key = Self.text(key) else { return JSValue(undefinedIn: JSContext.current()) }
                return self.settingValue(key, in: js)
            }
        }
        def("settingsGet", settingsGet)

        let settingsSet: @convention(block) (JSValue, JSValue) -> Void = { [weak self] key, value in
            MainActor.assumeIsolated { if let self, self.jsContext != nil, let key = Self.text(key) { self.storeSetting(key, value) } }
        }
        def("settingsSet", settingsSet)

        let fetch: @convention(block) (JSValue, JSValue, JSValue, JSValue, JSValue, JSValue) -> Void = { [weak self] url, method, headers, body, resolve, reject in
            MainActor.assumeIsolated {
                self?.fetch(Self.text(url) ?? "", method: Self.text(method) ?? "", headers: Self.json(Self.text(headers)) as? [[String]] ?? [],
                            body: Self.text(body), resolve, reject)
            }
        }
        def("fetch", fetch)

        let playerGet: @convention(block) (JSValue) -> JSValue = { name in
            MainActor.assumeIsolated {
                let p = PlayerModel.shared
                let js = JSContext.current()
                switch Self.text(name) {
                case "position": return JSValue(double: p.position, in: js)
                case "duration": return JSValue(double: p.duration, in: js)
                case "paused": return JSValue(bool: p.isPaused, in: js)
                case "speed": return JSValue(double: p.speed, in: js)
                case "playing": return JSValue(bool: p.isActive, in: js)
                case "title": return p.request.map { JSValue(object: $0.title, in: js) } ?? JSValue(nullIn: js)
                case "film": return p.request.map { JSValue(object: ScriptSubtitles.film($0), in: js) } ?? JSValue(nullIn: js)
                default: return JSValue(undefinedIn: js)
                }
            }
        }
        def("playerGet", playerGet)

        let playerCmd: @convention(block) (JSValue, JSValue) -> Void = { [weak self] name, arg in
            MainActor.assumeIsolated {
                guard let self, self.jsContext != nil else { return }
                let p = PlayerModel.shared
                switch Self.text(name) {
                case "seek":
                    if let s = Self.number(arg).flatMap(Self.seekTarget) { p.seek(to: s) }
                case "pause": p.pause()
                case "play": p.play()
                case "setProperty":
                    if let a = Self.json(Self.text(arg)) as? [String], a.count == 2 {
                        guard Self.allowedProperties.contains(a[0].lowercased()), Self.isPlayerValue(a[1]) else {
                            self.lastError = "blocked mpv property: \(a[0].prefix(100))"
                            Log.warn(self.tag, "blocked mpv setProperty: \(a[0].prefix(100))")
                            return
                        }
                        p.setProperty(a[0], a[1])
                    }
                case "command":
                    if let args = Self.json(Self.text(arg)) as? [String] {
                        guard Self.isAllowedCommand(args) else {
                            let head = (args.first ?? "").prefix(100)
                            self.lastError = "blocked mpv command: \(head)"
                            Log.warn(self.tag, "blocked mpv command: \(head)")
                            return
                        }
                        if args[0].lowercased() == "sub-add" { self.addSubtitle(args) } else { p.command(args) }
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

        let menuAdd: @convention(block) (JSValue, JSValue, JSValue, JSValue, JSValue) -> Void = { [weak self] id, title, symbol, placement, fn in
            MainActor.assumeIsolated {
                self?.addMenu(id: Self.text(id), title: Self.text(title), symbol: Self.text(symbol), placement: Self.text(placement), fn)
            }
        }
        def("menuAdd", menuAdd)

        let overlayText: @convention(block) (JSValue, JSValue) -> Void = { [weak self] id, text in
            MainActor.assumeIsolated { if let self, let id = Self.text(id) { self.overlayModel().set(id, Self.text(text)) } }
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

        let filterAdd: @convention(block) (JSValue, JSValue, JSValue, JSValue) -> Void = { [weak self] id, title, note, shader in
            MainActor.assumeIsolated { self?.addFilter(id: Self.text(id), title: Self.text(title), note: Self.text(note), shader: Self.text(shader)) }
        }
        def("filterAdd", filterAdd)

        let setTimeout: @convention(block) (JSValue, JSValue) -> Int = { [weak self] fn, ms in
            MainActor.assumeIsolated { self?.setTimer(fn, ms: Self.number(ms) ?? 0) ?? 0 }
        }
        def("setTimeout", setTimeout)

        let clearTimeout: @convention(block) (JSValue) -> Void = { [weak self] id in
            MainActor.assumeIsolated {
                if let id = Self.number(id).flatMap(Int.init(exactly:)) { self?.timers.removeValue(forKey: id)?.cancel() }
            }
        }
        def("clearTimeout", clearTimeout)

        let pageAdd: @convention(block) (JSValue, JSValue, JSValue, JSValue) -> Void = { [weak self] id, title, symbol, event in
            MainActor.assumeIsolated { self?.addPage(id: Self.text(id), title: Self.text(title), symbol: Self.text(symbol), event) }
        }
        def("pageAdd", pageAdd)

        let pageShow: @convention(block) (JSValue, JSValue, JSValue, JSValue) -> String = { [weak self] id, revision, json, isNew in
            MainActor.assumeIsolated {
                guard let page = self?.page(id) else { return "模块已停用" }
                return page.show(Self.number(revision).flatMap(Int.init(exactly:)) ?? 0, Self.text(json) ?? "", isNew: isNew.toBool()) ?? ""
            }
        }
        def("pageShow", pageShow)

        let pageDone: @convention(block) (JSValue, JSValue, JSValue) -> Void = { [weak self] id, problem, run in
            MainActor.assumeIsolated {
                guard let self, let page = self.page(id) else { return }
                let problem = Self.text(problem)
                if let problem { Log.warn(self.tag, "page \(page.id): \(problem.prefix(500))") }
                page.finish(problem, run: Self.number(run).flatMap(Int.init(exactly:)))
            }
        }
        def("pageDone", pageDone)

        let pageGet: @convention(block) (JSValue, JSValue) -> JSValue = { [weak self] id, name in
            MainActor.assumeIsolated {
                let js = JSContext.current(), page = self?.page(id)
                return Self.text(name) == "width" ? JSValue(double: page?.width ?? 0, in: js) : JSValue(bool: page?.isOpen ?? false, in: js)
            }
        }
        def("pageGet", pageGet)

        let pageScroll: @convention(block) (JSValue, JSValue) -> Void = { [weak self] id, target in
            MainActor.assumeIsolated { if let target = Self.text(target) { self?.page(id)?.scroll(to: target) } }
        }
        def("pageScroll", pageScroll)

        let following: @convention(block) (JSValue, JSValue) -> Void = { [weak self] resolve, reject in
            MainActor.assumeIsolated {
                self?.answer("library", "读不到在追的作品", resolve, reject) { plugin in
                    guard let host = plugin.context?.host else { throw CancellationError() }
                    let list = try await ScriptLibrary.following(host).map { ["subject": $0.subject, "title": $0.title] as [String: Any] }
                    return String(decoding: try JSONSerialization.data(withJSONObject: list), as: UTF8.self)
                }
            }
        }
        def("following", following)

        let summary: @convention(block) (JSValue, JSValue, JSValue, JSValue) -> Void = { [weak self] from, to, resolve, reject in
            MainActor.assumeIsolated {
                let from = Self.text(from), to = Self.text(to)
                self?.answer("history", "读不到观看记录", resolve, reject) { plugin in
                    let (json, places) = try await ScriptLibrary.summary(from: from, to: to)
                    plugin.workPlaces.merge(places) { _, new in new }
                    return json
                }
            }
        }
        def("summary", summary)

        let open: @convention(block) (JSValue, JSValue) -> Void = { [weak self] subject, url in
            MainActor.assumeIsolated { self?.open(subject: Self.number(subject).flatMap(Int.init(exactly:)) ?? 0, url: Self.text(url)) }
        }
        def("open", open)

        let share: @convention(block) (JSValue) -> Void = { [weak self] card in
            MainActor.assumeIsolated { self?.share(Self.text(card) ?? "") }
        }
        def("share", share)
        installService(def)
        installAI(def)
        installSubtitles(def)
        installDanmaku(def)
        installCache(def)
        installActions(def)
        installPlaces(def)
        installSkins(def)

        let manifestObject: Any = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(manifest))) ?? [:]
        // The built-ins are kept in constants: a script may replace the globals later.
        let prelude = """
        (function (native, manifest, version, capabilities, partTypes, noService, noAI) {
          const { String, Number, Array, Object, Promise, Error, TypeError, Set } = globalThis;
          const { stringify, parse } = JSON;
          const isFunction = (f) => typeof f === "function";
          const optional = (v) => v == null ? null : String(v);
          const show = (x) => {
            try { if (typeof x === "object" && x !== null && !(x instanceof Error)) return stringify(x); } catch (_) {}
            try { return String(x); } catch (_) { return "?"; }
          };
          const provider = (f) => (info, done) => {
            new Promise((ok) => ok(f(info)))
              .then((list) => stringify(Array.isArray(list) ? list.slice(0, 16) : []))
              .then(done, (e) => { native.log("provider failed: " + show(e)); done(null); });
          };
          const asked = (start) => new Promise((ok, no) => start((text) => ok(parse(text)), (text) => no(new Error(text))));

          // Pages. native.pageAdd(id, title, symbol, event)   event("open", run, refresh) · event("draw") · event("call", revision, index, value)
          // native.pageShow(id, revision, json, isNew)   parts, functions replaced by their index → what is wrong with them, or ""
          // native.pageDone(id, error | null, run)   the page's function has settled; a failed click has no `run`, a failed redraw 0
          // native.pageGet(id, "width" | "isOpen") · native.pageScroll(id, target)
          const reason = (e) => { try { if (e instanceof Error && e.message) return String(e.message); } catch (_) {} return show(e); };
          const unknown = new Set();
          const pageParts = (list) => [list].flat(Infinity).filter((part) => {
            if (!part || typeof part !== "object") return false;
            const { type } = part;
            if (typeof type !== "string" || partTypes.includes(type)) return true;
            if (unknown.size < 20 && !unknown.has(type)) { unknown.add(type); native.log("unknown part skipped: " + type); }
            return false;
          });
          const addPage = (info, open, add) => {
            const { id: key, title, symbol } = info || {};
            if (!isFunction(open)) throw new TypeError("the second argument must be a function");
            const id = optional(key);
            let draw = null, handlers = [], revision = 0;
            const render = (f, isNew) => {
              const next = [];
              const json = stringify(pageParts(f()), function (key, value) {
                // Clicks come back as text.
                if (isFunction(value)) return next.push(this.type === "switch" ? (on) => value(on === "true") : value) - 1;
                return key === "children" ? pageParts(value) : value;
              });
              const problem = native.pageShow(id, revision + 1, json, isNew);
              if (problem) throw new Error(problem);
              // Only now: the page on screen keeps its buttons and its way to draw until another one takes its place.
              revision += 1;
              handlers = next;
              draw = f;
            };
            // A page about another work gets another object: whatever still runs for the last one shows nothing any more.
            let turn = 0, about = null;
            const makePage = (mine) => Object.freeze({
              get width() { return native.pageGet(id, "width"); },
              get isOpen() { return mine === turn && native.pageGet(id, "isOpen"); },
              show: (f) => { if (mine === turn) render(isFunction(f) ? f : () => f, true); },
              redraw: () => { if (mine === turn && draw) render(draw, false); },
              scrollTo: (target) => { if (mine === turn) native.pageScroll(id, String(target)); },
            });
            let page = makePage(turn);
            const settle = (work, run) => {
              new Promise((ok) => ok(work())).then(() => { if (run) native.pageDone(id, null, run); }, (e) => native.pageDone(id, reason(e), run));
            };
            add(id, optional(title), optional(symbol), (event, from, index, value) => {
              if (event === "open") {
                const options = { refresh: index === true };
                if (value !== undefined) {
                  if (value !== about) { about = value; turn += 1; draw = null; page = makePage(turn); }
                  options.work = parse(value);
                }
                settle(() => open(page, options), from);
              } else if (event === "draw") { try { page.redraw(); } catch (e) { native.pageDone(id, reason(e), 0); } }
              else if (from === revision && isFunction(handlers[index])) {
                const handler = handlers[index];
                settle(() => value === undefined ? handler() : handler(value));
              }
            });
          };
          const placed = (place, info, symbol) => {
            const { id, title } = info || {};
            return { id: place + ":" + (id == null ? "" : String(id)), title, symbol };
          };
          const aroha = {
            manifest: manifest,
            apiVersion: version,
            capabilities: Object.freeze(capabilities),
            settings: {
              get: (k) => native.settingsGet(String(k)),
              set: (k, v) => {
                const json = v == null ? null : stringify(v);
                // NaN, functions and the like have no JSON.
                native.settingsSet(String(k), v != null && (json === undefined || json === "null") ? false : json);
              },
            },
            toast: (m) => native.toast(String(m)),
            log: (...a) => native.log(a.map(show).join(" ")),
            fetch: (url, opts) => new Promise((resolve, reject) => {
              const { method, headers, body } = opts || {};
              const text = body == null || typeof body === "string" ? body : stringify(body);
              if (body != null && text === undefined) throw new TypeError("fetch: body can't be sent");
              native.fetch(String(url), method == null ? "GET" : String(method),
                stringify(Object.entries(headers || {}).map(([k, v]) => [k, String(v)])), text, resolve, reject);
            }),
            player: {
              get position() { return native.playerGet("position"); },
              get duration() { return native.playerGet("duration"); },
              get paused() { return native.playerGet("paused"); },
              get speed() { return native.playerGet("speed"); },
              get playing() { return native.playerGet("playing"); },
              get title() { return native.playerGet("title"); },
              get film() { return native.playerGet("film"); },
              seek: (s) => native.playerCmd("seek", Number(s)),
              pause: () => native.playerCmd("pause"),
              play: () => native.playerCmd("play"),
              setProperty: (n, v) => native.playerCmd("setProperty", stringify([String(n), String(v)])),
              command: (args) => native.playerCmd("command", stringify(Array.from(args || [], (x) => String(x)))),
            },
            onPlayback: (f) => { if (isFunction(f)) native.onPlayback(f); },
            menu: {
              add: (item, f) => {
                const { id, title, symbol, placement } = item || {};
                native.menuAdd(optional(id), optional(title), optional(symbol), optional(placement), isFunction(f) ? f : () => {});
              },
            },
            overlay: { text: (id, text) => native.overlayText(String(id), optional(text)) },
            tracks: { provide: (f) => { if (isFunction(f)) native.provideTracks(provider(f)); } },
            markers: { provide: (f) => { if (isFunction(f)) native.provideMarkers(provider(f)); } },
            filters: { add: (item) => { const { id, title, note, shader } = item || {}; native.filterAdd(id, title, note, shader); } },
            pages: { add: (info, open) => addPage(info, open, native.pageAdd) },
            // In places of the app's own. The place goes in front of the id: ids differ only within one.
            home: { add: (info, open) => addPage(placed("home", info, (info || {}).layout), open, native.homeAdd) },
            detail: { add: (info, open) => addPage(placed("detail", info), open, native.detailAdd) },
            buttons: {
              add: (info, f) => {
                if (!isFunction(f)) throw new TypeError("the second argument must be a function");
                const { id, title, symbol } = placed("button", info, (info || {}).symbol);
                if ((info || {}).panel) return addPage({ id, title, symbol }, f, native.buttonPanel);
                native.buttonAdd(id, optional(title), optional(symbol), () => {
                  new Promise((ok) => ok(f())).catch((e) => { native.log("button: " + reason(e)); native.toast(reason(e)); });
                });
              },
              light: (id, on) => native.buttonLight(String(id), !!on),
            },
            skins: { add: (skin) => native.skinAdd(stringify(skin) || "") },
            library: {
              following: () => asked((ok, no) => native.following(ok, no)),
              watched: (subjects) => asked((ok, no) => native.watched(stringify(Array.from(subjects || [], Number)), ok, no)),
            },
            history: {
              summary: (range) => asked((ok, no) => {
                const { from, to } = range || {};
                native.summary(optional(from), optional(to), ok, no);
              }),
            },
            service: {
              status: () => {
                const status = native.serviceStatus();
                if (status == null) throw new Error(noService);
                return parse(status);
              },
              call: (name, options) => asked((ok, no) => {
                const { query, body, timeout } = options || {};
                const json = body == null ? null : stringify(body);
                if (json === undefined) throw new TypeError("service.call: body can't be sent");
                const pairs = Object.entries(query || {}).filter(([, v]) => v != null).map(([k, v]) => [k, String(v)]);
                native.serviceCall(String(name), stringify(pairs), json, timeout == null ? null : Number(timeout), ok, no);
              }),
              files: () => asked((ok, no) => native.serviceFiles(ok, no)),
              // Like the two below.
              install: () => native.serviceAct("install"),
              connect: () => native.serviceAct("connect"),
              restart: () => native.serviceAct("restart"),
              openFolder: () => native.serviceAct("openFolder"),
              play: (file) => {
                let json = "";
                try { json = stringify(file); } catch (e) { native.log("service.play: " + reason(e)); }
                native.servicePlay(json);
              },
            },
            ai: {
              status: () => {
                const status = native.aiStatus();
                if (status == null) throw new Error(noAI);
                return parse(status);
              },
              chat: (options) => asked((ok, no) => native.aiAsk("chat", stringify(options || {}), ok, no)),
              translate: (options) => asked((ok, no) => native.aiAsk("translate", stringify(options || {}), ok, no)),
              transcribe: (options) => asked((ok, no) => native.aiAsk("transcribe", stringify(options || {}), ok, no)),
              cancel: () => native.aiCancel(),
            },
            subtitles: {
              panel: (info, open) => addPage({ title: (info || {}).title, id: "Subtitles" }, open, native.subtitlesPanel),
              list: () => {
                const list = native.subtitlesList();
                if (list == null) throw new Error('manifest.json 的 requires 里没有 "subtitles"');
                return parse(list);
              },
              read: (id) => asked((ok, no) => native.subtitlesRead(String(id), ok, no)),
              add: (track) => {
                const problem = native.subtitlesAdd(stringify(track) || "");
                if (problem) throw new Error(problem);
              },
              remove: (id) => native.subtitlesRemove(String(id)),
              onChange: (f) => { if (isFunction(f)) native.subtitlesOnChange(f); },
            },
            danmaku: {
              texts: () => parse(native.danmakuTexts()),
              replace: (words) => native.danmakuReplace(words == null ? null
                : stringify(Object.fromEntries(Object.entries(words).map(([k, v]) => [k, String(v)])))),
              onChange: (f) => { if (isFunction(f)) native.danmakuOnChange(f); },
            },
            cache: {
              get: (key) => asked((ok, no) => native.cache("get", String(key), null, ok, no)).then((found) => found[0]),
              set: (key, value) => asked((ok, no) => native.cache("set", String(key), stringify(value), ok, no)).then(() => {}),
              remove: (key) => asked((ok, no) => native.cache("remove", String(key), null, ok, no)).then(() => {}),
            },
            actions: {
              add: (info, f) => {
                if (!isFunction(f)) throw new TypeError("the second argument must be a function");
                native.actionAdd(stringify(info) || "", (args, done) => {
                  new Promise((ok) => ok(f(parse(args)))).then((result) => stringify(result))
                    .then((json) => done(json === undefined ? null : json, null), (e) => done(null, reason(e)));
                });
              },
              run: (name, args) => asked((ok, no) => native.actionRun(String(name), stringify(args || {}) || "", ok, no)).then(() => {}),
            },
            // The script learns nothing from these two, not even that they failed.
            open: (target) => {
              let from = 0, to = null;
              try { const { subject, url } = target || {}; from = Number(subject) || 0; to = optional(url); } catch (e) { native.log("open: " + reason(e)); }
              native.open(from, to);
            },
            share: (card) => {
              let json = "";
              try { json = stringify(card); } catch (e) { native.log("share: " + reason(e)); }
              native.share(json);
            },
          };
          Object.freeze(aroha.player);
          globalThis.aroha = aroha;
          globalThis.console = { log: aroha.log, info: aroha.log, warn: aroha.log, error: aroha.log };
          globalThis.setTimeout = (f, ms) => isFunction(f) ? native.setTimeout(f, Number(ms) || 0) : 0;
          globalThis.clearTimeout = (id) => native.clearTimeout(id);
        })
        """
        js.evaluateScript(prelude)?.call(withArguments: [native, manifestObject, ScriptPlugins.apiVersion, ScriptPlugins.capabilities, PagePart.types,
                                                         noService, noAI])
    }

    private func addFilter(id: String?, title: String?, note: String?, shader: String?) {
        guard isStarting, manifest.requires?.contains("video.filters") == true, filters.count < 12, let id, let title, let shader,
              !filters.contains(where: { $0.id == manifest.id + "/" + id }) else {
            lastError = "Invalid or duplicate filter registration"
            return
        }
        do {
            filters.append(try VideoFilter(pluginId: manifest.id, key: id, title: title, note: note ?? "", shader: shader))
        } catch {
            lastError = "Cannot register filter \(id.prefix(100)): \(error.localizedDescription)"
        }
    }

    // MARK: Pages

    private func page(_ id: JSValue) -> ScriptPage? {
        guard let id = Self.text(id) else { return nil }
        return id == ScriptSubtitles.panelId ? panel : (pages + embedded).first { $0.id == id }
    }

    /// Tells the author in the log. The script itself learns nothing.
    func refuse(_ message: String) {
        lastError = message
        Log.warn(tag, message)
    }

    /// `width`: of a page that doesn't follow the window.
    func makePage(_ id: String, _ event: JSValue, width: Double? = nil, margin: CGFloat = PageView.margin, keeps: Duration = .zero) -> ScriptPage {
        ScriptPage(id: id, width: width, margin: margin, keeps: keeps, event: { [weak self] in self?.call(event, $0) }, clicked: { [weak self] in
            self?.lastClick = .now
            self?.clickedPage = id
        }, left: { [weak self] in
            guard let self, clickedPage == nil || clickedPage == id else { return }
            lastClick = nil
            opening?.cancel()
        })
    }

    private func addPage(id: String?, title: String?, symbol: String?, _ event: JSValue) {
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard manifest.requires?.contains("pages") == true else { return refuse("pages.add: \"pages\" is missing in requires") }
        guard isStarting, pages.count < 3, let context, let id, HostAccess.isPageId(id), !pages.contains(where: { $0.id == id }),
              !title.isEmpty, title.count <= 40, title.unicodeScalars.count <= 160 else {
            return refuse("pages.add(\((id ?? "").prefix(100))): needs its own id like \"week\" and a title, at most 3 pages, only while the script starts")
        }
        let page = makePage(id, event)
        pages.append(page)
        let known = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil ? nil : $0 }
        let manifest = manifest, artwork = artwork, host = context.host, usesService = usesService
        context.add(SidebarPage(id: "\(manifest.id).\(id)", title: title, symbol: known ?? manifest.symbol, order: 200) {
            // An update keeps the id of the page but not the page. Without its own identity the new one would never be opened.
            ScriptPageView(page: page, manifest: manifest, artwork: artwork, host: host, usesService: usesService).id(ObjectIdentifier(page))
        })
    }

    /// Answers a script's question about the user's data, if its manifest says that it asks.
    func answer(_ access: String, _ consequence: String, _ resolve: JSValue, _ reject: JSValue,
                _ work: @escaping @MainActor (ScriptPlugin) async throws -> String) {
        guard manifest.access?.contains(access) == true else {
            call(reject, ["manifest.json 的 access 里没有 \"\(access)\"，\(consequence)"])
            return
        }
        answer(resolve, reject, work)
    }

    /// Runs `work` and hands its JSON to the script, unless that was switched off meanwhile.
    func answer(_ resolve: JSValue, _ reject: JSValue, _ work: @escaping @MainActor (ScriptPlugin) async throws -> String) {
        guard jsContext != nil else { return }
        whileActive { plugin in
            do {
                let json = try await work(plugin)
                guard !Task.isCancelled, plugin.jsContext != nil else { return }
                plugin.call(resolve, [json])
            } catch {
                guard !Task.isCancelled, plugin.jsContext != nil else { return }
                plugin.call(reject, [error.localizedDescription])
            }
        }
    }

    /// By the time of the click, so waiting before the call doesn't help. One click pays for one call.
    func useClick(_ name: String) -> Bool {
        guard jsContext != nil, let click = lastClick, click.duration(to: .now) <= .seconds(1) else {
            refuse("\(name): only within 1 s of a click on the page, once per click")
            return false
        }
        lastClick = nil
        return true
    }

    private func open(subject: Int, url: String?) {
        let link = url.flatMap(URL.init(string:))
        guard link != nil || (url == nil && subject > 0) else { return refuse("open: needs a subject or a url") }
        if let link {
            guard link.user == nil, link.password == nil, HostPolicy(manifest).match(link) == .site else {
                return refuse("open: \(link.absoluteString.prefix(200)) is not an https address of a site in hosts")
            }
        }
        guard useClick("open"), let host = context?.host else { return }
        opening?.cancel()
        opening = Task { [weak self] in
            let found = subject > 0 ? await ScriptLibrary.locate(subject, host) : nil
            // Cancelled when the page is left: nothing may come up over what the user looks at by then.
            guard !Task.isCancelled, self?.jsContext != nil else { return }
            if let found { found.open() } else if let link { host.openURL(link) }
        }
    }

    private func share(_ json: String) {
        do {
            let card = try ShareCard.decode(json)
            guard useClick("share") else { return }
            pages.first(where: \.isOpen)?.shared = card
        } catch {
            refuse("share: \(error.localizedDescription)")
        }
    }

    /// A picture from one of the plugin's sites.
    private func picture(_ url: URL) async -> Data? {
        do {
            let (data, http) = try await load(URLRequest(url: url, timeoutInterval: 30), limit: 5 << 20, isPicture: true)
            if http.statusCode == 200 { return data }
            Log.warn(tag, "picture: HTTP \(http.statusCode)")
        } catch {
            Log.warn(tag, "picture: \(error.localizedDescription)")
        }
        return nil
    }

    private func places(of work: String) -> [WorkPlace] {
        if let known = workPlaces[work] { return known }
        // A key the script kept from an earlier launch.
        return WorkStore.shared.aliases(of: WorkID(rawValue: work)).compactMap { alias in
            guard alias.namespace == .server, alias.retired == nil, let slash = alias.value.firstIndex(of: "/") else { return nil }
            return WorkPlace(server: String(alias.value[..<slash]), series: String(alias.value[alias.value.index(after: slash)...]),
                             season: alias.season)
        }
    }

    /// `value`: JSON, null to clear, anything else when the script's value has no JSON.
    private func storeSetting(_ key: String, _ value: JSValue) {
        guard HostAccess.isKey(key), !manifest.isAddress(key) else {
            lastError = "settings.set(\(key.prefix(100))): this key can't be written"
            return
        }
        let settings = PluginSettings(pluginId: manifest.id)
        if value.isNull { return settings.set(key, nil) }
        guard let object = Self.json(Self.text(value)), PropertyListSerialization.propertyList(object, isValidFor: .binary) else {
            lastError = "settings.set(\(key)): value can't be stored"
            return
        }
        // The settings form turns these into whole numbers.
        if let type = manifest.config.first(where: { $0.key == key })?.type, type == .number || type == .slider {
            guard let n = object as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), abs(n.doubleValue) < 1e12 else {
                lastError = "settings.set(\(key)): expected a number"
                return
            }
        }
        settings.set(key, object)
    }

    private func settingValue(_ key: String, in js: JSContext) -> JSValue {
        guard HostAccess.isKey(key) else { return JSValue(undefinedIn: js) }
        if manifest.isAddress(key) {
            return JSValue(object: HostAccess.address(PluginSettings(pluginId: manifest.id).address(key)) ?? "", in: js)
        }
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
    func call(_ fn: JSValue, _ args: [Any]) -> JSValue? {
        guard jsContext != nil, !fn.isUndefined, !fn.isNull else { return nil }
        return fn.call(withArguments: args)
    }

    /// Times and amounts beyond this only break the player's labels.
    private static let maxPlayerNumber = 1e9
    private static func isPlayerValue(_ text: String) -> Bool { Double(text).map { abs($0) <= maxPlayerNumber } ?? true }
    static func seekTarget(_ seconds: Double) -> Double? { seconds.isFinite ? min(max(seconds, 0), maxPlayerNumber) : nil }

    private static func isAllowedCommand(_ args: [String]) -> Bool {
        guard let rawCmd = args.first else { return false }
        let cmd = rawCmd.lowercased()
        guard allowedCommands.contains(cmd) else { return false }
        switch cmd {
        case "seek":
            return args.count >= 2 && Double(args[1]) != nil && isPlayerValue(args[1])
        case "cycle", "add":
            return args.count >= 2 && allowedProperties.contains(args[1].lowercased()) && args.dropFirst(2).allSatisfy(isPlayerValue)
        case "show-text":
            return args.count >= 2
        case "sub-add":
            return args.count >= 2 && URL(string: args[1]).flatMap(Origin.init) != nil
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

    // MARK: Network

    /// Connection framing, and `Host`, which could name a site other than the one that was checked.
    private static let reservedHeaders: Set<String> = ["host", "connection", "content-length", "transfer-encoding", "upgrade"]

    private func fetch(_ url: String, method: String, headers: [[String]], body: String?, _ resolve: JSValue, _ reject: JSValue) {
        guard let u = URL(string: url), Origin(u) != nil else {
            call(reject, ["fetch: only http(s) URLs"])
            return
        }
        guard fetchSession != nil else {
            call(reject, ["fetch: plugin inactive"])
            return
        }
        // URLSession writes these as they are: a line break would start a second request that nobody checked.
        let method = method.uppercased()
        guard HostAccess.isToken(method), !["CONNECT", "TRACE", "TRACK"].contains(method),
              headers.allSatisfy({ $0.count == 2 && HostAccess.isToken($0[0]) && HostAccess.isHeaderValue($0[1]) }) else {
            call(reject, ["fetch: invalid method or header"])
            return
        }
        var r = URLRequest(url: u)
        r.timeoutInterval = 30
        r.setValue("Aroha-ScriptPlugin/\(manifest.id)", forHTTPHeaderField: "User-Agent")
        r.httpMethod = method
        for header in headers {
            let name = header[0].lowercased()
            if Self.reservedHeaders.contains(name) || name.hasPrefix("proxy-") { continue }
            r.setValue(header[1], forHTTPHeaderField: header[0])
        }
        r.httpBody = body.map { Data($0.utf8) }
        whileActive { plugin in
            do {
                let (data, http) = try await plugin.load(r)
                guard !Task.isCancelled, plugin.jsContext != nil else { return }
                var headers: [String: String] = [:]
                for (k, v) in http.allHeaderFields { headers["\(k)".lowercased()] = "\(v)" }
                plugin.call(resolve, [["status": http.statusCode, "text": String(decoding: data, as: UTF8.self), "headers": headers]])
            } catch {
                // Only plugin shutdown should suppress rejection of the JS promise.
                guard !Task.isCancelled, plugin.jsContext != nil else { return }
                plugin.call(reject, ["fetch: " + error.localizedDescription])
            }
        }
    }

    /// Network work that is cancelled when the plugin is switched off.
    private func whileActive(_ work: @escaping @MainActor (ScriptPlugin) async -> Void) {
        let token = UUID()
        fetchTasks[token] = Task { @MainActor [weak self] in
            guard let self else { return }
            await work(self)
            self.fetchTasks.removeValue(forKey: token)
            self.lastRequestEnd = .now
        }
    }

    /// The only way a script's URL reaches the network.
    private func load(_ request: URLRequest, limit: Int = GuardedFetch.maxBytes, isPicture: Bool = false) async throws -> (Data, HTTPURLResponse) {
        let policy = HostPolicy(manifest)
        try await policy.check(request.url!, resolver)
        // Switched off during the lookup: an invalidated session must not get a new task.
        guard !Task.isCancelled, let session = isPicture ? pictureSession : fetchSession else { throw CancellationError() }
        return try await GuardedFetch(policy, resolver, limit: limit).run(session.dataTask(with: request))
    }

    /// Downloads a subtitle for mpv, which would follow any redirect and send the media server's headers along.
    private func subtitle(_ url: URL) async -> URL? {
        do {
            // The player gives all providers of a video 12 s together.
            let (data, http) = try await load(URLRequest(url: url, timeoutInterval: 8))
            guard !Task.isCancelled, jsContext != nil else { return nil }
            guard http.statusCode == 200, let type = HostAccess.subtitleType(data) else {
                Log.warn(tag, "not a text subtitle (HTTP \(http.statusCode))")
                return nil
            }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-\(UUID().uuidString).\(type)")
            try data.write(to: file, options: .withoutOverwriting)
            subtitleFiles.append(file)
            if subtitleFiles.count > 64 { try? FileManager.default.removeItem(at: subtitleFiles.removeFirst()) }
            return file
        } catch {
            Log.warn(tag, "subtitle: \(error.localizedDescription)")
            return nil
        }
    }

    private func addSubtitle(_ args: [String]) {
        let video = PlayerModel.shared.request
        whileActive { plugin in
            guard let url = URL(string: args[1]), let file = await plugin.subtitle(url),
                  PlayerModel.shared.request == video else { return }
            PlayerModel.shared.command(["sub-add", file.path] + args.dropFirst(2))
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

    private func addMenu(id: String?, title: String?, symbol: String?, placement: String?, _ fn: JSValue) {
        guard let context else { return }
        let title = title ?? manifest.name
        let slot: MenuPlacement = switch placement {
        case "more": .moreMenu
        case "context": .contextMenu
        default: .both
        }
        let id = "\(manifest.id).\(id ?? "item\(menuHandlers.count + 1)")"
        guard menuHandlers[id] == nil else { return }
        menuHandlers[id] = fn
        context.add(PlayerMenuEntry(id: id, placement: slot) { [weak self] _ in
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

    /// Asks one provider, wrapped by the prelude. Gives up after 15 s.
    func tracks(from fn: JSValue, _ request: PlaybackRequest) async -> [ExternalTrack] {
        let offered = tracks(await invokeProvider(fn, info: Self.itemObject(request), timeout: 15))
        let downloads = offered.map { track in Task { await subtitle(track.url) } }
        return await withTaskCancellationHandler {
            var ready: [ExternalTrack] = []
            for (var track, download) in zip(offered, downloads) {
                guard let file = await download.value else { continue }
                track.url = file
                ready.append(track)
            }
            return ready
        } onCancel: {
            downloads.forEach { $0.cancel() }
        }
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

    /// The wrapped provider hands `done` a JSON array, or null when the script failed.
    private func invokeProvider(_ fn: JSValue, info: [String: Any], timeout: Int) async -> [Any] {
        guard !Task.isCancelled, jsContext != nil else { return [] }
        let (answers, reply) = AsyncStream.makeStream(of: String?.self)
        let done: @convention(block) (JSValue) -> Void = { value in
            MainActor.assumeIsolated { _ = reply.yield(Self.text(value)) }
        }
        call(fn, [info, done])
        let timer = Task {
            try? await Task.sleep(for: .seconds(timeout))
            reply.finish()
        }
        defer { timer.cancel() }
        // Ends early when the player cancels.
        for await answer in answers { return jsContext == nil ? [] : Self.json(answer) as? [Any] ?? [] }
        return []
    }

    private func tracks(_ list: [Any]) -> [ExternalTrack] {
        list.prefix(16).compactMap { any in
            guard let d = any as? [String: Any], let s = d["url"] as? String, let url = URL(string: s) else { return nil }
            // Too large to download first, and mpv can't be held to `hosts`.
            if d["kind"] as? String == "audio" {
                Log.warn(tag, "audio tracks from scripts are not supported")
                return nil
            }
            return ExternalTrack(kind: .subtitle, url: url, title: d["title"] as? String ?? url.lastPathComponent,
                                 language: d["language"] as? String, select: d["select"] as? Bool ?? false)
        }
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
        // A deliberate script error must be caught, not crash.
        plugin.jsContext?.evaluateScript("aroha.nope.boom()")
        out.append("error caught: \(plugin.lastError ?? "none")")
        plugin.deactivate()
        ctx.tearDown()
        out.append("after deactivate: context \(plugin.jsContext == nil ? "released" : "LEAKED"), menu entries \(host.playerMenu.filter { $0.pluginId == manifest.id }.count)")
        return out
    }
}
