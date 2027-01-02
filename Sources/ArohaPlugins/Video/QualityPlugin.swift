import SwiftUI
import AppKit
import Observation
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK

/// 画质增强 (`aroha.quality`): shader recipes (自动 / 原画 / 老片柔化 / 动漫修复 / 纯净放大), looks, per-anime memory, and
/// VideoToolbox interpolation through the custom mpv's `vtinterp` filter. Port of v1 `ArohaPlayerState` + `ArohaPlayback`.
@MainActor
final class QualityPlugin: BuiltinPlugin {
    static let id = "aroha.quality"
    static let manifest = PluginManifest(
        id: id, name: "Aroha 超分与补帧",
        summary: "Apple Silicon 专用动漫超分与补帧引擎，显著降低功耗并提升清晰度与流畅度",
        symbol: "sparkles.tv", tint: "#4DA3FF", enabledByDefault: false, category: "画质",
        homepageURL: "https://github.com/asashiki/aroha-anime-engine")

    /// The running instance (nil when the module is off).
    static var live: QualityPlugin? { PluginHost.shared.instance(QualityPlugin.self, id: id) }

    let state = QualityState()
    private var context: PluginContext?
    private var keyMonitor: Any?
    private var appliedShaders: [String]?
    private var appliedVf = ""
    private var speed = 1.0
    private var protection = QualityProtection()
    private var monitor: Task<Void, Never>?
    /// Bumped per file so a late async source read for the previous file is dropped.
    private var generation = 0

    init() {}

