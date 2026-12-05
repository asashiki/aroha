#if os(macOS)
import AppKit
import Foundation
import Libmpv
import Observation

/// What the controls and the debug HUD show of Aroha's quality chain; written on the main actor only.
@MainActor @Observable
final class ArohaPlayerState {
    static let shared = ArohaPlayerState()

    // Choices (persisted).
    var tier: String = UserDefaults.standard.string(forKey: "aroha.tier") ?? "auto" {
        didSet { UserDefaults.standard.set(tier, forKey: "aroha.tier"); ArohaPlayback.shared.choicesChanged() }
    }
    // Off unless chosen: on an M5, VideoToolbox's FRC at 1080p 24→60 takes ~39 ms a pair and can't keep up (measured
    // 2026-12-06: 44 late frames in 10 s, then the fallback turned it off).
    var interpolation: Bool = UserDefaults.standard.object(forKey: "aroha.interp2") as? Bool ?? false {
        didSet { UserDefaults.standard.set(interpolation, forKey: "aroha.interp2"); ArohaPlayback.shared.choicesChanged() }
    }
    /// A/B: the untouched picture (no shaders, no interpolation) while on.
    var compare = false {
        didSet { ArohaPlayback.shared.choicesChanged() }
    }
    var debugHud: Bool = UserDefaults.standard.bool(forKey: "aroha.hud") {
        didSet { UserDefaults.standard.set(debugHud, forKey: "aroha.hud") }
    }

    // What runs.
    var recipe: ArohaRecipe?
    var recipeReason = ""
    var interpTarget: Double?
    var interpNote = ""
    var source: ArohaSource?
    var displayFps: Double = 0
    var predictedLoad: Double = 0
    var stats = ArohaStats()
    /// A short line the player shows for a moment (tier changed, interpolation turned itself off).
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

    /// The tier's label as the control bar shows it: the recipe auto chose, or the one picked.
    var tierLabel: String {
        if compare { return "原画对比" }
        if tier == "plezy" { return "手动着色器" }
        let name = recipe?.label ?? ArohaRecipes.named(tier)?.label ?? "自动"
        return tier == "auto" ? "自动 · \(name)" : name
    }
}

struct ArohaStats: Equatable, Sendable {
    var delayed10s = 0
    var dropped10s = 0
    var interpMs: Double = 0
    var interpMode = ""
    var synthesized = 0
    var shaderPasses = 0
    var vo = ""
    var hwdec = ""
}

/// Aroha's side of the player (macOS): one mpv client of the playback's handle, polled on its own queue. Decides the
/// quality tier per file (`ArohaClassifier`), runs VideoToolbox interpolation through mpv-build's `vtinterp` filter
/// at the display's refresh rate, and turns interpolation off when frames run late.
final class ArohaPlayback: @unchecked Sendable {
    static let shared = ArohaPlayback()

    private let queue = DispatchQueue(label: "win.aroha.player", qos: .userInitiated)
    /// Guards the shader lists (taken on any thread, the main one too); never held across an mpv call.
    private let lock = NSLock()
    /// Guards `client` across mpv calls; never taken on the main thread.
    private let clientLock = NSLock()

    // Guarded by `lock`.
    private weak var engine: MpvPlayerEngine?
    private var client: OpaquePointer?
    private var plezyShaders: [String] = []
    private var arohaShaders: [String]?

    // Confined to `queue`.
    private var timer: DispatchSourceTimer?
    private var fileKey = ""
    private var appliedVf = ""
    private var appliedShaders: [String]?
    private var interpBlocked: String?
    private var history: [(t: Double, delayed: Int, dropped: Int)] = []
    private var choices = Choices()
    private var lastSource: ArohaSource?
    private var lastDisplayFps = 0.0

    struct Choices: Equatable { var tier = "auto"; var interp = true; var compare = false }

