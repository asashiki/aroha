import Foundation
import CMpv
import ArohaKit
import Telemetry

/// What to play. `source` is the redacted label shown in HUD/doctor ("file" or "emby:<id>").
public struct PlayRequest: Sendable {
    public var url: String
    public var title: String?
    public var source: String
    public var userAgent: String?
    public var start: Double?
    public init(url: String, title: String? = nil, source: String = "file", userAgent: String? = nil, start: Double? = nil) {
        self.url = url; self.title = title; self.source = source; self.userAgent = userAgent; self.start = start
    }
}

public enum PlayerEvent: Sendable {
    case videoWindow(Bool)               // mpv created / destroyed its Metal window
    case fileLoaded(source: String)
    case pause(Bool)
    case ended(source: String, position: Double, reachedEnd: Bool)
    case fullscreen(Bool)
}

/// The playback kernel: libmpv with vo=gpu-next / gpu-context=macvk rendering into mpv's own Metal window.
/// All libmpv calls happen on `cmd` / `sampler` queues — never on the main thread (see Mpv.swift).
public final class ArohaPlayer: @unchecked Sendable {
    private let mpv: Mpv
    private let cmd = DispatchQueue(label: "aroha.player.cmd", qos: .userInitiated)
    private let sampler = DispatchQueue(label: "aroha.player.sampler", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let macmon = Macmon()
    private var log: FileHandle?

    /// Main-thread callback.
    public var onEvent: ((PlayerEvent) -> Void)?

    // State (guarded by `sampler` queue unless noted)
    private var recipe = Recipes.named("m5")!
    private var compare = false                       // A/B: show the source without CNN shaders
    private var autoRecipe = true                     // recipe = auto (SourceClassifier + budget gate)
    private var autoLabel: String?
    private var displayFps: Double = 60
    private var interpOverSeconds = 0
    private var interpFallbackNote: String?            // set when interpolation was switched off automatically
    /// Interpolation target follows the display: 60 Hz → ×2.5 for 24 fps, 120 Hz → ×5.
    private var interpFactor: Double {
        if let e = ProcessInfo.processInfo.environment["AROHA_INTERP_FPS"], let v = Double(e), source.fps > 0 { return v / source.fps }
        return source.fps > 0 ? (displayFps.rounded() * (abs(source.fps - source.fps.rounded()) > 0.01 ? 1000.0 / 1001.0 : 1)) / source.fps : 2
    }
    private var codec = "", hdr = false, bitrateKbps: Double?, bitrateChecked = false, autoTicks = 0
    private var rifeRequested = false
    private var rifeBypass: String?
    private var rifeReady: String?? = .none           // nil = not checked yet; .some(nil) = ready
    private var current: PlayRequest?
    private var source = BudgetModel.Source(width: 0, height: 0, fps: 0)
    private var anime4kNote: String?
    private var paused = false
    private var playing = false
    private var videoWindow = false
    public private(set) var hudVisible = false

    private var lastGPU: (t: Double, ns: UInt64)?
    private var lastCPU: (t: Double, s: Double)?
    private var history: [(t: Double, delayed: Int, dropped: Int)] = []
    private var rifeHistory: [(t: Double, frames: Int, synth: Int)] = []
    private var lastPassCount = 0
    private var passTick = 0
    private var latest = PerfSnapshot()
    private var lastProgressReport = 0.0

    public init?() {
        // brew's mpv dlopens libvapoursynth-script.dylib by name; point it at brew's VSScript instead.
        if let vs = Rife.vsscript { setenv("VSSCRIPT_PATH", vs, 1) }
        setlocale(LC_NUMERIC, "C")
        guard let m = Mpv() else { return nil }
        mpv = m
        let opts: [(String, String)] = [
            ("vo", "gpu-next"), ("gpu-api", "vulkan"), ("gpu-context", "macvk"),
            ("hwdec", "videotoolbox"), ("ao", "coreaudio"),            // coreaudio: no busy loop after pause
            ("video-sync", "display-resample"), ("interpolation", "no"),
            ("icc-profile-auto", "yes"),
            ("idle", "yes"), ("force-window", "no"), ("keep-open", "no"),
            ("input-default-bindings", "no"), ("input-vo-keyboard", "no"), ("input-media-keys", "no"),
            ("osc", "no"), ("osd-level", "0"), ("terminal", "no"), ("config", "no"),
            ("title", "${media-title}"), ("macos-title-bar-appearance", "darkAqua"),
            // Borderless fullscreen in the current Space: no Space-switch animation (native fs cost 2 delayed
            // frames per toggle in M1 acceptance, this costs ≤ 1) and the HUD child window stays attached.
            ("native-fs", "no"),
            ("geometry", "62%:50%"), ("autofit-larger", "85%x85%"), ("keepaspect-window", "yes"),
            ("cache", "yes"), ("demuxer-max-bytes", "256MiB"), ("network-timeout", "30"),
            ("hr-seek", "yes"), ("screenshot-directory", "~/Desktop"),
            // no built-in Lua scripts: Aroha owns the UI, and idle script threads only cost wakeups
            ("load-stats-overlay", "no"), ("load-console", "no"), ("load-select", "no"), ("load-commands", "no"),
            ("load-positioning", "no"), ("load-auto-profiles", "no"), ("ytdl", "no"),
        ] + Recipes.baseOptions
        for (k, v) in opts { m.option(k, v) }
        guard m.initialize() else { return nil }
        m.requestLog("info")
        for (p, f) in [("pause", MPV_FORMAT_FLAG), ("vo-configured", MPV_FORMAT_FLAG), ("fullscreen", MPV_FORMAT_FLAG)] { m.observe(p, f) }
        m.onEvent = { [weak self] ev in self?.handle(ev) }
        cmd.async {
            m.command("keybind", "CLOSE_WIN", "stop")       // closing the video window stops playback
        }
        let logURL = ArohaPaths.logs.appendingPathComponent("mpv.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        log = try? FileHandle(forWritingTo: logURL)
    }

    // MARK: - Public, non-blocking API (safe from the main thread)

    public func play(_ r: PlayRequest) {
        sampler.async { self.compare = false; self.current = r; self.history.removeAll(); self.rifeHistory.removeAll(); self.lastPassCount = 0 }
        cmd.async {
            if let ua = r.userAgent { self.mpv.set("user-agent", ua) } else { self.mpv.set("user-agent", "Aroha/0.1 (Macintosh; mpv)") }
            var o: [String] = []
            if let t = r.title { o.append("force-media-title=" + Self.q(t)) }
            if let s = r.start, s > 1 { o.append("start=\(Int(s))") }
            self.mpv.command(["loadfile", r.url, "replace", "-1", o.joined(separator: ",")])
            self.mpv.set("pause", "no")
        }
    }

    public func togglePause() { cmd.async { self.mpv.command("cycle", "pause") } }
    public func setPause(_ p: Bool) { cmd.async { self.mpv.set("pause", p ? "yes" : "no") } }
    public func seek(_ s: Double) { cmd.async { self.mpv.command("seek", String(s), "relative+keyframes") } }
    public func toggleFullscreen() { cmd.async { self.mpv.command("cycle", "fullscreen") } }
    public func setFullscreen(_ f: Bool) { cmd.async { self.mpv.set("fullscreen", f ? "yes" : "no") } }
    public func stop() { cmd.async { self.mpv.command("stop") } }
    /// Dev / agent escape hatch: set any mpv property (logged).
    public func setProperty(_ k: String, _ v: String) { cmd.async { Log.info("[aroha] set \(k)=\(v)"); self.mpv.set(k, v) } }
    /// Rendered frame as shown (shaders applied), independent of window stacking.
    public func screenshot(_ path: String) { cmd.async { self.mpv.command("screenshot-to-file", path, "window") } }
    public func windowScale(_ f: Double) { cmd.async { self.mpv.set("window-scale", String(f)) } }
    public func volume(_ d: Int) { cmd.async { self.mpv.command("add", "volume", String(d)) } }
    public func setHUDVisible(_ v: Bool) { sampler.async { self.hudVisible = v; self.updateTimer() } }

    public func setRecipe(_ id: String) -> Bool {
        if id == "auto" { sampler.async { self.autoRecipe = true; self.applyPipeline() }; return true }
        guard let r = Recipes.named(id) else { return false }
        sampler.async { self.autoRecipe = false; self.recipe = r; self.applyPipeline() }
        return true
    }

    /// A/B compare: shaders off until toggled back; recipe / memory untouched. Returns the new state.
    public func toggleCompare() { sampler.async { self.compare.toggle(); self.applyPipeline() } }
    public func setCompare(_ on: Bool) { sampler.async { self.compare = on; self.applyPipeline() } }

    public func setRife(_ on: Bool) {
        sampler.async { self.rifeRequested = on; self.interpFallbackNote = nil; self.interpOverSeconds = 0; self.applyPipeline() }
    }

    /// Pushed on the main thread after every sample (1 Hz while sampling). The HUD uses this — the main
    /// thread must never wait on the sampler (it may be blocked inside libmpv waiting for the VO → main).
    public var onSnapshot: ((PerfSnapshot) -> Void)?

    /// Latest snapshot (call OFF the main thread, e.g. from IPC); while paused / idle a fresh one is taken on demand (no GPU delta then).
    public func snapshot() -> PerfSnapshot {
        var out: PerfSnapshot?
        let done = DispatchSemaphore(value: 0)
        sampler.async {
            if self.timer == nil { self.sample() }
            out = self.latest; done.signal()
        }
        if done.wait(timeout: .now() + 1.5) == .success, let s = out { return s }
        // The sampler is stuck inside libmpv (typically: VO waiting for a display that is off).
        var s = cachedLock.withLock { cached }
        s.stalled = true; s.visible = false
        s.displayAsleep = DisplayState.asleep; s.screenLocked = DisplayState.locked
        return s
    }
    private let cachedLock = NSLock()
    private var cached = PerfSnapshot()

    public func shutdown() {
        macmon.stop()
        cmd.async { self.mpv.command("stop") }      // never block: mpv's VO may need the main thread to close
    }

    // MARK: - Pipeline (recipe + RIFE), evaluated against the current source

    private func applyPipeline() {
        // runs on `sampler`
        if autoRecipe && source.width > 0 { resolveAuto() }
        var shaders = recipe.shaders
        anime4kNote = nil
        if source.is4KOrLarger && recipe.usesAnime4K {
            shaders = []; anime4kNote = "片源 ≥ 4K：Anime4K 已自动关闭（缩小显示无收益，成本约 3 倍）"
        }
        if compare { shaders = [] }
        let dir = ArohaPaths.shaderDir
        if dir == nil && !shaders.isEmpty { anime4kNote = "未找到 shader 目录（运行 scripts/fetch-shaders.sh）"; shaders = [] }
        let list = shaders.map { "\(dir!)/\($0)" }.joined(separator: ":")

        // RIFE gate: honest bypass reasons.
        rifeBypass = nil
        var wantRife = rifeRequested
        if wantRife {
            if case .none = rifeReady { rifeReady = .some(Rife.prepare()) }
            if case .some(let reason?) = rifeReady { rifeBypass = reason; wantRife = false }
            else if source.width > 1920 || source.height > 1088 { rifeBypass = "片源 \(source.width)×\(source.height) 超出系统补帧上限 1920×1080"; wantRife = false }
            else if source.fps > 0 && !Self.isStandardCFR(source.fps) { rifeBypass = String(format: "帧率 %.3f 无法确认为恒定帧率", source.fps); wantRife = false }
        }
        let haveVideo = source.width > 0
        cmd.async {
            self.mpv.set("glsl-shaders", list)
            guard haveVideo else { return }
            let vf = self.mpv.string("vf") ?? ""
            let loaded = vf.contains("vapoursynth")
            if wantRife && !loaded {
                try? FileManager.default.removeItem(atPath: Rife.statsPath)
                self.mpv.set("hwdec", "videotoolbox-copy")          // vf needs frames in system memory
                self.mpv.command("vf", "set", Rife.filterString())
            } else if !wantRife && loaded {
                self.mpv.command("vf", "clr", "")
                self.mpv.set("hwdec", "videotoolbox")
            }
        }
    }

    private func resolveAuto() {
        let theta = (macmon.latest?.hasFans ?? false) ? 1.0 : 0.82
        let interp = rifeRequested && source.width <= 1920 && source.height <= 1088
        let input = SourceClassifier.Input(width: source.width, height: source.height, fps: source.fps,
                                           codec: codec, bitrateKbps: bitrateKbps, hdr: hdr)
        var model = BudgetModel(C: 1.0, theta: theta)
        model.interpFactor = interpFactor
        let (r, label) = SourceClassifier.pick(input, model: model, interp: interp)
        recipe = r; autoLabel = label
    }

    static func isStandardCFR(_ f: Double) -> Bool {
        [23.976, 24, 25, 29.97, 30].contains { abs($0 - f) < 0.02 }
    }

    static func q(_ v: String) -> String { "%\(v.utf8.count)%\(v)" }   // mpv key-value list quoting

    // MARK: - Events

    private func handle(_ ev: UnsafeMutablePointer<mpv_event>) {
        let e = ev.pointee
        switch e.event_id {
        case MPV_EVENT_LOG_MESSAGE:
            let m = e.data.assumingMemoryBound(to: mpv_event_log_message.self).pointee
            let line = "[\(String(cString: m.prefix))] \(String(cString: m.level)): \(String(cString: m.text))"
            log?.write(Data(Self.redact(line).utf8))
        case MPV_EVENT_FILE_LOADED:
            let w = mpv.int("current-tracks/video/demux-w") ?? 0
            let h = mpv.int("current-tracks/video/demux-h") ?? 0
            let fps = mpv.double("container-fps") ?? 0
            let codec = mpv.string("current-tracks/video/codec") ?? ""
            let gamma = mpv.string("current-tracks/video/demux-colormatrix") ?? ""
            let size = mpv.double("file-size"), dur = mpv.double("duration")
            let dfps = mpv.double("display-fps") ?? 0
            let src = sampler.sync { () -> String in
                self.source = .init(width: w, height: h, fps: fps)
                self.codec = codec; self.hdr = gamma.contains("2020")
                self.bitrateKbps = (size != nil && (dur ?? 0) > 0) ? size! * 8 / dur! / 1000 : nil
                self.bitrateChecked = false; self.autoTicks = 0
                if dfps > 20 { self.displayFps = dfps }
                self.interpOverSeconds = 0; self.interpFallbackNote = nil
                self.playing = true
                self.applyPipeline()
                self.updateTimer()
                return self.current?.source ?? "file"
            }
            emit(.fileLoaded(source: src))
        case MPV_EVENT_END_FILE:
            let d = e.data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
            let (src, pos) = sampler.sync { () -> (String, Double) in
                self.playing = false; self.updateTimer()
                return (self.current?.source ?? "file", self.latest.media.position)
            }
            emit(.ended(source: src, position: pos, reachedEnd: d.reason == MPV_END_FILE_REASON_EOF))
        case MPV_EVENT_PROPERTY_CHANGE:
            let p = e.data.assumingMemoryBound(to: mpv_event_property.self).pointee
            let name = String(cString: p.name)
            guard p.format == MPV_FORMAT_FLAG, let raw = p.data else { return }
            let v = raw.assumingMemoryBound(to: Int32.self).pointee != 0
            switch name {
            case "pause": sampler.async { self.paused = v; self.updateTimer() }; emit(.pause(v))
            case "vo-configured": sampler.async { self.videoWindow = v }; emit(.videoWindow(v))
            case "fullscreen": emit(.fullscreen(v))
            default: break
            }
        default: break
        }
    }

    private func emit(_ e: PlayerEvent) { DispatchQueue.main.async { self.onEvent?(e) } }

    static func redact(_ s: String) -> String {
        // Never let tokens / signed CDN query strings reach the log.
        var out = s
        for pat in ["(?i)\\b(api_key|token|x-emby-token|sign|auth_key|t)=[^&\\s\"]+", "https?://[^\\s\"]+\\?[^\\s\"]+"] {
            out = out.replacingOccurrences(of: pat, with: "<redacted>", options: .regularExpression)
        }
        return out
    }

    // MARK: - Sampling (1 Hz while playing & unpaused, or while the HUD is visible)

    private func updateTimer() {
        // on `sampler`
        let want = playing && (!paused || hudVisible)
        if want && timer == nil {
            let t = DispatchSource.makeTimerSource(queue: sampler)
            t.schedule(deadline: .now() + 0.2, repeating: 1.0, leeway: .milliseconds(100))
            t.setEventHandler { [weak self] in self?.sample() }
            t.resume(); timer = t
        } else if !want, let t = timer {
            t.cancel(); timer = nil; lastGPU = nil; lastCPU = nil
        }
        // macmon is a separate process; only run it while frames are actually flowing.
        if playing && !paused { if !macmon.running { macmon.start() } } else { macmon.stop() }
    }

    private func sample() {
        var s = PerfSnapshot()
        let m = mpv
        let now = Date().timeIntervalSince1970
        s.playing = playing
        s.media.title = m.string("media-title") ?? ""
        s.media.source = current?.source ?? ""
        s.media.position = m.double("time-pos") ?? 0
        s.media.duration = m.double("duration") ?? 0
        s.media.paused = paused
        s.media.width = source.width; s.media.height = source.height
        s.media.fullscreen = m.flag("fullscreen") ?? false

        var p = PerfSnapshot.Pipeline()
        p.vo = m.string("current-vo") ?? ""
        p.gpuContext = m.string("current-gpu-context") ?? ""
        p.gpuApi = m.string("gpu-api") ?? ""
        p.hwdec = m.string("hwdec-current") ?? ""
        p.recipe = recipe.id
        p.autoLabel = autoRecipe ? autoLabel : nil
        p.compare = compare
        p.shadersRequested = recipe.shaders.map { ($0 as NSString).lastPathComponent }
        let active = (m.string("glsl-shaders") ?? "").split(separator: ":").map { (String($0) as NSString).lastPathComponent }.filter { !$0.isEmpty }
        p.shadersActive = active.filter { $0.hasSuffix(".glsl") }
        p.anime4kNote = anime4kNote
        p.iccAuto = m.flag("icc-profile-auto") ?? false
        p.videoSync = m.string("video-sync") ?? ""

        // vo-passes: per-pass GPU timings, only fresh while the window is actually presenting.
        var passes: [PerfSnapshot.Pass] = []
        var countSum = 0
        // Reading vo-passes is a synchronous round-trip into the VO thread; AROHA_PASS_EVERY throttles it (seconds).
        passTick += 1
        // Auto recipe: refine once with the demuxer's real video bitrate / transfer function when they show up.
        autoTicks += 1
        if autoRecipe && !bitrateChecked && autoTicks >= 3 {
            bitrateChecked = true
            if let vb = m.double("video-bitrate"), vb > 0 { bitrateKbps = vb / 1000 }
            if let g = m.string("video-params/gamma"), ["pq", "hlg"].contains(g) { hdr = true }
            let before = recipe.id; resolveAuto()
            if recipe.id != before { applyPipeline() }
        }
        let passEvery = Int(ProcessInfo.processInfo.environment["AROHA_PASS_EVERY"] ?? "1") ?? 1
        if passEvery > 0, passTick % passEvery == 0, let vp = m.json("vo-passes") as? [String: Any], let fresh = vp["fresh"] as? [[String: Any]] {
            for f in fresh {
                let desc = (f["desc"] as? String) ?? "?"
                let avg: Double = ((f["avg"] as? NSNumber)?.doubleValue ?? 0) / 1e6
                let peak: Double = ((f["peak"] as? NSNumber)?.doubleValue ?? 0) / 1e6
                passes.append(PerfSnapshot.Pass(desc: desc, avgMs: avg, peakMs: peak))
                // `count` saturates at mpv's ring size (256), so it can't tell fresh from stale; the
                // per-pass `last` timing (ns) changes on every rendered frame instead.
                countSum = countSum &* 31 &+ ((f["last"] as? Int) ?? 0)
            }
        }
        s.passes = passes
        s.passTotalMs = passes.reduce(0) { $0 + $1.avgMs }
        p.anime4kPasses = passes.filter { $0.desc.localizedCaseInsensitiveContains("anime4k") || $0.desc.localizedCaseInsensitiveContains("artcnn") }.count
        s.visible = paused ? (latest.visible) : (countSum != lastPassCount && !passes.isEmpty)
        lastPassCount = countSum

        // Frames
        s.frames.dropped = m.int("frame-drop-count") ?? 0
        s.frames.delayed = m.int("vo-delayed-frame-count") ?? 0
        s.frames.mistimed = m.int("mistimed-frame-count") ?? 0
        history.append((now, s.frames.delayed, s.frames.dropped))
        history.removeAll { now - $0.t > 10.5 }
        if let first = history.first {
            s.frames.delayed10s = max(0, s.frames.delayed - first.delayed)
            s.frames.dropped10s = max(0, s.frames.dropped - first.dropped)
        }
        s.fps.container = m.double("container-fps")
        s.fps.output = m.double("estimated-vf-fps")
        s.fps.display = m.double("display-fps")

        // RIFE: requested vs. really synthesizing.
        var r = PerfSnapshot.Rife()
        r.requested = rifeRequested
        r.policy = Rife.policy
        r.filterLoaded = (m.string("vf") ?? "").contains("vapoursynth")
        r.bypassReason = rifeBypass
        if r.filterLoaded, let st = Rife.readStats() {
            r.reasons = st.reasons
            rifeHistory.append((now, st.frames, st.synth)); rifeHistory.removeAll { now - $0.t > 10.5 }
            if let f = rifeHistory.first, st.frames - f.frames > 0 {
                r.synthRatio = Double(st.synth - f.synth) / Double(st.frames - f.frames)
            } else if st.frames > 0 { r.synthRatio = Double(st.synth) / Double(st.frames) }
            let ms = st.ms.sorted()
            if !ms.isEmpty { r.msMean = ms.reduce(0, +) / Double(ms.count); r.msP95 = ms[min(ms.count - 1, Int(Double(ms.count) * 0.95))] }
            let fresh = Date().timeIntervalSince(st.mtime) < 3 || paused
            let doubled = (s.fps.output ?? 0) > (s.fps.container ?? 24) * 1.8
            r.effective = fresh && st.synth > 0 && doubled
            if !st.error.isEmpty { r.bypassReason = st.error }
            if !r.effective && r.bypassReason == nil {
                let top = st.reasons.filter { !["", "synthesized", "source", "scene", "end"].contains($0.key) }.max { $0.value < $1.value }?.key
                r.bypassReason = top.map { "插件报告：\($0)" } ?? (doubled ? "补帧尚未产出合成帧" : "输出帧率未提升")
            }
        } else if rifeRequested && r.bypassReason == nil {
            r.bypassReason = "补帧滤镜未加载"
        }
        if !rifeRequested, let n = interpFallbackNote { r.bypassReason = n }
        p.rife = r
        s.pipeline = p

        // GPU (process-level) + macmon
        if let ns = GPUTime.accumulatedNs() {
            if let l = lastGPU, now > l.t {
                let msPerSec = Double(ns &- l.ns) / 1e6 / (now - l.t)
                s.gpu.processMsPerSec = msPerSec
                s.gpu.processBusy = msPerSec / 1000
                if let f = macmon.meanFreq, f > 0 { s.gpu.processFullClock = msPerSec / 1000 * f / MachineInfo.gpuMaxMHz }
            }
            lastGPU = (now, ns)
        }
        if let mm = macmon.latest, macmon.running {
            s.gpu.macmon = true
            s.gpu.freqMHz = mm.gpuFreqMHz; s.gpu.tempC = mm.gpuTemp
            s.gpu.gpuW = mm.gpuW; s.gpu.cpuW = mm.cpuW; s.gpu.aneW = mm.aneW; s.gpu.allW = mm.allW
        }
        let cpu = ProcessCPU.seconds()
        if let l = lastCPU, now > l.t { s.cpu.processPct = (cpu - l.s) / (now - l.t) * 100 }
        lastCPU = (now, cpu)

        // Headroom advisor
        if source.width > 0 {
            var model = BudgetModel(C: 1.0, theta: (macmon.latest?.hasFans ?? false) ? 1.0 : 0.82)
            model.interpFactor = interpFactor
            s.headroom = HeadroomAdvisor.advise(model: model, recipe: recipe, source: source,
                                                rife: r.effective || (r.filterLoaded && r.bypassReason == nil),
                                                recentDelayed: s.frames.delayed10s + s.frames.dropped10s, measuredFullClock: s.gpu.processFullClock,
                                                measuredSeconds: history.count)
        }
        // Auto fallback: interpolation that can't keep up is worse than none. 10 s over budget (pair time p95 above
        // the source frame interval while frames are already late, or ≥ 8 late/dropped frames in 10 s) or thermal state serious → off.
        if r.effective && !paused && s.visible {
            let budget = 1000 / (source.fps > 0 ? source.fps : 23.976)
            let bad = s.frames.delayed10s + s.frames.dropped10s
            let slow = (r.msP95 ?? 0) > budget && bad > 0      // pipeline is buffered: slow pairs alone are fine
            let late = bad >= 8
            interpOverSeconds = (slow || late) ? interpOverSeconds + 1 : 0
            let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
            if interpOverSeconds >= 10 || hot {
                let why = hot ? "机器过热" : (slow ? String(format: "每对原帧 %.0f ms，超过 %.0f ms 预算", r.msP95 ?? 0, budget) : "持续掉帧")
                interpFallbackNote = "跟不上（\(why)），已自动关闭；按 R 可再开"
                Log.info("[aroha] interpolation auto-off: \(why)")
                rifeRequested = false; interpOverSeconds = 0
                applyPipeline()
            }
        }
        // Auto fallback: interpolation that can't keep up is worse than none. 10 s over budget (pair time p95 above
        // the source frame interval while frames are already late, or ≥ 8 late/dropped frames in 10 s) or thermal state serious → off.
        if r.effective && !paused && s.visible {
            let budget = 1000 / (source.fps > 0 ? source.fps : 23.976)
            let bad = s.frames.delayed10s + s.frames.dropped10s
            let slow = (r.msP95 ?? 0) > budget && bad > 0      // pipeline is buffered: slow pairs alone are fine
            let late = bad >= 8
            interpOverSeconds = (slow || late) ? interpOverSeconds + 1 : 0
            let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
            if interpOverSeconds >= 10 || hot {
                let why = hot ? "机器过热" : (slow ? String(format: "每对原帧 %.0f ms，超过 %.0f ms 预算", r.msP95 ?? 0, budget) : "持续掉帧")
                interpFallbackNote = "跟不上（\(why)），已自动关闭；按 R 可再开"
                Log.info("[aroha] interpolation auto-off: \(why)")
                rifeRequested = false; interpOverSeconds = 0
                applyPipeline()
            }
        }
        s.displayAsleep = DisplayState.asleep; s.screenLocked = DisplayState.locked
        if s.displayAsleep || s.screenLocked { s.visible = false }
        latest = s
        cachedLock.withLock { cached = s }
        DispatchQueue.main.async { self.onSnapshot?(s) }
    }
}