    func activate(_ context: PluginContext) async {
        self.context = context
        state.setFilters(context.host.videoFilters)
        context.onVideoFiltersChanged { [weak self, weak context] in
            guard let self, let context else { return }
            let previous = self.state.activeFilter
            self.state.setFilters(context.host.videoFilters)
            if previous != self.state.activeFilter { self.apply(force: false) }
        }
        state.onChoicesChanged = { [weak self] in
            guard let self, self.state.source != nil else { return }
            self.protection = QualityProtection()
            self.apply(force: false)
        }
        speed = context.player.speed
        context.onPrepareStart { [weak self] request, info in self?.prepareStart(request: request, info: info) }
        context.onPlayback { [weak self] event in self?.handle(event) }

        context.add(PlayerControl(id: "aroha.quality.button", title: "画面", symbol: "photo", order: 10, isFixed: true) { [state] player in
            QualityButton(state: state, player: player)
        })
        context.add(PlayerMenuEntry(id: "aroha.quality.menu", order: 10) { [weak self] _ in self?.menu() })
        context.add(PlayerOverlay(id: "aroha.quality.hud", layer: .hud, interactive: false) { [state] player in
            QualityHud(state: state, player: player)
        })
        context.add(PlayerOverlay(id: "aroha.quality.compare", layer: .hud, interactive: false) { [state] player in
            QualityCompareOverlay(state: state, player: player)
        })
        addActions(to: context)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handleKey(event) ?? false } ? nil : event
        }

        // Turned on mid-playback: pick up the open file.
        if context.player.isActive {
            if let item = context.player.request?.item { state.bindShow(item) }
            refreshSource()
        }
    }

    /// The same choices as in the menu, so they are remembered for the show in the same way.
    private func addActions(to context: PluginContext) {
        context.add(PlayerAction("upscaling", summary: "打开或关闭超分", parameters: [
            ActionParameter("on", .bool, isRequired: true, help: "true 打开，false 使用原画"),
        ], phrases: [.init("打开超分", ["on": .bool(true)]), .init("关掉超分", ["on": .bool(false)])],
        state: { [state] in .bool(!state.compare && state.tier != "base") }) { [state] arguments in
            let on = arguments["on"]?.bool == true
            state.compare = false
            if on != (state.tier != "base") { state.tier = on ? "auto" : "base" }
            return .object(["on": .bool(on)])
        })
        context.add(PlayerAction("interpolation", summary: "打开或关闭补帧", parameters: [
            ActionParameter("on", .bool, isRequired: true, help: "true 打开，false 使用原帧"),
        ], phrases: [.init("打开补帧", ["on": .bool(true)]), .init("关掉补帧", ["on": .bool(false)])],
        state: { [state] in .bool(!state.compare && state.interpolation) }) { [state] arguments in
            let on = arguments["on"]?.bool == true
            state.compare = false
            if on != state.interpolation { state.setInterpMode(on ? 1 : 0) }
            return .object(["on": .bool(on)])
        })
    }

    func deactivate() {
        monitor?.cancel()
        monitor = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        // Leave the player untouched: no shaders, no interpolation filter.
        guard let player = context?.player else { return }
        if appliedShaders?.isEmpty == false { Self.setShaders([], on: player) }
        if !appliedVf.isEmpty {
            player.command(["vf", "remove", "@interp"])
            Self.resyncFilterChange(on: player)
        }
        appliedShaders = nil
        appliedVf = ""
        state.onChoicesChanged = nil
        context = nil
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard let player = context?.player, player.isActive, let window = event.window, window === player.window else { return false }
        if window.firstResponder is NSText { return false }
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard mods.isEmpty, event.charactersIgnoringModifiers?.lowercased() == "c" else { return false }
        state.compare.toggle()
        player.osdMessage = state.compare ? "原画对比" : "已恢复画质增强"
        return true
    }

    // MARK: Events

    private func prepareStart(request: PlaybackRequest, info: VideoInfo) {
        guard let context, info.width > 0, info.height > 0 else { return }
        generation &+= 1
        let player = context.player
        let fps = info.fps > 0 && info.fps.isFinite ? info.fps : 23.976
        let codec = info.codec ?? request.item?.videoCodec ?? ""
        let kbps: Double?
        if info.fileSize > 0, player.duration > 60 {
            kbps = Double(info.fileSize) * 8 / player.duration / 1000
        } else if player.stats.bitrate > 0 {
            kbps = player.stats.bitrate / 1000
        } else {
            kbps = nil
        }
        let hdr = info.isHDR || (request.item?.isHDR ?? false)
        let display = player.stats.displayFPS > 1 && player.stats.displayFPS.isFinite
            ? player.stats.displayFPS
            : Double(NSScreen.main?.maximumFramesPerSecond ?? 60)
        state.source = QualitySource(width: info.width, height: info.height, fps: fps, codec: codec, bitrateKbps: kbps, hdr: hdr)
        state.displayFps = display
        state.isPreInterpolated = request.url.isFileURL ? PreInterpPaths.isCacheFile(request.url.path) : false
        apply(force: false, resync: false)
    }

    private func handle(_ event: PlaybackEvent) {
        switch event {
        case .willLoad(let request):
            generation &+= 1
            monitor?.cancel()
            monitor = nil
            protection = QualityProtection()
            state.resetForNewFile()
            state.bindShow(request.item)
            if !appliedVf.isEmpty {
                context?.player.command(["vf", "remove", "@interp"])
                appliedVf = ""
            }
            if let item = request.item, let w = item.width, let h = item.height, w > 0, h > 0 {
                let guess = QualitySource(width: w, height: h, fps: 23.976, codec: item.videoCodec ?? "", bitrateKbps: nil, hdr: item.isHDR)
                let plan = QualityPlan.make(source: guess, choices: choices, displayFps: 60, speed: speed, preInterpolated: false)
                applyShaders(QualityShaders.paths(plan.shaders), force: true)
            } else {
                applyShaders([], force: true)
            }
        case .started(_, let info):
            if state.source != nil {
                startMonitor()
            } else {
                refreshSource(info: info)
            }
        case .speedChanged(let value):
            speed = value
            protection = QualityProtection()
            // setSpeed already flushes the audio queue on the AVFoundation output.
            if state.source != nil { apply(force: false, resync: false) }
        case .paused, .seeked:
            protection.settle()
            if monitor == nil, context?.player.phase == .playing {
                if state.source != nil { startMonitor() } else { refreshSource() }
            }
        case .ended:
            generation &+= 1
            monitor?.cancel()
            monitor = nil
        default:
            break
        }
    }

    private func startMonitor() {
        monitor?.cancel()
        monitor = nil
        guard let context else { return }
        let gen = generation
        let player = context.player
        monitor = context.task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.generation == gen else { return }
                await self.samplePlayback(player)
            }
        }
    }

    /// Re-reads the open file (format, bitrate, display, whether it is a pre-interpolated cache) and applies.
    func refreshSource(info: VideoInfo? = nil) {
        guard let context else { return }
        generation &+= 1
        let gen = generation
        context.task { [weak self] in
            guard let self else { return }
            let player = context.player
            let info = info ?? player.video
            var w = info.width, h = info.height
            if w <= 0 || h <= 0 {
                w = Int(await player.property("video-params/w") ?? "") ?? 0
                h = Int(await player.property("video-params/h") ?? "") ?? 0
            }
            guard w > 0, h > 0 else { return }
            var fps = info.fps
            if fps <= 0 { fps = Double(await player.property("container-fps") ?? "") ?? 0 }
            if fps <= 0 { fps = Double(await player.property("estimated-vf-fps") ?? "") ?? 23.976 }
            if !fps.isFinite || fps <= 0 { fps = 23.976 }
            var codec = info.codec ?? ""
            if codec.isEmpty { codec = await player.property("video-codec-name") ?? "" }
            if codec.isEmpty { codec = await player.property("video-format") ?? "" }
            var hdr = info.isHDR
            if !hdr, let gamma = await player.property("video-params/gamma") { hdr = gamma == "pq" || gamma == "hlg" }
            var kbps: Double?
            let duration = player.duration > 0 ? player.duration : (Double(await player.property("duration") ?? "") ?? 0)
            if let size = Double(await player.property("file-size") ?? ""), duration > 60 {
                kbps = size * 8 / duration / 1000
            } else if let b = Double(await player.property("video-bitrate") ?? ""), b > 0 {
                kbps = b / 1000
            }
            var display = Double(await player.property("display-fps") ?? "") ?? 0
            if !display.isFinite || display <= 1 { display = Double(NSScreen.main?.maximumFramesPerSecond ?? 60) }
            let path = await player.property("path") ?? ""
            guard gen == self.generation, self.context != nil else { return }
            self.state.source = QualitySource(width: w, height: h, fps: fps, codec: codec, bitrateKbps: kbps, hdr: hdr)
            self.state.displayFps = display
            self.state.isPreInterpolated = PreInterpPaths.isCacheFile(path)
            self.apply(force: self.appliedShaders == nil, resync: player.requiresFilterSeekResync)
            self.startMonitor()
        }
    }

    private func samplePlayback(_ player: PlayerModel) async {
        guard let source = state.source, player.phase == .playing, !state.compare else {
            protection.settle()
            return
        }
        let hz = player.stats.displayFPS
        if hz.isFinite, hz > 1, abs(hz - state.displayFps) > 0.5 {
            state.displayFps = hz
            protection = QualityProtection()
            apply(force: false)
            return
        }
        let vf = appliedVf
        let late = Int(await player.property("vo-delayed-frame-count") ?? "") ?? 0
        var bypass = false
        if !vf.isEmpty {
            let mode = await player.property("vf-metadata/interp/aroha-mode")
            bypass = mode == "off"
            if mode == "idle" {
                bypass = await player.property("vf-metadata/interp/aroha-reason") == "not-hwdec"
            }
        }
        guard !Task.isCancelled, player.phase == .playing, !state.compare, vf == appliedVf else { return }
        if state.interpUnavailable != bypass { state.interpUnavailable = bypass }
        let stats = player.stats
        if protection.sample(drops: stats.droppedFrames + stats.decoderDroppedFrames, late: late,
                             drift: stats.avsync, sourceFPS: source.fps, target: state.interpUnavailable ? nil : state.interpTarget,
                             hasShaders: state.shaderPasses > 0) {
            Log.info("quality", "playback protection: \(protection.limit)")
            apply(force: false)
        }
    }

    // MARK: Apply

    private var choices: QualityChoices {
        QualityChoices(tier: state.tier, interp: state.interpolation, toDisplay: state.interpToDisplay,
                       compare: state.compare, filterShader: state.activeFilter?.shader)
    }

    /// Faithfully applies the chosen (or lookup-table) recipe + look as `glsl-shaders` and interpolation as `vf`.
    func apply(force: Bool, resync: Bool = true) {
        guard let player = context?.player, let source = state.source else { return }
        let plan = QualityPlan.make(source: source, choices: choices, displayFps: state.displayFps, speed: speed,
                                    preInterpolated: state.isPreInterpolated, limit: protection.limit)
        let paths = QualityShaders.paths(plan.shaders)
        applyShaders(paths, force: force)

        let vf = plan.target.map { fps in
            let grid = String(format: "@interp:vtinterp=fps=%.9f", fps)
            // The cadence lock tolerates rounded PTS on 23.976 fps MKVs. Never force it on FRC.
            return abs(fps - source.fps * 2) < 0.0001 ? grid + ":cadence=2" : grid
        } ?? ""
        if vf != appliedVf {
            state.interpUnavailable = false
            if !appliedVf.isEmpty { player.command(["vf", "remove", "@interp"]) }
            if !vf.isEmpty { player.command(["vf", "add", vf]) }
            appliedVf = vf
            if resync { Self.resyncFilterChange(on: player) }
        }

        state.protecting = protection.limit != .requested
        state.recipe = plan.recipe
        state.recipeReason = plan.reason
        state.interpTarget = plan.target
        state.interpNote = plan.note
        state.speedBypassNote = plan.speedBypassNote
        state.predictedLoad = plan.load
        state.shaderPasses = paths.count
        if plan.shaders.count != paths.count, QualityShaders.root == nil {
            state.interpNote += "（未找到着色器文件夹）"
        }
    }

    private func applyShaders(_ paths: [String], force: Bool) {
        guard let player = context?.player else { return }
        if force || paths != appliedShaders {
            appliedShaders = paths
            Self.setShaders(paths, on: player)
        }
    }

    private static func resyncFilterChange(on player: PlayerModel) {
        if player.isPaused, player.phase == .paused {
            player.command(["seek", "0", "relative+exact"])
        } else if player.requiresFilterSeekResync, !player.isBuffering, player.position > 0.5 {
            player.command(["seek", "0", "relative+exact"])
        }
    }

    /// Never set `glsl-shaders` to "": mpv parses that as a one-element list with an empty path, and the avfoundation
    /// VO then logs "Cannot load shader" (verified with mpv's property API). Clear with `change-list … clr` instead.
    private static func setShaders(_ paths: [String], on player: PlayerModel) {
        Log.info("quality", "glsl-shaders = \(paths.isEmpty ? "(none)" : paths.joined(separator: ":"))")
        if paths.isEmpty {
            player.command(["change-list", "glsl-shaders", "clr", ""])
        } else {
            player.command(["change-list", "glsl-shaders", "set", paths.joined(separator: ":")])
        }
    }

    // MARK: Menu ("…" and right-click)

    private func menu() -> PluginMenuItem {
        let s = state
        var items: [PluginMenuItem] = [
            PluginMenuItem(id: "aroha.quality.tier", title: "画面配方", symbol: "wand.and.stars", kind: .picker(
                options: [("auto", "自动（推荐）")] + QualityRecipes.all.map { ($0.id, $0.label) },
                selected: { s.tier },
                select: { s.compare = false; s.tier = $0 })),
            PluginMenuItem(id: "aroha.quality.interp", title: "补帧", symbol: "film.stack", kind: .picker(
                options: [("0", "关闭（原帧）"), ("1", "双倍流畅"), ("2", "跟随屏幕")],
                selected: { String(s.interpMode) },
                select: { s.compare = false; s.setInterpMode(Int($0) ?? 0) })),
            PluginMenuItem(id: "aroha.quality.filter", title: "滤镜", symbol: "camera.filters", kind: .picker(
                options: s.filters.map { ($0.id, $0.label) },
                selected: { s.activeFilter?.id ?? "none" },
                select: { s.compare = false; s.filter = $0 })),
            .divider("aroha.quality.div"),
            PluginMenuItem(id: "aroha.quality.compare", title: "暂时看原画对比", symbol: "rectangle.split.2x1",
                           shortcut: KeyEquivalent("c"),
                           kind: .toggle(isOn: { s.compare }, set: { s.compare = $0 })),
            PluginMenuItem(id: "aroha.quality.hud", title: "调试 HUD", symbol: "gauge.with.dots.needle.33percent",
                           kind: .toggle(isOn: { s.debugHud }, set: { s.debugHud = $0 })),
        ]
        if s.hasShowOverride {
            items.append(PluginMenuItem(id: "aroha.quality.reset", title: "恢复全局（忘记本番设置）", symbol: "arrow.uturn.backward",
                                        kind: .action { s.resetShowOverride() }))
        }
        return PluginMenuItem(id: "aroha.quality", title: "画面 · \(s.qualityPillLabel)", symbol: "sparkles.tv", kind: .submenu(items))
    }

    // MARK: Per-show key

    /// The key of earlier versions: the series (or the movie itself) on its server; nil for local files and loose
    /// episodes, which have no memory.
    static func showKey(_ item: MediaItem) -> String? {
        if let series = item.seriesId, !series.isEmpty { return "\(item.ref.serverId)/\(series)" }
        switch item.kind {
        case .movie, .video, .musicVideo: return item.id
        default: return nil
        }
    }
}

