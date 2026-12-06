#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Libmpv
import Observation
import UniformTypeIdentifiers

struct ArohaScreenshotItem: Identifiable, Sendable {
    let id: UUID
    let fileURL: URL
    let cgImage: CGImage
    let titleLabel: String
    let timeLabel: String
    var watermark: Bool
    var watermarkStyle: String
}

/// What the controls and the debug HUD show of Aroha's quality chain; written on the main actor only.
@MainActor @Observable
final class ArohaPlayerState {
    static let shared = ArohaPlayerState()

    private struct ShowPreset: Codable {
        var tier: String
        var interpolation: Bool
        var interpToDisplay: Bool
    }

    private static let globalTierKey = "aroha.tier"
    private static let globalInterpKey = "aroha.interp3"
    private static let globalDisplayKey = "aroha.interpDisplay"
    private static let showMemoryKey = "aroha.showMemory"
    private static let subScaleKey = "aroha.sub.scale"
    private static let subPosKey = "aroha.sub.pos"
    private static let subBorderKey = "aroha.sub.border"
    private static let subColorKey = "aroha.sub.color"
    private static let subFontKey = "aroha.sub.font"
    private static let subCustomizedKey = "aroha.sub.customized"
    private static let autoSkipKey = "aroha.autoSkip"
    private static let shotWatermarkKey = "aroha.shot.watermark"
    private static let shotWatermarkStyleKey = "aroha.shot.watermarkStyle"
    private static let shotIncludeSubsKey = "aroha.shot.includeSubs"

    private var suppressPresetSave = false
    private var suppressSubSave = false
    private(set) var currentShowKey: String?
    private(set) var hasShowOverride = false

    // Choices (persisted globally when no show is bound, and per-show while watching an anime).
    var tier: String = UserDefaults.standard.string(forKey: ArohaPlayerState.globalTierKey) ?? "auto" {
        didSet {
            if !suppressPresetSave { persistChoice() }
            ArohaPlayback.shared.choicesChanged()
        }
    }
    var interpolation: Bool = UserDefaults.standard.object(forKey: ArohaPlayerState.globalInterpKey) as? Bool ?? true {
        didSet {
            if !suppressPresetSave { persistChoice() }
            ArohaPlayback.shared.choicesChanged()
        }
    }
    var interpToDisplay: Bool = UserDefaults.standard.bool(forKey: ArohaPlayerState.globalDisplayKey) {
        didSet {
            if !suppressPresetSave { persistChoice() }
            ArohaPlayback.shared.choicesChanged()
        }
    }
    /// The look on top of the clarity recipe (`ArohaFilters`), global rather than per show.
    var filter: String = UserDefaults.standard.string(forKey: "aroha.filter") ?? "none" {
        didSet {
            UserDefaults.standard.set(filter, forKey: "aroha.filter")
            ArohaPlayback.shared.choicesChanged()
        }
    }
    /// The filter that is actually on: none while comparing, with the module off, or for a style filter without 更多滤镜.
    var activeFilter: ArohaFilter? {
        guard !compare, ArohaModule.quality.isOn, let f = ArohaFilters.named(filter), f.shader != nil else { return nil }
        if f.style && !ArohaModule.moreFilters.isOn { return nil }
        return f
    }
    /// A/B: the untouched picture (no shaders, no interpolation) while on.
    var compare = false {
        didSet { ArohaPlayback.shared.choicesChanged() }
    }
    var debugHud: Bool = UserDefaults.standard.bool(forKey: "aroha.hud") {
        didSet { UserDefaults.standard.set(debugHud, forKey: "aroha.hud") }
    }

    // Subtitle appearance overrides (persisted & debounced).
    var hasCustomSubStyle: Bool = UserDefaults.standard.bool(forKey: ArohaPlayerState.subCustomizedKey)
    var subScale: Double = min(1.5, max(0.7, UserDefaults.standard.object(forKey: ArohaPlayerState.subScaleKey) as? Double ?? 1.0)) {
        didSet {
            let clamped = min(1.5, max(0.7, subScale))
            if clamped != subScale { subScale = clamped; return }
            UserDefaults.standard.set(subScale, forKey: Self.subScaleKey)
            if !suppressSubSave { markSubCustomizedAndApply() }
        }
    }
    var subPos: Double = min(100.0, max(75.0, UserDefaults.standard.object(forKey: ArohaPlayerState.subPosKey) as? Double ?? 100.0)) {
        didSet {
            let clamped = min(100.0, max(75.0, subPos))
            if clamped != subPos { subPos = clamped; return }
            UserDefaults.standard.set(subPos, forKey: Self.subPosKey)
            if !suppressSubSave { markSubCustomizedAndApply() }
        }
    }
    var subBorderSize: Double = min(5.0, max(0.0, UserDefaults.standard.object(forKey: ArohaPlayerState.subBorderKey) as? Double ?? 3.0)) {
        didSet {
            let clamped = min(5.0, max(0.0, subBorderSize))
            if clamped != subBorderSize { subBorderSize = clamped; return }
            UserDefaults.standard.set(subBorderSize, forKey: Self.subBorderKey)
            if !suppressSubSave { markSubCustomizedAndApply() }
        }
    }
    var subColor: String = UserDefaults.standard.string(forKey: ArohaPlayerState.subColorKey) ?? "#FFFFFFFF" {
        didSet {
            UserDefaults.standard.set(subColor, forKey: Self.subColorKey)
            if !suppressSubSave { markSubCustomizedAndApply() }
        }
    }
    var subFont: String = UserDefaults.standard.string(forKey: ArohaPlayerState.subFontKey) ?? "" {
        didSet {
            UserDefaults.standard.set(subFont, forKey: Self.subFontKey)
            if !suppressSubSave { markSubCustomizedAndApply() }
        }
    }
    var subtitleLayoutOpen = false