    /// The playback clock the danmaku layer follows: mpv's `time-pos` as last read (10 Hz) and when.
    struct Clock: Sendable { var position: Double = 0; var paused = true; var speed = 1.0; var at: Double = 0; var live = false; var duration: Double = 0 }
    private var clockValue = Clock()
    private var ticks = 0

    /// Where the video is now, extrapolated from the last reading.
    func clock() -> Clock {
        lock.lock()
        defer { lock.unlock() }
        var c = clockValue
        if c.live && !c.paused {
            c.position += (ProcessInfo.processInfo.systemUptime - c.at) * c.speed
        }
        return c
    }

    /// Seeks the playback (the danmaku list's rows).
    func seek(to seconds: Double) {
        queue.async { [self] in command(["seek", String(format: "%.3f", seconds), "absolute+exact"]) }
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
        Task { @MainActor in self.choicesChanged() }
        queue.async { [self] in
            fileKey = ""
            appliedVf = ""
            appliedShaders = nil
            interpBlocked = nil
            history = []
            startTimer()
        }
    }

    func detach(engine: MpvPlayerEngine) {
        lock.lock()
        guard self.engine === engine || self.engine == nil else { lock.unlock(); return }
        self.engine = nil
        lock.unlock()
        // Destroyed before the main handle's mpv_terminate_destroy (the caller), on the caller's queue.
        clientLock.lock()
        if let client { mpv_destroy(client) }
        self.client = nil
        clientLock.unlock()
        queue.async { [self] in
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
        let c = Choices(tier: s.tier, interp: s.interpolation, compare: s.compare)
        queue.async { [self] in
            choices = c
            if !c.interp { interpBlocked = nil }
            apply(force: true)
        }
    }

    // MARK: mpv access (queue)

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

    private func getDouble(_ name: String) -> Double? { get(name).flatMap(Double.init) }

    private func command(_ args: [String]) {
        _ = withClient { c -> Int32? in
            let cStrings = args.map { strdup($0) }
            defer { cStrings.forEach { free($0) } }
            var argv: [UnsafePointer<CChar>?] = cStrings.map { UnsafePointer($0) }
            argv.append(nil)
            return mpv_command(c, &argv)
        }
    }

    private func startTimer() {
        timer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.1, repeating: 0.1)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.readClock()
            self.ticks += 1
            if self.ticks % 5 == 0 { self.tick() }
        }
        t.resume()
        timer = t
    }

    #if DEBUG
    /// Acceptance runs (`AROHA_TEST_MUTE`): playback stays muted so it never sounds over what the owner is doing.
    private static let testMute = ProcessInfo.processInfo.environment["AROHA_TEST_MUTE"] != nil
    #endif

    private func readClock() {
        #if DEBUG
        if Self.testMute, get("mute") != "yes" { command(["set", "mute", "yes"]) }
        #endif
        let pos = getDouble("time-pos")
        let paused = get("pause") != "no" || get("seeking") == "yes" || get("paused-for-cache") == "yes"
        let speed = getDouble("speed") ?? 1
        let duration = ticks % 10 == 0 ? getDouble("duration") : nil
        lock.lock()
        clockValue = Clock(position: pos ?? clockValue.position, paused: paused || pos == nil, speed: speed,
                           at: ProcessInfo.processInfo.systemUptime, live: pos != nil,
                           duration: duration ?? (pos == nil ? 0 : clockValue.duration))
        lock.unlock()
    }

    // MARK: Per file

    private var loadingPath: String?

    private func tick() {
        // A new file is opening: its predecessor's numbers leave the HUD until the new one's are read.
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
                }
            }
        }
        guard let path = current, let w = get("video-params/w").flatMap(Int.init), w > 0,
              let h = get("video-params/h").flatMap(Int.init) else { return }
        let key = "\(path)#\(w)x\(h)"
        if key != fileKey {
            fileKey = key
            interpBlocked = nil
            history = []
            lastSource = readSource(w: w, h: h)
            apply(force: true)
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
        let screens = DispatchQueue.main.sync { NSScreen.main?.maximumFramesPerSecond ?? 60 }
        return Double(screens)
    }

    /// Decides the recipe and interpolation for the current file and writes what changed.
    private func apply(force: Bool) {
        guard let source = lastSource else { return }
        let display = displayFps()
        lastDisplayFps = display
        let c = choices
        let budget = ArohaBudget()

        // Interpolation: up to the display's rate, SDR up to 1080p, a source below the display's rate.
        var target: Double?
        var note = ""
        if c.compare {
            note = "对比原画中"
        } else if !c.interp {
            note = "已关闭"
        } else if let blocked = interpBlocked {
            note = blocked
        } else if source.hdr {
            note = "HDR 片源不补帧"
        } else if source.width > 1920 || source.height > 1080 {
            note = "高于 1080p 不补帧"
        } else if source.fps * 1.05 >= display {
            note = "片源帧率已不低于屏幕"
        } else {
            target = display
            note = String(format: "%.0f → %.0f fps", source.fps, display)
        }

        // Recipe.
        var recipe: ArohaRecipe?
        var reason = ""
        var shaders: [String]?
        if c.compare {
            recipe = ArohaRecipes.named("base")
            shaders = []
        } else if c.tier == "plezy" {
            recipe = nil
            shaders = nil
        } else if c.tier == "auto" {
            let pick = ArohaClassifier.pick(source, budget: budget, outFps: target)
            recipe = pick.recipe
            reason = pick.reason
        } else {
            recipe = ArohaRecipes.named(c.tier) ?? ArohaRecipes.named("base")
            reason = "手动"
        }
        if let recipe, source.is4KOrLarger, !recipe.shaders.isEmpty {
            // CNN shaders at 4K source resolution exceed every Mac's budget.
            reason = "4K 片源，着色器已关闭"
            shaders = []
        } else if let recipe, shaders == nil, c.tier != "plezy" {
            shaders = bundledPaths(recipe.shaders)
        }

        lock.lock()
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
            if !appliedVf.isEmpty { command(["vf", "remove", "@interp"]) }
            if !vf.isEmpty { command(["vf", "add", vf]) }
            appliedVf = vf
        }

        let load = budget.utilization(recipe ?? ArohaRecipes.named("base")!, source, outFps: target)
        let passes = effective.count
        Task { @MainActor in
            let s = ArohaPlayerState.shared
            s.recipe = recipe
            s.recipeReason = reason
            s.interpTarget = target
            s.interpNote = note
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

    // MARK: Fallback

    /// Interpolation that can't keep up is worse than none: ≥ 8 late or dropped frames in 10 s, or the Mac running
    /// hot, turns it off for this file.
    private func monitor() {
        let delayed = get("vo-delayed-frame-count").flatMap(Int.init) ?? 0
        let dropped = get("frame-drop-count").flatMap(Int.init) ?? 0
        let paused = get("pause") == "yes"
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
            synth = get("vf-metadata/interp/aroha-synth").flatMap(Int.init) ?? 0
        }
        let vo = get("current-vo") ?? ""
        let hwdec = get("hwdec-current") ?? ""
        let stats = ArohaStats(delayed10s: d10, dropped10s: f10, interpMs: ms, interpMode: mode, synthesized: synth,
                               shaderPasses: appliedShaders?.count ?? 0, vo: vo, hwdec: hwdec)

        if !appliedVf.isEmpty, interpBlocked == nil, history.count >= 6 {
            let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
            if d10 + f10 >= 8 || hot {
                interpBlocked = hot ? "机器过热，补帧已自动关闭" : "跟不上（10 秒内 \(d10 + f10) 帧迟到），补帧已自动关闭"
                let message = interpBlocked!
                history = []
                apply(force: false)
                Task { @MainActor in ArohaPlayerState.shared.show(message) }
            }
        }
        Task { @MainActor in
            ArohaPlayerState.shared.stats = stats
        }
    }
}
#endif