/// What the controls, menu and HUD show; written on the main actor only. Choices persist through `PluginSettings`:
/// globally when no show is bound, per show while watching an anime (v1 behaviour).
@MainActor @Observable
final class QualityState {
    private struct ShowPreset: Codable {
        var tier: String
        var interpolation: Bool
        var interpToDisplay: Bool
    }

    static var settings: PluginSettings { PluginSettings(pluginId: QualityPlugin.id) }

    @ObservationIgnored var onChoicesChanged: (() -> Void)?
    @ObservationIgnored private var suppressSave = false
    /// The work the memory is written to; nil when none is bound.
    private(set) var currentShowKey: String?
    @ObservationIgnored private var show: MediaItem?
    private(set) var hasShowOverride = false

    var tier: String = QualityState.globalTier {
        didSet { if !suppressSave { persistChoice(); onChoicesChanged?() } }
    }
    var interpolation: Bool = QualityState.globalInterp {
        didSet { if !suppressSave { persistChoice(); onChoicesChanged?() } }
    }
    var interpToDisplay: Bool = QualityState.globalToDisplay {
        didSet { if !suppressSave { persistChoice(); onChoicesChanged?() } }
    }
    /// The look on top of the clarity recipe, global rather than per show.
    var filter: String = QualityState.settings.string("filter") ?? "none" {
        didSet { Self.settings.set("filter", filter); onChoicesChanged?() }
    }
    /// A/B: the untouched picture (no shaders, no interpolation) while on.
    var compare = false {
        didSet { if compare != oldValue { onChoicesChanged?() } }
    }
    var debugHud: Bool = QualityState.settings.bool("hud") {
        didSet { Self.settings.set("hud", debugHud) }
    }