    // OP/ED auto-skip player toggle & per-segment cancel state.
    var autoSkipEnabled: Bool = UserDefaults.standard.bool(forKey: ArohaPlayerState.autoSkipKey) {
        didSet { UserDefaults.standard.set(autoSkipEnabled, forKey: Self.autoSkipKey) }
    }
    var dismissedSkipKey: String?

    // Screenshot preferences & transient preview card.
    var shotWatermark: Bool = UserDefaults.standard.object(forKey: ArohaPlayerState.shotWatermarkKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(shotWatermark, forKey: Self.shotWatermarkKey) }
    }
    var shotWatermarkStyle: String = UserDefaults.standard.string(forKey: ArohaPlayerState.shotWatermarkStyleKey) ?? "corner" {
        didSet { UserDefaults.standard.set(shotWatermarkStyle, forKey: Self.shotWatermarkStyleKey) }
    }
    var shotIncludeSubs: Bool = UserDefaults.standard.object(forKey: ArohaPlayerState.shotIncludeSubsKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(shotIncludeSubs, forKey: Self.shotIncludeSubsKey) }
    }
    var screenshotFlash = false
    var currentScreenshot: ArohaScreenshotItem?
    var screenshotTitle = ""

    private func markSubCustomizedAndApply() {
        hasCustomSubStyle = true
        UserDefaults.standard.set(true, forKey: Self.subCustomizedKey)
        ArohaPlayback.shared.applySubtitleOverrides()
    }

    var hasAnySubtitleOverride: Bool {
        abs(subScale - 1.0) >= 0.01
            || abs(subPos - 100.0) >= 0.5
            || abs(subBorderSize - 3.0) >= 0.1
            || subColor != "#FFFFFFFF"
            || !subFont.isEmpty
    }

    func resetSubtitleLayout() {
        suppressSubSave = true
        subScale = 1.0
        subPos = 100.0
        subBorderSize = 3.0
        subColor = "#FFFFFFFF"
        subFont = ""
        hasCustomSubStyle = false
        UserDefaults.standard.set(false, forKey: Self.subCustomizedKey)
        suppressSubSave = false
        ArohaPlayback.shared.applySubtitleOverrides(forceReset: true)
    }

    /// Binds per-show recipe & interpolation memory for the active series/movie; nil restores global defaults.
    func bindShow(key: String?) {
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (trimmed?.isEmpty == false) ? trimmed : nil
        guard normalized != currentShowKey else { return }
        currentShowKey = normalized

        let map = Self.loadShowMemory()
        suppressPresetSave = true
        if let normalized, let saved = map[normalized] {
            tier = saved.tier
            interpolation = saved.interpolation
            interpToDisplay = saved.interpToDisplay
            hasShowOverride = true
        } else {
            tier = UserDefaults.standard.string(forKey: Self.globalTierKey) ?? "auto"
            interpolation = UserDefaults.standard.object(forKey: Self.globalInterpKey) as? Bool ?? true
            interpToDisplay = UserDefaults.standard.bool(forKey: Self.globalDisplayKey)
            hasShowOverride = false
        }
        suppressPresetSave = false
        ArohaPlayback.shared.choicesChanged()
    }

    func resetShowOverride() {
        guard let key = currentShowKey else { return }
        var map = Self.loadShowMemory()
        map.removeValue(forKey: key)
        Self.saveShowMemory(map)
        hasShowOverride = false
        suppressPresetSave = true
        tier = UserDefaults.standard.string(forKey: Self.globalTierKey) ?? "auto"
        interpolation = UserDefaults.standard.object(forKey: Self.globalInterpKey) as? Bool ?? true
        interpToDisplay = UserDefaults.standard.bool(forKey: Self.globalDisplayKey)
        suppressPresetSave = false
        ArohaPlayback.shared.choicesChanged()
    }

    private func persistChoice() {
        if let key = currentShowKey {
            var map = Self.loadShowMemory()
            map[key] = ShowPreset(tier: tier, interpolation: interpolation, interpToDisplay: interpToDisplay)
            Self.saveShowMemory(map)
            hasShowOverride = true
        } else {
            UserDefaults.standard.set(tier, forKey: Self.globalTierKey)
            UserDefaults.standard.set(interpolation, forKey: Self.globalInterpKey)
            UserDefaults.standard.set(interpToDisplay, forKey: Self.globalDisplayKey)
        }
    }

    private static func loadShowMemory() -> [String: ShowPreset] {
        guard let data = UserDefaults.standard.data(forKey: showMemoryKey),
              let decoded = try? JSONDecoder().decode([String: ShowPreset].self, from: data) else { return [:] }
        return decoded
    }

    private static func saveShowMemory(_ map: [String: ShowPreset]) {
        if let data = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(data, forKey: showMemoryKey)
        }
    }

    // What runs.
    var recipe: ArohaRecipe?
    var recipeReason = ""
    var interpTarget: Double?
    var interpNote = ""
    /// Set while a speed above 1× has the clarity recipe paused (`ArohaPlayback.apply`).
    var speedBypassNote = ""
    var isPreInterpolated = false
    var source: ArohaSource?
    var displayFps: Double = 0
    var predictedLoad: Double = 0
    var stats = ArohaStats()
    var toast: String?
    var toastSerial = 0

    func show(_ text: String) {
        toast = text
        toastSerial += 1
        let serial = toastSerial
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            if self.toastSerial == serial { self.toast = nil }
        }
    }

    var tierLabel: String {
        if compare { return "原画对比" }
        if tier == "plezy" { return "手动着色器" }
        let name = recipe?.label ?? ArohaRecipes.named(tier)?.label ?? "自动"
        return tier == "auto" ? "自动 · \(name)" : name
    }

    var effectiveFpsLabel: String {
        if isPreInterpolated {
            let fps = Int((source?.fps ?? 60).rounded())
            return "预补帧 \(fps)fps"
        }
        if let target = interpTarget, !compare {
            return "\(Int(target.rounded()))fps"
        }
        let base = source?.fps ?? 23.976
        return "\(Int(base.rounded()))fps"
    }

    var qualityPillLabel: String {
        if compare { return "原画对比中" }
        if isPreInterpolated { return "预补帧 · \(tier == "auto" ? (recipe?.label ?? "原画") : (recipe?.label ?? "画质"))" }
        if let s = source, s.isAbove1080p || s.hdr, tier == "auto" {
            return "原画 · \(effectiveFpsLabel)"
        }
        let head = tier == "auto" ? "自动" : (recipe?.label ?? ArohaRecipes.named(tier)?.label ?? "画质")
        return "\(head) · \(effectiveFpsLabel)"
    }

    /// Concise live explanation for the quality popover.
    var liveExplanation: String {
        var text = clarityExplanation
        if let f = activeFilter { text += "滤镜「\(f.label)」。" }
        if !speedBypassNote.isEmpty && !compare { text += "\n" + speedBypassNote }
        return text
    }

    private var clarityExplanation: String {
        if compare {
            return "原画对比中，已暂停滤镜与补帧（按 C 切回）。"
        }
        guard let s = source else {
            return "正在读取片源信息…"
        }
        if isPreInterpolated {
            let activeName = recipe?.label ?? "原画"
            return "正在播放离线预补帧缓存（\(Int(s.fps.rounded()))fps），已跳过实时补帧；画面增强为「\(activeName)」。"
        }
        if s.isAbove1080p || s.hdr {
            let tag = s.hdr ? "HDR" : "\(s.height)p"
            return "\(tag) 片源已启用「\(recipe?.label ?? "原画")」，4K / HDR 暂不支持实时补帧。"
        }
        let activeName = recipe?.label ?? "原画"
        let prefix = tier == "auto" ? "推荐「\(activeName)」" : "手动「\(activeName)」"
        if let target = interpTarget {
            let out = Int(target.rounded())
            let mode = ArohaBudget.isLowLatency(source: s, outFps: target) ? "2× 流畅" : "跟随屏幕"
            return "\(prefix) · \(mode)补帧至 \(out)fps。"
        }
        return "\(prefix) · \(interpNote.isEmpty ? "原帧输出" : interpNote)。"
    }
}

