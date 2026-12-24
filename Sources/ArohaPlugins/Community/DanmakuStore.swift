import Foundation
import Observation
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK

/// The danmaku of what is playing (v1 `ArohaDanmaku`): match → comments, the panel's state, manual search.
/// Settings live in the plugin's `PluginSettings` (v1's `aroha.dm.*` keys are copied over once).
@MainActor @Observable
final class DanmakuStore {
    static let pluginId = "aroha.danmaku"
    static let shared = DanmakuStore()

    enum Status: Equatable {
        case idle, loading, loaded(count: Int, title: String), notMatched(query: String), failed(String), off
    }

    @ObservationIgnored let settings = PluginSettings(pluginId: DanmakuStore.pluginId)

    // MARK: Settings (opacity, size, area, speed, density, filters; offset per episode)
    var enabled: Bool {
        get { settings.bool("show", default: true) }
        set { settings.set("show", newValue) }
    }
    var opacity: Double {
        get { settings.double("opacity", default: 0.85) }
        set { settings.set("opacity", newValue) }
    }
    var scale: Double {
        get { settings.double("scale", default: 1.0) }
        set { settings.set("scale", newValue) }
    }
    /// Share of the picture's height the comments may use, from the top.
    var area: Double {
        get { settings.double("area", default: 0.5) }
        set { settings.set("area", newValue) }
    }
    /// Seconds a scrolling comment takes to cross the picture.
    var duration: Double {
        get { settings.double("duration", default: 8) }
        set { settings.set("duration", newValue) }
    }
    /// Share of the comments shown (0.1 … 1).
    var density: Double {
        get { settings.double("density", default: 1.0) }
        set { settings.set("density", newValue) }
    }
    var hideTop: Bool {
        get { settings.bool("hideTop") }
        set { settings.set("hideTop", newValue) }
    }
    var hideBottom: Bool {
        get { settings.bool("hideBottom") }
        set { settings.set("hideBottom", newValue) }
    }
    var hideColored: Bool {
        get { settings.bool("hideColored") }
        set { settings.set("hideColored", newValue) }
    }
    /// Keep the bottom band (where subtitles sit) free: full-screen area stops short of it, bottom comments sit above it.
    var avoidSubtitles: Bool {
        get { settings.bool("avoidSubtitles", default: true) }
        set { settings.set("avoidSubtitles", newValue) }
    }
    /// Convert Traditional Chinese danmaku to Simplified Chinese live (merged from standalone 弹幕繁转简).
    var simplifiedChinese: Bool {
        get {
            _ = PluginHost.shared.settingsVersion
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
    var offset: Double = 0

    /// Copies v1's `aroha.dm.*` preferences into the plugin's settings once.
    func migrateV1() {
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
    var status: Status = .idle
    /// What is shown: `original`, or its simplified-Chinese conversion while 弹幕繁转简 is on.
    private(set) var comments: [DanmakuComment] = []
    @ObservationIgnored private var original: [DanmakuComment] = []
    var target: DanmakuTarget?
    @ObservationIgnored private var item: MediaItem?
    var panelOpen = false
    /// The panel over the video (from the banner or the menu, when the controls may be hidden).
    var inlinePanel = false
    /// The not-matched banner over the video, until dismissed or a match.
    var bannerShown = false
    /// Bumped whenever what is on screen must be laid out again (new list, conversion switched).
    private(set) var resetToken = 0
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var source: DanmakuSource = .dandanMirror

    var searchText = ""
    var searching = false
    var results: [DanmakuRelay.Anime] = []
    var searchError: String?

    /// Called as the player's item changes.
    func play(_ request: PlaybackRequest) {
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
        load(t)
    }

    func stop() {
        generation += 1
        target = nil
        setComments([])
        status = .idle
        bannerShown = false
        panelOpen = false
        inlinePanel = false
    }

    /// 重新加载弹幕: match again from scratch.
    func reload() {
        guard let t = target else { return }
        setComments([])
        load(t)
    }

    private func load(_ t: DanmakuTarget) {
        generation += 1
        let gen = generation
        status = .loading
        Task { @MainActor in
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

    func runSearch() {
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
    func choose(anime: DanmakuRelay.Anime, episode: DanmakuRelay.Episode) {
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

    private func setComments(_ list: [DanmakuComment]) {
        original = list
        comments = DanmakuS2T.isOn ? DanmakuS2T.convert(list) : list
        resetToken &+= 1
    }

    /// 弹幕繁转简 switched: convert (or restore) what is loaded, and redraw what is on screen.
    func refreshConversion() {
        guard !original.isEmpty else { return }
        setComments(original)
    }

    var statusLine: String {
        switch status {
        case .idle: "未开始"
        case .off: "已关闭"
        case .loading: "正在匹配弹幕…"
        case .loaded(let n, let title): "\(n) 条 · \(title)"
        case .notMatched(let q): "没有自动匹配到「\(q)」"
        case .failed(let m): m
        }
    }

    var hasProblem: Bool {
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

/// 弹幕繁转简: ICU's Traditional → Simplified transform (about 3 µs a comment), applied while its plugin is on.
@MainActor
enum DanmakuS2T {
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

    static func set(_ on: Bool) {
        isOn = on
        // Only touch the danmaku store when it exists (danmaku on); converting nothing costs nothing.
        if PluginHost.shared.isActive(DanmakuStore.pluginId) { DanmakuStore.shared.refreshConversion() }
    }
}