    // What runs.
    var recipe: QualityRecipe?
    var recipeReason = ""
    var interpTarget: Double?
    var interpUnavailable = false
    var interpNote = ""
    var speedBypassNote = ""
    var isPreInterpolated = false
    var source: QualitySource?
    var displayFps: Double = 0
    var predictedLoad: Double = 0
    var shaderPasses = 0
    var protecting = false

    static var globalTier: String { settings.string("tier") ?? "auto" }
    static var globalInterp: Bool { settings.bool("interp", default: true) }
    static var globalToDisplay: Bool { settings.bool("interpDisplay") }

    private(set) var filters = QualityFilters.builtins

    func setFilters(_ installed: [VideoFilter]) {
        filters = QualityFilters.builtins + installed.map {
            QualityFilter(id: $0.id, label: $0.title, note: $0.note, shader: $0.file.path)
        }
    }

    /// Keep the saved choice when its module is temporarily unavailable.
    var activeFilter: QualityFilter? {
        guard !compare else { return nil }
        return filters.first { $0.id == filter && $0.shader != nil }
    }

    var interpMode: Int { !interpolation ? 0 : interpToDisplay ? 2 : 1 }

    func setInterpMode(_ mode: Int) {
        suppressSave = true
        interpolation = mode != 0
        suppressSave = false
        interpToDisplay = mode == 2
    }