struct ArohaStats: Equatable, Sendable {
    var delayed10s = 0
    var dropped10s = 0
    var totalDropped = 0
    var actualFps: Double = 0
    var interpMs: Double = 0
    var interpMode = ""
    var synthesized = 0
    var shaderPasses = 0
    var vo = ""
    var hwdec = ""
    var thermalStateRaw: Int = ProcessInfo.ThermalState.nominal.rawValue

    var thermalState: ProcessInfo.ThermalState {
        ProcessInfo.ThermalState(rawValue: thermalStateRaw) ?? .nominal
    }

    var thermalLabel: String {
        switch thermalState {
        case .nominal: return "nominal · 正常"
        case .fair: return "fair · 温热"
        case .serious: return "serious · 降频"
        case .critical: return "critical · 过热"
        @unknown default: return "unknown"
        }
    }
}

/// Aroha's side of the player (macOS): one mpv client of the playback's handle, polled non-blockingly on its own queue.
/// Faithfully applies the chosen (or lookup-table) shader recipe, VideoToolbox interpolation, debounced subtitle styles,
/// and CoreGraphics screenshot capture + watermarking.
final class ArohaPlayback: @unchecked Sendable {
    static let shared = ArohaPlayback()

    private let queue = DispatchQueue(label: "win.aroha.player", qos: .userInitiated)
    private let lock = NSLock()
    private let clientLock = NSLock()

    // Guarded by `lock`.
    private weak var engine: MpvPlayerEngine?
    private var client: OpaquePointer?
    private var plezyShaders: [String] = []
    private var arohaShaders: [String]?
    private var rawShotCache: (id: UUID, cg: CGImage, title: String, time: String, url: URL)?

    // Confined to `queue`.
    private var timer: DispatchSourceTimer?
    private var fileKey = ""
    private var currentPath = ""
    private var appliedVf = ""
    private var appliedShaders: [String]?
    private var history: [(t: Double, delayed: Int, dropped: Int)] = []
    private var choices = Choices()
    private var subScale = 1.0
    private var subPos = 100.0
    private var subBorderSize = 3.0
    private var subColor = "#FFFFFFFF"
    private var subFont = ""
    private var subCustomized = false
    private var subDebounce: DispatchWorkItem?
    private var lastSource: ArohaSource?
    private var cachedMainDisplayFps = 60.0

