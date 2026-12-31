import Foundation
import Observation
import ArohaCore
import ArohaPlayer

/// The danmaku of what is playing (v1 `ArohaDanmaku`): match → comments, the panel's state, manual search.
/// Settings are those of the Mac's danmaku module (v1's `aroha.dm.*` keys are copied over once).
@MainActor @Observable
public final class DanmakuStore {
    public static let pluginId = "aroha.danmaku"
    public static let shared = DanmakuStore()

    public enum Status: Equatable {
        case idle, loading, loaded(count: Int, title: String), notMatched(query: String), failed(String), off
    }

    /// The same keys as `PluginSettings`, which only the Mac has.
    @MainActor
    struct Stored {
        private func key(_ name: String) -> String { "plugin.\(DanmakuStore.pluginId).\(name)" }

        func bool(_ name: String, default value: Bool = false) -> Bool {
            _ = ModuleSettings.shared.version
            // A launch argument (`-plugin.<id>.<key> NO`) arrives as text, which `bool(forKey:)` understands.
            return UserDefaults.standard.object(forKey: key(name)) == nil ? value : UserDefaults.standard.bool(forKey: key(name))
        }

        func double(_ name: String, default value: Double) -> Double {
            _ = ModuleSettings.shared.version
            return UserDefaults.standard.object(forKey: key(name)) == nil ? value : UserDefaults.standard.double(forKey: key(name))
        }

        func set(_ name: String, _ value: Any?) {
            UserDefaults.standard.set(value, forKey: key(name))
            ModuleSettings.shared.version &+= 1
        }
    }

    @ObservationIgnored let settings = Stored()

    // MARK: Settings (opacity, size, area, speed, density, filters; offset per episode)
    /// Off to begin with on the iPhone, where danmaku have no other switch. The Mac's module has its own.
    public var enabled: Bool {
        get { settings.bool("show", default: Self.isShownAtFirst) }
        set {
            settings.set("show", newValue)
            if newValue, status == .off, let target { load(target) }
        }
    }
    #if os(iOS)
    private static let isShownAtFirst = false
    #else
    private static let isShownAtFirst = true
    #endif
    public var opacity: Double {
        get { settings.double("opacity", default: 0.85) }
        set { settings.set("opacity", newValue) }
    }
    public var scale: Double {
        get { settings.double("scale", default: 1.0) }
        set { settings.set("scale", newValue) }
    }
    /// Share of the picture's height the comments may use, from the top.
    public var area: Double {
        get { settings.double("area", default: 0.5) }
        set { settings.set("area", newValue) }
    }
    /// Seconds a scrolling comment takes to cross the picture.
    public var duration: Double {
        get { settings.double("duration", default: 8) }
        set { settings.set("duration", newValue) }
    }
    /// Share of the comments shown (0.1 … 1).
    public var density: Double {
        get { settings.double("density", default: 1.0) }
        set { settings.set("density", newValue) }
    }
    public var hideTop: Bool {
        get { settings.bool("hideTop") }
        set { settings.set("hideTop", newValue) }
    }
    public var hideBottom: Bool {
        get { settings.bool("hideBottom") }
        set { settings.set("hideBottom", newValue) }
    }
    public var hideColored: Bool {
        get { settings.bool("hideColored") }
        set { settings.set("hideColored", newValue) }
    }
    /// Keep the bottom band (where subtitles sit) free: full-screen area stops short of it, bottom comments sit above it.
    public var avoidSubtitles: Bool {
        get { settings.bool("avoidSubtitles", default: true) }
        set { settings.set("avoidSubtitles", newValue) }
    }
    /// Convert Traditional Chinese danmaku to Simplified Chinese live (merged from standalone 弹幕繁转简).
    public var simplifiedChinese: Bool {
        get {
            _ = ModuleSettings.shared.version
            let key = "plugin.\(Self.pluginId).s2t"
            if let v = UserDefaults.standard.object(forKey: key) as? Bool { return v }
            return UserDefaults.standard.object(forKey: "plugin.\(DanmakuS2T.pluginId).enabled") as? Bool ?? false
        }
        set {
            settings.set("s2t", newValue)
            DanmakuS2T.set(newValue)
        }
    }
    /// Seconds added to every comment's time (positive: later).
    public var offset: Double = 0