    func resetForNewFile() {
        source = nil
        recipe = nil
        recipeReason = ""
        interpTarget = nil
        interpUnavailable = false
        interpNote = "读取片源中"
        protecting = false
        speedBypassNote = ""
        isPreInterpolated = false
    }

    // MARK: Per-show memory

    /// Where a show's memory is looked up: its work first, the key of earlier versions last. A split season has no part
    /// in the old key, which its series still uses.
    private static func showKeys(_ item: MediaItem) -> [String] {
        guard let old = QualityPlugin.showKey(item) else { return [] }
        return WorkStore.shared.settingKeys(for: item, perSeason: false, legacy: old)
    }

    /// Binds per-show recipe & interpolation memory; nil restores global defaults.
    func bindShow(_ item: MediaItem?) {
        let keys = item.map(Self.showKeys) ?? []
        show = keys.isEmpty ? nil : item
        guard keys.first != currentShowKey else { return }
        currentShowKey = keys.first
        let map = Self.loadShowMemory()
        suppressSave = true
        if let saved = keys.lazy.compactMap({ map[$0] }).first {
            tier = saved.tier
            interpolation = saved.interpolation
            interpToDisplay = saved.interpToDisplay
            hasShowOverride = true
        } else {
            loadGlobals()
            hasShowOverride = false
        }
        suppressSave = false
    }