    struct Choices: Equatable, Sendable { var tier = "auto"; var interp = true; var toDisplay = false; var compare = false; var qualityEnabled = true; var filterShader: String? = nil }

    /// The playback clock the danmaku layer follows: mpv's `time-pos` as last read (5 Hz interpolated smoothly) and when.
    struct Clock: Sendable { var position: Double = 0; var paused = true; var speed = 1.0; var at: Double = 0; var live = false; var duration: Double = 0 }
    private var clockValue = Clock()
    private var ticks = 0

    func clock() -> Clock {
        lock.lock()
        defer { lock.unlock() }
        var c = clockValue
        if c.live && !c.paused {
            c.position += (ProcessInfo.processInfo.systemUptime - c.at) * c.speed
        }
        return c
    }

    func seek(to seconds: Double) {
        queue.async { [self] in commandAsync(["seek", String(format: "%.3f", seconds), "absolute+exact"]) }
    }

    // MARK: Engine hooks

    func attach(engine: MpvPlayerEngine, client: OpaquePointer?) {
        clientLock.lock()
        if let old = self.client { mpv_destroy(old) }
        self.client = client
        clientLock.unlock()
        lock.lock()
        self.engine = engine
        lock.unlock()
        Task { @MainActor in
            self.choicesChanged()
            self.applySubtitleOverrides()
        }
        queue.async { [self] in
            fileKey = ""
            currentPath = ""
            appliedVf = ""
            appliedShaders = nil
            history = []
            startTimer()
        }
    }

    func detach(engine: MpvPlayerEngine) {
        lock.lock()
        guard self.engine === engine || self.engine == nil else { lock.unlock(); return }
        self.engine = nil
        rawShotCache = nil
        lock.unlock()
        clientLock.lock()
        if let client { mpv_destroy(client) }
        self.client = nil
        clientLock.unlock()
        Task { @MainActor in
            ArohaPlayerState.shared.bindShow(key: nil)
            ArohaPlayerState.shared.currentScreenshot = nil
            ArohaPlayerState.shared.dismissedSkipKey = nil
        }
        queue.async { [self] in
            subDebounce?.cancel()
            subDebounce = nil
            timer?.cancel()
            timer = nil
            lock.lock()
            clockValue = Clock()
            lock.unlock()
        }
    }