    /// Copies v1's `aroha.dm.*` preferences into the plugin's settings once.
    public func migrateV1() {
        let d = UserDefaults.standard
        guard d.object(forKey: "plugin.\(Self.pluginId).migratedV1") == nil else { return }
        for (old, new) in [("on", "show"), ("opacity", "opacity"), ("scale", "scale"), ("area", "area"), ("duration", "duration"),
                           ("density", "density"), ("hideTop", "hideTop"), ("hideBottom", "hideBottom"), ("hideColored", "hideColored")] {
            if let v = d.object(forKey: "aroha.dm.\(old)"), d.object(forKey: "plugin.\(Self.pluginId).\(new)") == nil {
                d.set(v, forKey: "plugin.\(Self.pluginId).\(new)")
            }
        }
        d.set(true, forKey: "plugin.\(Self.pluginId).migratedV1")
    }

    /// A plain snapshot the 60 Hz overlay reads (no UserDefaults lookups per frame).
    struct Snapshot {
        var enabled = true, opacity = 0.85, scale = 1.0, area = 0.5, duration = 8.0, density = 1.0
        var hideTop = false, hideBottom = false, hideColored = false, avoidSubtitles = true

        func isFiltered(_ c: DanmakuComment) -> Bool {
            if hideTop && c.mode == 5 { return true }
            if hideBottom && c.mode == 4 { return true }
            if hideColored && (c.color & 0xFFFFFF) != 0xFFFFFF { return true }
            return false
        }
    }

    func snapshot() -> Snapshot {
        Snapshot(enabled: enabled, opacity: opacity, scale: scale, area: area, duration: duration, density: density,
                 hideTop: hideTop, hideBottom: hideBottom, hideColored: hideColored, avoidSubtitles: avoidSubtitles)
    }

    // MARK: State
    public internal(set) var status: Status = .idle
    /// What is shown: `original` in the words of `replaced`, or its simplified-Chinese conversion while 弹幕繁转简 is on.
    public private(set) var comments: [DanmakuComment] = []
    @ObservationIgnored private var original: [DanmakuComment] = []
    var target: DanmakuTarget?
    @ObservationIgnored private var item: MediaItem?
    public var panelOpen = false
    /// The panel over the video (from the banner or the menu, when the controls may be hidden).
    public var inlinePanel = false
    /// The not-matched banner over the video, until dismissed or a match.
    public var bannerShown = false
    /// Bumped whenever what is on screen must be laid out again (new list, conversion switched).
    public private(set) var resetToken = 0
    /// Counts lists, not changes to their words.
    public private(set) var loaded = 0
    /// Other words for the originals, from a module.
    @ObservationIgnored private var replaced: [String: String]?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var source: DanmakuSource = .dandanMirror

    public var searchText = ""
    public internal(set) var searching = false
    public internal(set) var results: [DanmakuRelay.Anime] = []
    public internal(set) var searchError: String?

    /// Loads and drops the comments along with the film.
    public func follow(_ event: PlaybackEvent) {
        switch event {
        case .willLoad(let request), .started(let request, _): play(request)
        case .ended: stop()
        default: break
        }
    }

    /// Called as the player's item changes.
    public func play(_ request: PlaybackRequest) {
        let next = Self.target(for: request)
        item = request.item
        guard next != target else { return }
        target = next
        setComments([])
        offset = 0
        results = []
        searchError = nil
        bannerShown = false
        guard let t = next else { status = .idle; return }
        searchText = t.series
        // Nothing is fetched for a film whose danmaku are hidden, until they are shown.
        if enabled { load(t) } else {
            generation += 1
            status = .off
        }
    }