    /// Forgets every key the memory could come back from.
    func resetShowOverride() {
        guard let show else { return }
        var map = Self.loadShowMemory()
        for key in Self.showKeys(show) { map.removeValue(forKey: key) }
        Self.saveShowMemory(map)
        hasShowOverride = false
        suppressSave = true
        loadGlobals()
        suppressSave = false
        onChoicesChanged?()
    }

    /// Global defaults changed elsewhere (Modules centre): follow them unless a show memory is bound.
    func reloadGlobals() {
        guard currentShowKey == nil else { return }
        suppressSave = true
        loadGlobals()
        suppressSave = false
        onChoicesChanged?()
    }

    private func loadGlobals() {
        tier = Self.globalTier
        interpolation = Self.globalInterp
        interpToDisplay = Self.globalToDisplay
    }

    private func persistChoice() {
        if let show {
            WorkStore.shared.ensure(show)
            let keys = Self.showKeys(show)
            var map = Self.loadShowMemory()
            // The old key covered this same show; left in place it would count twice.
            if let old = QualityPlugin.showKey(show), keys.contains(old) { map.removeValue(forKey: old) }
            currentShowKey = keys.first
            if let key = keys.first {
                map[key] = ShowPreset(tier: tier, interpolation: interpolation, interpToDisplay: interpToDisplay)
            }
            Self.saveShowMemory(map)
            hasShowOverride = true
        } else {
            Self.settings.set("tier", tier)
            Self.settings.set("interp", interpolation)
            Self.settings.set("interpDisplay", interpToDisplay)
        }
    }

    static var rememberedShowCount: Int { loadShowMemory().count }
    static func forgetAllShows() { settings.set("showMemory", nil) }