    /// Plezy's shader preset goes through here: Aroha's recipe replaces it unless the tier is "plezy".
    func shaderPaths(plezy: [String]) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        plezyShaders = plezy
        return arohaShaders ?? plezy
    }

    @MainActor func choicesChanged() {
        let s = ArohaPlayerState.shared
        let c = Choices(tier: s.tier, interp: s.interpolation, toDisplay: s.interpToDisplay, compare: s.compare,
                        qualityEnabled: ArohaModule.quality.isOn, filterShader: s.activeFilter?.shader)
        let screenFps = Double(NSScreen.main?.maximumFramesPerSecond ?? 60)
        queue.async { [self] in
            cachedMainDisplayFps = screenFps
            choices = c
            apply(force: true)
        }
    }

    @MainActor func applySubtitleOverrides(forceReset: Bool = false) {
        let s = ArohaPlayerState.shared
        let scale = s.subScale
        let pos = s.subPos
        let border = s.subBorderSize
        let color = s.subColor
        let font = s.subFont
        let customized = s.hasCustomSubStyle || forceReset
        queue.async { [self] in
            subScale = scale
            subPos = pos
            subBorderSize = border
            subColor = color
            subFont = font
            subCustomized = s.hasCustomSubStyle
            subDebounce?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.pushSubtitleProperties(includeStyle: customized)
            }
            subDebounce = work
            queue.asyncAfter(deadline: .now() + .milliseconds(60), execute: work)
        }
    }

    private func pushSubtitleProperties(includeStyle: Bool) {
        setPropertyAsync("sub-scale", subScale)
        setPropertyAsync("sub-pos", subPos)
        guard includeStyle else { return }
        setPropertyAsync("sub-outline-size", subBorderSize)
        setPropertyAsync("sub-color", subColor)
        setPropertyAsync("sub-font", subFont.isEmpty ? "sans-serif" : subFont)
    }

    // MARK: Screenshot Capture & Watermark

    @MainActor func captureScreenshot() {
        lock.lock()
        let engine = self.engine
        lock.unlock()
        guard let engine else {
            ArohaPlayerState.shared.show("播放器未就绪，无法截图")
            return
        }
        let state = ArohaPlayerState.shared
        let includeSubs = state.shotIncludeSubs
        let watermark = state.shotWatermark
        let watermarkStyle = state.shotWatermarkStyle
        let title = state.screenshotTitle.isEmpty ? "Aroha" : state.screenshotTitle
        let clockPos = clock().position
        let timeLabel = Self.formatTimecode(clockPos)

        state.screenshotFlash = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            ArohaPlayerState.shared.screenshotFlash = false
        }

        engine.captureArohaRawImage(includeSubtitles: includeSubs) { [weak self] rawImage in
            guard let self else { return }
            guard let rawImage else {
                Task { @MainActor in
                    ArohaPlayerState.shared.show("截图失败：当前画面尚未就绪")
                }
                return
            }
            let rendered = Self.renderScreenshot(rawImage, watermark: watermark, style: watermarkStyle, title: title, timeLabel: timeLabel)
            let url = Self.nextScreenshotURL(title: title)
            guard Self.writePNG(rendered, to: url) else {
                Task { @MainActor in
                    ArohaPlayerState.shared.show("保存截图到 图片/Aroha 失败")
                }
                return
            }
            let id = UUID()
            self.lock.lock()
            self.rawShotCache = (id, rawImage, title, timeLabel, url)
            self.lock.unlock()
            let item = ArohaScreenshotItem(
                id: id,
                fileURL: url,
                cgImage: rendered,
                titleLabel: title,
                timeLabel: timeLabel,
                watermark: watermark,
                watermarkStyle: watermarkStyle
            )
            Task { @MainActor in
                ArohaPlayerState.shared.currentScreenshot = item
            }
        }
    }

    @MainActor func toggleCurrentScreenshotWatermark() {
        let state = ArohaPlayerState.shared
        state.shotWatermark.toggle()
        let nextWatermark = state.shotWatermark
        let style = state.shotWatermarkStyle
        guard let current = state.currentScreenshot else { return }
        lock.lock()
        let cached = rawShotCache
        lock.unlock()
        guard let cached, cached.id == current.id else { return }
        let rendered = Self.renderScreenshot(cached.cg, watermark: nextWatermark, style: style, title: cached.title, timeLabel: cached.time)
        _ = Self.writePNG(rendered, to: cached.url)
        state.currentScreenshot = ArohaScreenshotItem(
            id: current.id,
            fileURL: cached.url,
            cgImage: rendered,
            titleLabel: cached.title,
            timeLabel: cached.time,
            watermark: nextWatermark,
            watermarkStyle: style
        )
    }

    nonisolated private static func formatTimecode(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    nonisolated private static func nextScreenshotURL(title: String) -> URL {
        let folder = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Pictures/Aroha", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let stamp = formatter.string(from: Date())
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let safeTitle = String(
            title.components(separatedBy: invalid).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(40)
        )
        let stem = safeTitle.isEmpty ? "Aroha" : safeTitle
        var candidate = folder.appendingPathComponent("\(stem)_\(stamp).png")
        var idx = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            idx += 1
            candidate = folder.appendingPathComponent("\(stem)_\(stamp)_\(idx).png")
        }
        return candidate
    }

    nonisolated private static func writePNG(_ image: CGImage, to url: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }

    nonisolated private static func renderScreenshot(
        _ raw: CGImage,
        watermark: Bool,
        style: String,
        title: String,
        timeLabel: String
    ) -> CGImage {
        guard watermark else { return raw }
        let w = raw.width
        let h = raw.height
        guard w > 0, h > 0, let cs = CGColorSpace(name: CGColorSpace.sRGB) else { return raw }

        if style == "frame" {
            let footerH = max(56, Int((Double(h) * 0.068).rounded()))
            let totalH = h + footerH
            guard let ctx = CGContext(
                data: nil, width: w, height: totalH, bitsPerComponent: 8, bytesPerRow: 0,
                space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return raw }
            ctx.setFillColor(red: 0.06, green: 0.06, blue: 0.07, alpha: 1.0)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: totalH))
            ctx.draw(raw, in: CGRect(x: 0, y: footerH, width: w, height: h))

            let pad = CGFloat(footerH) * 0.48
            let logoSize = CGFloat(footerH) * 0.44
            let logoY = (CGFloat(footerH) - logoSize) * 0.5
            drawArohaLogo(in: ctx, origin: CGPoint(x: pad, y: logoY), size: logoSize, color: .white)

            let brandFont = CTFontCreateWithName("SF Pro Display" as CFString, max(13, CGFloat(footerH) * 0.28), nil)
            drawText("Aroha", font: brandFont, color: .white, in: ctx, x: pad + logoSize + 10, centerY: CGFloat(footerH) * 0.5, alignRight: false)

            let meta = "\(title) · \(timeLabel)"
            let metaFont = CTFontCreateWithName("SF Pro Text" as CFString, max(11.5, CGFloat(footerH) * 0.23), nil)
            drawText(meta, font: metaFont, color: NSColor.white.withAlphaComponent(0.72), in: ctx, x: CGFloat(w) - pad, centerY: CGFloat(footerH) * 0.5, alignRight: true)
            return ctx.makeImage() ?? raw
        }

        // Default `"corner"` badge: subtle bottom-right cinema stamp.
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return raw }
        ctx.draw(raw, in: CGRect(x: 0, y: 0, width: w, height: h))

        let scale = max(0.75, min(1.6, CGFloat(h) / 1080.0))
        let fontSize = 15.0 * scale
        let logoSize = 18.0 * scale
        let padX = 14.0 * scale
        let padY = 8.0 * scale
        let margin = 24.0 * scale
        let text = "Aroha · \(title) · \(timeLabel)"
        let font = CTFontCreateWithName("SF Pro Text" as CFString, fontSize, nil)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white.withAlphaComponent(0.94)]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))

        let pillW = padX * 2 + logoSize + 8 * scale + textWidth
        let pillH = max(logoSize, ascent + descent) + padY * 2
        let pillRect = CGRect(x: CGFloat(w) - margin - pillW, y: margin, width: pillW, height: pillH)
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)
        ctx.saveGState()
        ctx.addPath(pillPath)
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 0.46)
        ctx.fillPath()
        ctx.addPath(pillPath)
        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.16)
        ctx.setLineWidth(max(1.0, scale))
        ctx.strokePath()
        ctx.restoreGState()

        let logoY = pillRect.minY + (pillH - logoSize) * 0.5
        drawArohaLogo(in: ctx, origin: CGPoint(x: pillRect.minX + padX, y: logoY), size: logoSize, color: .white)
        ctx.saveGState()
        ctx.textMatrix = .identity
        let baselineY = pillRect.midY - (ascent - descent) * 0.5
        ctx.textPosition = CGPoint(x: pillRect.minX + padX + logoSize + 8 * scale, y: baselineY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
        return ctx.makeImage() ?? raw
    }

    nonisolated private static func drawText(_ text: String, font: CTFont, color: NSColor, in ctx: CGContext, x: CGFloat, centerY: CGFloat, alignRight: Bool) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: alignRight ? (x - width) : x, y: centerY - (ascent - descent) * 0.5)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    /// Vector geometry from `aroha-icon/aroha-menubar-template.svg` (24×24 viewBox).
    nonisolated private static func drawArohaLogo(in ctx: CGContext, origin: CGPoint, size: CGFloat, color: NSColor) {
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y + size)
        ctx.scaleBy(x: size / 24.0, y: -size / 24.0)
        ctx.setFillColor(color.cgColor)
        ctx.setStrokeColor(color.cgColor)

        let p1 = CGMutablePath()
        p1.move(to: CGPoint(x: 4.6, y: 18.8))
        p1.addLine(to: CGPoint(x: 10.1, y: 6.2))
        p1.addCurve(to: CGPoint(x: 12.2, y: 6.0), control1: CGPoint(x: 10.5, y: 5.3), control2: CGPoint(x: 11.7, y: 5.2))
        p1.addLine(to: CGPoint(x: 13.4, y: 7.7))
        p1.addLine(to: CGPoint(x: 8.9, y: 19.0))
        p1.addCurve(to: CGPoint(x: 7.3, y: 20.0), control1: CGPoint(x: 8.6, y: 19.6), control2: CGPoint(x: 8.0, y: 20.0))
        p1.addLine(to: CGPoint(x: 5.6, y: 20.0))
        p1.addCurve(to: CGPoint(x: 4.6, y: 18.8), control1: CGPoint(x: 4.7, y: 20.0), control2: CGPoint(x: 4.2, y: 19.5))
        p1.closeSubpath()
        ctx.addPath(p1)
        ctx.fillPath()

        let p2 = CGMutablePath()
        p2.move(to: CGPoint(x: 12.1, y: 7.0))
        p2.addCurve(to: CGPoint(x: 14.0, y: 7.0), control1: CGPoint(x: 12.5, y: 6.3), control2: CGPoint(x: 13.5, y: 6.3))
        p2.addLine(to: CGPoint(x: 19.6, y: 15.0))
        p2.addCurve(to: CGPoint(x: 19.0, y: 16.9), control1: CGPoint(x: 20.1, y: 15.7), control2: CGPoint(x: 19.8, y: 16.7))
        p2.addLine(to: CGPoint(x: 10.9, y: 19.4))
        p2.addCurve(to: CGPoint(x: 9.8, y: 18.0), control1: CGPoint(x: 10.1, y: 19.7), control2: CGPoint(x: 9.4, y: 18.8))
        p2.addLine(to: CGPoint(x: 11.0, y: 15.5))
        p2.addLine(to: CGPoint(x: 15.7, y: 14.2))
        p2.addLine(to: CGPoint(x: 12.1, y: 9.3))
        p2.closeSubpath()
        ctx.addPath(p2)
        ctx.fillPath()

        let p3 = CGMutablePath()
        p3.move(to: CGPoint(x: 11.8, y: 12.2))
        p3.addLine(to: CGPoint(x: 14.2, y: 13.6))
        p3.addLine(to: CGPoint(x: 11.8, y: 15.0))
        p3.closeSubpath()
        ctx.addPath(p3)
        ctx.fillPath()

        ctx.translateBy(x: 13.2, y: 6.2)
        ctx.rotate(by: 16.0 * .pi / 180.0)
        ctx.setLineWidth(1.35)
        ctx.strokeEllipse(in: CGRect(x: -5.6, y: -1.65, width: 11.2, height: 3.3))
        ctx.restoreGState()
    }

    // MARK: mpv access (queue — strictly non-blocking writes & lightweight property reads)

    private func withClient<T>(_ body: (OpaquePointer) -> T?) -> T? {
        clientLock.lock()
        defer { clientLock.unlock() }
        guard let client else { return nil }
        return body(client)
    }

    private func get(_ name: String) -> String? {
        withClient { c in
            guard let v = mpv_get_property_string(c, name) else { return nil }
            defer { mpv_free(v) }
            return String(cString: v)
        }
    }

    private func getDouble(_ name: String) -> Double? {
        withClient { c in
            var val: Double = 0
            return mpv_get_property(c, name, MPV_FORMAT_DOUBLE, &val) >= 0 ? val : nil
        }
    }

    private func getFlag(_ name: String) -> Bool? {
        withClient { c in
            var flag: Int32 = 0
            return mpv_get_property(c, name, MPV_FORMAT_FLAG, &flag) >= 0 ? (flag != 0) : nil
        }
    }

    private func getInt(_ name: String) -> Int? {
        withClient { c in
            var val: Int64 = 0
            return mpv_get_property(c, name, MPV_FORMAT_INT64, &val) >= 0 ? Int(val) : nil
        }
    }

    private func setPropertyAsync(_ name: String, _ value: String) {
        _ = withClient { c -> Int32? in
            value.withCString { ptr in
                var data: UnsafePointer<CChar>? = ptr
                return mpv_set_property_async(c, 0, name, MPV_FORMAT_STRING, &data)
            }
        }
    }

    private func setPropertyAsync(_ name: String, _ value: Double) {
        _ = withClient { c -> Int32? in
            var val = value
            return mpv_set_property_async(c, 0, name, MPV_FORMAT_DOUBLE, &val)
        }
    }

    private func commandAsync(_ args: [String]) {
        _ = withClient { c -> Int32? in
            let cStrings = args.map { strdup($0) }
            defer { cStrings.forEach { free($0) } }
            var argv: [UnsafePointer<CChar>?] = cStrings.map { UnsafePointer($0) }
            argv.append(nil)
            return mpv_command_async(c, 0, &argv)
        }
    }

    private func startTimer() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.2, repeating: 0.2)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.readClock()
            self.ticks += 1
            if self.ticks % 3 == 0 { self.tick() }
        }
        t.resume()
        timer = t
    }

    #if DEBUG
    private static let testMute = ProcessInfo.processInfo.environment["AROHA_TEST_MUTE"] != nil
    #endif

    /// mpv's `speed`: frames to render per second scale with it, which the clarity recipe's budget has to cover.
    private var playbackSpeed = 1.0

    private func readClock() {
        #if DEBUG
        if Self.testMute, getFlag("mute") != true { setPropertyAsync("mute", "yes") }
        #endif
        let pos = getDouble("time-pos")
        let paused = (getFlag("pause") ?? true) || (getFlag("seeking") ?? false) || (getFlag("paused-for-cache") ?? false)
        let speed = getDouble("speed") ?? 1
        if abs(speed - playbackSpeed) > 0.001 {
            playbackSpeed = speed
            if lastSource != nil { apply(force: false) }
        }
        let duration = ticks % 5 == 0 ? getDouble("duration") : nil
        lock.lock()
        clockValue = Clock(position: pos ?? clockValue.position, paused: paused || pos == nil, speed: speed,
                           at: ProcessInfo.processInfo.systemUptime, live: pos != nil,
                           duration: duration ?? (pos == nil ? 0 : clockValue.duration))
        lock.unlock()
    }

    // MARK: Per file

    private var loadingPath: String?

    private func tick() {
        let current = get("path")
        if current != loadingPath {
            loadingPath = current
            if !fileKey.hasPrefix((current ?? "\u{0}") + "#") {
                Task { @MainActor in
                    let s = ArohaPlayerState.shared
                    s.source = nil
                    s.recipe = nil
                    s.recipeReason = ""
                    s.interpNote = "读取片源中"
                    s.isPreInterpolated = false
                }
            }
        }
        guard let path = current, let w = getInt("video-params/w"), w > 0,
              let h = getInt("video-params/h") else { return }
        currentPath = path
        let key = "\(path)#\(w)x\(h)"
        if key != fileKey {
            fileKey = key
            history = []
            lastSource = readSource(w: w, h: h)
            apply(force: true)
            pushSubtitleProperties(includeStyle: subCustomized)
        } else if subPos < 99.5, let mpvPos = getDouble("sub-pos"), mpvPos > subPos + 0.5 {
            // Keep custom subtitle vertical position when controls hide and MpvPlayerEngine resets sub-pos to 100.
            setPropertyAsync("sub-pos", subPos)
        }
        monitor()
    }

    private func readSource(w: Int, h: Int) -> ArohaSource {
        let fps = getDouble("container-fps") ?? getDouble("estimated-vf-fps") ?? 23.976
        let codec = get("video-codec-name") ?? get("video-format") ?? ""
        let gamma = get("video-params/gamma") ?? ""
        var kbps: Double?
        if let size = getDouble("file-size"), let duration = getDouble("duration"), duration > 60 {
            kbps = size * 8 / duration / 1000
        } else if let b = getDouble("video-bitrate"), b > 0 {
            kbps = b / 1000
        }
        return ArohaSource(width: w, height: h, fps: fps, codec: codec, bitrateKbps: kbps, hdr: gamma == "pq" || gamma == "hlg")
    }

    private func displayFps() -> Double {
        if let fps = getDouble("display-fps"), fps > 1 { return fps }
        return cachedMainDisplayFps > 1 ? cachedMainDisplayFps : 60
    }

    /// Faithfully applies the selected (or lookup-table) recipe and VideoToolbox interpolation without hidden overrides.
    private func apply(force: Bool) {
        guard let source = lastSource else { return }
        let display = displayFps()
        let c = choices
        let budget = ArohaBudget()
        let preInterp = ArohaPreInterp.shared.isPlayingPreInterpolated(path: currentPath)

        var target: Double?
        var note = ""
        if preInterp {
            note = "离线预补帧 · 已启用"
        } else if !c.qualityEnabled {
            note = "画质模块已关闭"
        } else if c.compare {
            note = "原画对比"
        } else if !c.interp {
            note = "原帧输出"
        } else if source.isAbove1080p || source.hdr {
            // Disable both 2× and display-rate live interpolation on 4K/HDR sources.
            note = "4K / HDR 片源暂不支持实时补帧"
        } else if source.fps * 1.05 >= display {
            note = "片源帧率已达屏幕刷新率"
        } else if c.toDisplay {
            target = display
            note = String(format: "跟随屏幕 %.0f → %.0f fps", source.fps, display)
        } else if source.fps > 31 {
            note = "高帧率片源，不再翻倍"
        } else {
            target = source.fps * 2
            note = String(format: "2× 流畅 %.0f → %.0f fps", source.fps, source.fps * 2)
        }

        // Recipe: pure lookup table for "auto", exact selection for manual picks.
        var recipe: ArohaRecipe?
        var reason = ""
        var shaders: [String]?
        if !c.qualityEnabled {
            recipe = ArohaRecipes.named("base")
            reason = "模块已关闭"
            shaders = nil
        } else if c.compare {
            recipe = ArohaRecipes.named("base")
            shaders = []
        } else if c.tier == "plezy" {
            recipe = nil
            shaders = nil
        } else if c.tier == "auto" {
            let pick = ArohaClassifier.pick(source)
            recipe = pick.recipe
            reason = pick.reason
        } else {
            recipe = ArohaRecipes.named(c.tier) ?? ArohaRecipes.named("base")
            reason = "手动"
        }
        // Above 1× the shaders render speed × fps frames a second. A recipe that cannot keep up makes the picture
        // trail the sound (frames enqueued past their display time, then dropped), worst right after a seek; pause it
        // until the speed comes back down.
        var speedBypassNote = ""
        if playbackSpeed > 1.01, c.qualityEnabled, !c.compare, let r = recipe, !r.shaders.isEmpty {
            let renderFps = (target ?? (source.fps > 0 ? source.fps : 23.976)) * playbackSpeed
            let load = budget.shaderCost(r, source) * renderFps / (1000 * budget.C * budget.theta)
            if load > 1 {
                speedBypassNote = String(format: "%g× 倍速下每秒需渲染 %.0f 帧，「%@」跟不上会导致音画不同步，已暂停清晰度增强；回到 1× 自动恢复。",
                                         playbackSpeed, renderFps, r.label)
                recipe = ArohaRecipes.named("base")
                shaders = []
            }
        }
        if let recipe, shaders == nil, c.tier != "plezy", c.qualityEnabled {
            shaders = bundledPaths(recipe.shaders)
        }
        let filterPaths = c.qualityEnabled && !c.compare ? bundledPaths(c.filterShader.map { [$0] } ?? []) : []

        lock.lock()
        if !filterPaths.isEmpty { shaders = (shaders ?? plezyShaders) + filterPaths }
        arohaShaders = shaders
        let plezy = plezyShaders
        let engine = self.engine
        lock.unlock()
        let effective = shaders ?? plezy
        if force || effective != appliedShaders {
            appliedShaders = effective
            engine?.setShaders(paths: plezy)
        }

        let vf = target.map { String(format: "@interp:vtinterp=fps=%.3f", $0) } ?? ""
        if vf != appliedVf {
            let wasEmpty = appliedVf.isEmpty
            if !wasEmpty { commandAsync(["vf", "remove", "@interp"]) }
            if !vf.isEmpty { commandAsync(["vf", "add", vf]) }
            appliedVf = vf
            // Re-lock audio & video PTS immediately after toggling vf mid-playback.
            if let pos = getDouble("time-pos"), pos > 0.5 {
                commandAsync(["seek", "0", "relative+exact"])
            }
        }

        let load = budget.utilization(recipe ?? ArohaRecipes.named("base")!, source, outFps: target)
        let passes = effective.count
        Task { @MainActor in
            let s = ArohaPlayerState.shared
            s.recipe = recipe
            s.recipeReason = reason
            s.interpTarget = target
            s.interpNote = note
            s.speedBypassNote = speedBypassNote
            s.isPreInterpolated = preInterp
            s.source = source
            s.displayFps = display
            s.predictedLoad = load
            s.stats.shaderPasses = passes
        }
    }

    private func bundledPaths(_ files: [String]) -> [String] {
        guard let root = Bundle.main.resourceURL?.appendingPathComponent("shaders") else { return [] }
        return files.map { root.appendingPathComponent($0).path }.filter { FileManager.default.fileExists(atPath: $0) }
    }

    // MARK: Telemetry (observational only)

    private func monitor() {
        let delayed = getInt("vo-delayed-frame-count") ?? 0
        let dropped = getInt("frame-drop-count") ?? 0
        let paused = getFlag("pause") ?? false
        let now = ProcessInfo.processInfo.systemUptime
        if !paused { history.append((now, delayed, dropped)) }
        history.removeAll { now - $0.t > 10 }
        let first = history.first
        let d10 = first.map { max(0, delayed - $0.delayed) } ?? 0
        let f10 = first.map { max(0, dropped - $0.dropped) } ?? 0

        var ms = 0.0, mode = "", synth = 0
        if !appliedVf.isEmpty {
            ms = getDouble("vf-metadata/interp/aroha-ms") ?? 0
            mode = get("vf-metadata/interp/aroha-mode") ?? ""
            synth = getInt("vf-metadata/interp/aroha-synth") ?? 0
        }
        let actualFps = getDouble("estimated-vf-fps") ?? 0
        let vo = get("current-vo") ?? ""
        let hwdec = get("hwdec-current") ?? ""
        let thermal = ProcessInfo.processInfo.thermalState
        let stats = ArohaStats(
            delayed10s: d10, dropped10s: f10, totalDropped: dropped, actualFps: actualFps,
            interpMs: ms, interpMode: mode, synthesized: synth,
            shaderPasses: appliedShaders?.count ?? 0, vo: vo, hwdec: hwdec,
            thermalStateRaw: thermal.rawValue
        )
        Task { @MainActor in
            ArohaPlayerState.shared.stats = stats
        }
    }
}
#endif