    public func stop() {
        generation += 1
        target = nil
        setComments([])
        status = .idle
        bannerShown = false
        panelOpen = false
        inlinePanel = false
    }

    /// 重新加载弹幕: match again from scratch.
    public func reload() {
        guard let t = target else { return }
        setComments([])
        load(t)
    }

    private func load(_ t: DanmakuTarget) {
        generation += 1
        let gen = generation
        status = .loading
        Task { @MainActor in
            guard gen == generation else { return }
            let preferred = DanmakuSource.preferred()
            do {
                do {
                    try await load(t, from: preferred, gen: gen)
                } catch let e as DanmakuRelay.Failure where preferred != .dandanMirror && e.relayUnusable {
                    // A self-hosted relay that is down or misconfigured: fall back to the built-in mirror.
                    guard gen == generation else { return }
                    Log.info("danmaku", "relay unusable (\(e.localizedDescription)), using the mirror")
                    try await load(t, from: .dandanMirror, gen: gen)
                }
            } catch {
                guard gen == generation else { return }
                status = .failed(error.localizedDescription)
                bannerShown = enabled
            }
        }
    }

    private func load(_ t: DanmakuTarget, from src: DanmakuSource, gen: Int) async throws {
        var found: (Int, String)?
        if let (anime, ep) = picked(t, src) {
            let eps = try await DanmakuRelay.episodes(anime: anime, src)
            if ep - 1 < eps.count, ep >= 1 { found = (eps[ep - 1].id, eps[ep - 1].title) }
        }
        if found == nil { found = try await DanmakuRelay.match(t, src) }
        guard gen == generation else { return }
        source = src
        guard let (id, title) = found else {
            status = .notMatched(query: t.query)
            bannerShown = enabled
            return
        }
        try await fetch(id, title: title, gen: gen)
    }

    /// The anime picked by hand for what plays, and which of its episodes this is. The work's own pick counts within the
    /// work; older ones count the way the server does.
    private func picked(_ t: DanmakuTarget, _ src: DanmakuSource) -> (anime: Int, episode: Int)? {
        let saved = DanmakuMatches.load(src)
        guard let item, !saved.isEmpty, let number = t.episode ?? (t.movie ? 1 : nil) else { return nil }
        let keys = WorkStore.shared.settingKeys(for: item, perSeason: true, legacy: t.key)
        if let own = keys.first, let anime = saved[own] { return (anime, WorkStore.shared.match(item)?.episode ?? number) }
        return keys.dropFirst().lazy.compactMap { saved[$0] }.first.map { ($0, number) }
    }

    private func fetch(_ id: Int, title: String, gen: Int) async throws {
        let list = try await DanmakuRelay.comments(id, source)
        guard gen == generation else { return }
        setComments(list)
        status = .loaded(count: list.count, title: title.replacingOccurrences(of: "from dandan", with: "").trimmingCharacters(in: .whitespaces))
        bannerShown = false
        inlinePanel = false
        Log.info("danmaku", "loaded \(list.count) comments for \(title)")
    }

    public func runSearch() {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        searchError = nil
        let src = source
        Task { @MainActor in
            defer { searching = false }
            do {
                results = try await DanmakuRelay.search(q, episode: nil, src)
                if results.isEmpty { searchError = "没有找到「\(q)」，换个名字试试（中文名、日文名或罗马音）" }
            } catch {
                searchError = error.localizedDescription
            }
        }
    }

    /// The user picked an episode of a search result: load it, and remember the anime for this work.
    public func choose(anime: DanmakuRelay.Anime, episode: DanmakuRelay.Episode) {
        if let target, let item {
            WorkStore.shared.ensure(item)
            let own = WorkStore.shared.settingKeys(for: item, perSeason: true, legacy: target.key).first
            DanmakuMatches.save(own ?? target.key, anime: anime.id, source)
        }
        generation += 1
        let gen = generation
        status = .loading
        Task { @MainActor in
            do { try await fetch(episode.id, title: "\(anime.title) · \(episode.title)", gen: gen) } catch {
                if gen == generation { status = .failed(error.localizedDescription) }
            }
        }
    }