    private static func loadShowMemory() -> [String: ShowPreset] {
        guard let json = settings.string("showMemory"), let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: ShowPreset].self, from: data) else { return [:] }
        return decoded
    }

    private static func saveShowMemory(_ map: [String: ShowPreset]) {
        if let data = try? JSONEncoder().encode(map) { settings.set("showMemory", String(decoding: data, as: UTF8.self)) }
    }

    // MARK: Labels (v1 wording)

    var tierLabel: String {
        if compare { return "原画对比" }
        let name = recipe?.label ?? QualityRecipes.named(tier)?.label ?? "自动"
        return tier == "auto" ? "自动 · \(name)" : name
    }

    /// Resolved source frame rate (falls back to 23.976 before playback metadata arrives).
    var resolvedSourceFps: Double {
        if let fps = source?.fps, fps > 0 { return fps }
        return 23.976
    }

    /// Resolved display refresh rate (falls back to the main screen refresh rate or 60Hz).
    var resolvedDisplayFps: Double {
        if displayFps > 1 { return displayFps }
        return Double(NSScreen.main?.maximumFramesPerSecond ?? 60)
    }

    /// A nil target also means runtime bypass; don't reconstruct one from the preference.
    var resolvedInterpOutputFps: Double? { interpUnavailable ? nil : interpTarget }

    /// Clean FPS transition readout shared by the quality popover and debug HUD (e.g. `24 → 48fps`, `24 → 120fps`).
    var interpFpsReadout: String {
        if isPreInterpolated {
            return source.map { "离线预补帧 · \(Int($0.fps.rounded()))fps" } ?? "离线预补帧"
        }
        if let s = source, s.isAbove1080p || s.hdr { return "4K / HDR 不支持" }
        let srcInt = Int(resolvedSourceFps.rounded())
        if let out = resolvedInterpOutputFps {
            let outInt = Int(out.rounded())
            if outInt > srcInt { return "\(srcInt) → \(outInt)fps" }
        }
        return "\(srcInt)fps"
    }

    var effectiveFpsLabel: String {
        if isPreInterpolated { return "预补帧 \(Int((source?.fps ?? 60).rounded()))fps" }
        if let out = resolvedInterpOutputFps { return "\(Int(out.rounded()))fps" }
        return "\(Int(resolvedSourceFps.rounded()))fps"
    }

    var qualityPillLabel: String {
        if compare { return "原画对比中" }
        if isPreInterpolated { return "预补帧 · \(tier == "auto" ? (recipe?.label ?? "原画") : (recipe?.label ?? "画质"))" }
        if let s = source, s.isAbove1080p || s.hdr, tier == "auto" { return "原画 · \(effectiveFpsLabel)" }
        let head = tier == "auto" ? "自动" : (recipe?.label ?? QualityRecipes.named(tier)?.label ?? "画质")
        return "\(head) · \(effectiveFpsLabel)"
    }

    /// Short label that fits the control bar (full text in the tooltip).
    var shortLabel: String {
        if compare { return "对比" }
        if isPreInterpolated { return "预补帧" }
        if tier == "auto" { return "自动" }
        return recipe?.label ?? QualityRecipes.named(tier)?.label ?? "画质"
    }

    /// Concise live explanation for the quality popover.
    var liveExplanation: String {
        var text = clarityExplanation
        if let f = activeFilter, shaderPasses > 0 { text += "滤镜「\(f.label)」。" }
        if !speedBypassNote.isEmpty && !compare { text += "\n" + speedBypassNote }
        return text
    }

    private var clarityExplanation: String {
        if compare { return "原画对比中，已暂停滤镜与补帧。" }
        guard let s = source else { return "正在读取片源信息…" }
        if isPreInterpolated {
            return "正在播放离线预补帧缓存（\(Int(s.fps.rounded()))fps），已跳过实时补帧；画面增强为「\(recipe?.label ?? "原画")」。"
        }
        if s.isAbove1080p || s.hdr {
            let tag = s.hdr ? "HDR" : "\(s.height)p"
            return "\(tag) 片源已启用「\(recipe?.label ?? "原画")」，4K / HDR 暂不支持实时补帧。"
        }
        let activeName = recipe?.label ?? "原画"
        let prefix = tier == "auto" ? "推荐「\(activeName)」" : "手动「\(activeName)」"
        if interpUnavailable { return "\(prefix) · 当前解码方式不支持补帧。" }
        if let target = interpTarget {
            let mode = abs(target - 2 * s.fps) < 0.0001 ? "2× 流畅" : "跟随屏幕"
            return "\(prefix) · \(mode)补帧至 \(Int(target.rounded()))fps。"
        }
        return "\(prefix) · \(interpNote.isEmpty ? "原帧输出" : interpNote)。"
    }
}