    func setComments(_ list: [DanmakuComment]) {
        original = list
        replaced = nil
        loaded &+= 1
        comments = shown(list)
        resetToken &+= 1
    }

    private func shown(_ list: [DanmakuComment]) -> [DanmakuComment] {
        var list = list
        if let replaced {
            list = list.map { c in
                guard let words = replaced[c.text] else { return c }
                return DanmakuComment(id: c.id, time: c.time, mode: c.mode, color: c.color, text: words)
            }
        }
        return DanmakuS2T.isOn ? DanmakuS2T.convert(list) : list
    }

    /// 弹幕繁转简 switched: convert (or restore) what is loaded, and redraw what is on screen.
    func refreshConversion() {
        guard !original.isEmpty else { return }
        comments = shown(original)
        resetToken &+= 1
    }

    public var statusLine: String {
        switch status {
        case .idle: "未开始"
        case .off: "已关闭"
        case .loading: "正在匹配弹幕…"
        case .loaded(let n, let title): "\(n) 条 · \(title)"
        case .notMatched(let q): "没有自动匹配到「\(q)」"
        case .failed(let m): m
        }
    }

    public var hasProblem: Bool {
        switch status {
        case .notMatched, .failed: true
        default: false
        }
    }

    /// What the player plays, as the match needs it (v1 `ArohaVideoLayer.target`).
    static func target(for request: PlaybackRequest) -> DanmakuTarget? {
        guard let item = request.item else { return nil }
        let server = item.ref.serverId
        switch item.kind {
        case .episode:
            guard let series = item.seriesTitle, !series.isEmpty else { return nil }
            let season = item.parentIndex ?? 1
            return DanmakuTarget(key: "\(server):\(item.seriesId ?? series)#\(season)", series: series, original: nil,
                                 season: season, episode: item.index, movie: false)
        case .movie:
            guard !item.title.isEmpty else { return nil }
            return DanmakuTarget(key: "\(server):\(item.ref.itemId)", series: item.title, original: item.originalTitle,
                                 season: 1, episode: nil, movie: true)
        default:
            return nil
        }
    }
}

/// For modules that translate. Not while the comments are hidden: nobody would read them.
public extension DanmakuStore {
    func texts() -> [(text: String, count: Int)] {
        guard enabled else { return [] }
        var places: [String: Int] = [:]
        var found: [(text: String, count: Int)] = []
        for comment in original {
            if let place = places[comment.text] { found[place].count += 1 } else {
                places[comment.text] = found.count
                found.append((comment.text, 1))
            }
        }
        return found
    }

    /// What is on screen flies on in its old words: starting over at every batch would make all of it flicker.
    func replace(_ words: [String: String]?) {
        replaced = words
        comments = shown(original)
    }
}

/// 弹幕繁转简: ICU's Traditional → Simplified transform (about 3 µs a comment), applied while its plugin is on.
@MainActor
public enum DanmakuS2T {
    static let pluginId = "aroha.danmaku-s2t"
    /// Set by the 繁转简 plugin's activate / deactivate (the host still lists it as active inside `deactivate`).
    static var isOn = false

    private static let transform = StringTransform("Hant-Hans")

    nonisolated static func convert(_ text: String) -> String {
        text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
    }

    static func convert(_ list: [DanmakuComment]) -> [DanmakuComment] {
        list.map { c in
            guard let s = c.text.applyingTransform(transform, reverse: false), s != c.text else { return c }
            return DanmakuComment(id: c.id, time: c.time, mode: c.mode, color: c.color, text: s)
        }
    }

    public static func set(_ on: Bool) {
        isOn = on
        DanmakuStore.shared.refreshConversion()
    }
}
