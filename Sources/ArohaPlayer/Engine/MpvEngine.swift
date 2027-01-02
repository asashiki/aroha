import Foundation
import os
import CoreGraphics
import ImageIO
import Libmpv
import ArohaCore

/// libmpv (MPVKit), rendering with `vo=avfoundation` into a `VideoSurface`'s `AVSampleBufferDisplayLayer` (`wid`).
///
/// Threading: every libmpv call runs on `queue`, a private serial queue, never on the main thread. vo_avfoundation
/// `dispatch_sync`s layer work to the main thread, so a main thread blocked inside libmpv deadlocks the player. The
/// public methods only enqueue and nothing ever waits for `queue`; commands and property writes use libmpv's async API;
/// values come from observed properties (`mpv_observe_property`) or `mpv_get_property_async`, never a synchronous get
/// while a file plays. Events reach `PlayerModel` on the main queue, batched per drain, `time-pos` and the other
/// per-frame properties throttled to ~4 Hz.
///
/// Each load starts paused behind a start gate: once the first frame is up and mpv reported the video's format, the
/// surface is set up for it (EDR for HDR) and playback starts unless the caller paused meanwhile.
///
/// `release()` is the only teardown: it hides the surface's layers, runs `mpv_terminate_destroy` on `queue` while the
/// surface is still alive, and lets the layers leave the window a little later (`layerRetireDelay`).
final class MpvEngine: @unchecked Sendable {
    enum Event: Sendable {
        /// Built-in observed properties that changed since the last batch.
        case properties([String: MpvValue])
        /// Plugin observations (`observe(id:name:)`): id → string value.
        case observed([(UInt64, String?)])
        case fileLoaded
        case prepareStart(Int)
        /// The start gate opened: the first frame is up; the format when the video reported one.
        case started(DisplayFormat?)
        case seeked(Int?)
        case seekFailed(Int)
        /// The file ended without the end of file being reached (error / stop / replaced). EOF is `eof-reached`.
        case endFile(error: String?)
        case startupFailed(String)
    }

    struct Startup: Sendable {
        /// Engine options before `mpv_initialize` (override any of them, e.g. `vo=null` for headless checks).
        var options: [(String, String)]
        /// The user's mpv.conf lines, applied after the engine's own; app writes to these names are skipped.
        var userConfig: [(String, String)]
        var volume: Double
    }

    private let queue = DispatchQueue(label: "aroha.mpv", qos: .userInitiated)
    /// Keeps the layer mpv holds as `wid` alive until the handle is gone. Released on the main thread (`deinit`).
    let surface: VideoSurface
    private let onEvent: @Sendable (Int, Event) -> Void

    // Confined to `queue`.
    private var mpv: OpaquePointer?
    private var wakeupTarget: Unmanaged<WakeupTarget>?
    private var released = false
    private var userNames: Set<String> = []
    private var nextRequestId: UInt64 = 1
    private var replies: [UInt64: @Sendable (Int32, MpvValue?) -> Void] = [:]
    private var descriptions: [UInt64: String] = [:]
    private var gate: Gate?
    private var wantPaused = false
    private var fileLoaded = false
    private var videoParams: String?
    private var fps: Double?
    private var hasVideoTrack = true
    private var hwdecCurrent: String?
    private var audioOutputDriver = ""
    private var currentSpeed: Double = 1.0
    private var lastPosition: Double = 0
    private var isPausedState = true
    private var presentedFormat: DisplayFormat?
    private var pendingExternal: [ExternalTrack] = []
    private var access: FilmAccess?
    /// Of every login this mpv was given: a late message can still be about the film before.
    private var traces: Set<String> = []
    private var isRefused = false
    private var lastErrorLine: String?
    private var pending: [String: MpvValue] = [:]
    private var pendingObserved: [(UInt64, String?)] = []
    private var lastFlush = DispatchTime(uptimeNanoseconds: 0)
    private var flushScheduled = false
    private var loadToken = 0
    // A replace replies with the NEW playlist entry before the OLD file sends END_FILE.
    // Only accept events between the matching START_FILE and END_FILE.
    private var requestedEntry: Int64?
    private var activeEntry: Int64?
    private var acceptedSeek: (token: Int, target: Double)?

    /// The last frame's position and when it was shown.
    private struct Clock { var position = 0.0, at = 0.0, rate = 1.0, isRunning = false }
    private let clock = OSAllocatedUnfairLock(initialState: Clock())
    private var isStalled = false
    private var isSeeking = false
    /// Where a seek goes, until a frame from there has come.
    private var aimed: Double?
    private var wantsTempo = false
    private var hasTempo = false

    /// Properties that change with every frame: batched at most every `throttle`.
    private static let noisy: Set<String> = [
        "time-pos", "demuxer-cache-duration", "avsync", "estimated-vf-fps", "display-fps",
        "frame-drop-count", "decoder-frame-drop-count", "video-bitrate", "audio-bitrate",
    ]
    private static let throttle: Double = 0.25
    private static let layerRetireDelay: DispatchTimeInterval = .milliseconds(200)
    private static let videoParamsWait: DispatchTimeInterval = .seconds(2)

    static let observedProperties: [(String, mpv_format)] = [
        ("time-pos", MPV_FORMAT_DOUBLE), ("duration", MPV_FORMAT_DOUBLE), ("pause", MPV_FORMAT_FLAG),
        ("paused-for-cache", MPV_FORMAT_FLAG), ("seeking", MPV_FORMAT_FLAG), ("eof-reached", MPV_FORMAT_FLAG),
        ("demuxer-cache-duration", MPV_FORMAT_DOUBLE), ("speed", MPV_FORMAT_DOUBLE), ("volume", MPV_FORMAT_DOUBLE),
        ("mute", MPV_FORMAT_FLAG), ("track-list", MPV_FORMAT_STRING), ("chapter-list", MPV_FORMAT_STRING),
        ("video-params", MPV_FORMAT_STRING), ("container-fps", MPV_FORMAT_DOUBLE), ("estimated-vf-fps", MPV_FORMAT_DOUBLE),
        ("display-fps", MPV_FORMAT_DOUBLE), ("frame-drop-count", MPV_FORMAT_INT64),
        ("decoder-frame-drop-count", MPV_FORMAT_INT64), ("avsync", MPV_FORMAT_DOUBLE), ("video-bitrate", MPV_FORMAT_DOUBLE),
        ("hwdec-current", MPV_FORMAT_STRING), ("video-codec", MPV_FORMAT_STRING), ("current-vo", MPV_FORMAT_STRING),
        ("current-ao", MPV_FORMAT_STRING), ("secondary-sid", MPV_FORMAT_STRING), ("file-size", MPV_FORMAT_INT64),
    ]

    @MainActor
    init(surface: VideoSurface, startup: Startup, onEvent: @escaping @Sendable (Int, Event) -> Void) {
        self.surface = surface
        self.onEvent = onEvent
        let wid = Int64(Int(bitPattern: Unmanaged.passUnretained(surface.sampleBufferLayer).toOpaque()))
        queue.async { [self] in create(wid: wid, startup: startup) }
    }

    deinit {
        DispatchQueue.main.async { [surface] in withExtendedLifetime(surface) {} }
    }

    // MARK: Commands (all async)

    struct Load: Sendable {
        var token: Int
        var access: FilmAccess
        var startPosition: Double
        var title: String
        /// Per-file properties (hwdec, alang …), skipped where the user's mpv.conf sets the name.
        var properties: [(String, String)]
        var external: [ExternalTrack]
        var paused: Bool
    }

    func load(_ load: Load) {
        queue.async { [self] in
            guard mpv != nil, !released else { return }
            loadToken = load.token
            gate = Gate(load: load.token)
            requestedEntry = nil
            activeEntry = nil
            acceptedSeek = nil
            pending.removeAll()
            pendingObserved.removeAll()
            wantPaused = load.paused
            fileLoaded = false
            videoParams = nil
            fps = nil
            hasVideoTrack = true
            hwdecCurrent = nil
            presentedFormat = nil
            lastPosition = load.startPosition
            isStalled = false
            isSeeking = false
            aimed = nil
            // Set below; the event can get lost between the two files.
            isPausedState = true
            keepTime(at: load.startPosition)
            // Taking it out of a running film would drop a tenth of a second of sound.
            if !wantsTempo, hasTempo {
                hasTempo = false
                command(["af", "remove", "@aroha-room"], description: nil)
            }
            lastErrorLine = nil
            isRefused = false
            pendingExternal = load.external
            access = load.access
            traces.formUnion(load.access.traces)
            setProperty("pause", "yes")
            setAppProperty("force-media-title", load.title)
            setAppProperty("start", load.startPosition > 0 ? String(format: "%.3f", load.startPosition) : "none")
            for (name, value) in load.properties { setAppProperty(name, value) }
            command(["change-list", "http-header-fields", "clr", ""], description: nil)
            for (name, value) in load.access.headers.sorted(by: { $0.key < $1.key }) {
                command(["change-list", "http-header-fields", "append", "\(name): \(value)"], description: "header \(name)")
            }
            let film = load.access.film
            command(["loadfile", film.isFileURL ? film.path : load.access.address(film), "replace"], description: "loadfile") { [weak self] status, result in
                guard let self, self.loadToken == load.token, !self.released else { return }
                guard status >= 0, let id = result?.int else {
                    self.gate = nil
                    let message = status < 0 ? Self.localized(Self.errorString(status)) : "未能确认播放条目"
                    self.post(.endFile(error: "无法打开：\(message)"))
                    return
                }
                self.requestedEntry = id
            }
        }
    }

    func setPaused(_ paused: Bool) {
        queue.async { [self] in
            wantPaused = paused
            if gate != nil {
                pending["pause"] = MpvValue(flag: paused)
                scheduleFlush()
            } else {
                setProperty("pause", paused ? "yes" : "no")
            }
        }
    }

    /// PLAYBACK_RESTART is also raised for filter changes and other internal seeks.
    /// Associate it with a user seek only after mpv accepted that specific command.
    func seek(to target: Double, token: Int) {
        queue.async { [self] in
            let load = loadToken
            let seconds = String(format: "%.3f", target)
            isSeeking = true
            aimed = target
            keepTime(at: target)
            command(["seek", seconds, "absolute+exact"], description: "seek") { [weak self] status, _ in
                guard let self, self.loadToken == load else { return }
                if status < 0 {
                    self.aimed = nil
                    self.landed()
                    self.post(.seekFailed(token))
                } else { self.acceptedSeek = (token, target) }
            }
        }
    }

    func setProperty(_ name: String, string value: String) {
        queue.async { [self] in setProperty(name, value) }
    }

    /// Sets a property, then reads `answer`. What mpv reported before the change has been handed on by then, so
    /// `completion` has the last word. nil: it could not be read.
    func setProperty(_ name: String, string value: String, reading answer: String, completion: @escaping @Sendable (String?) -> Void) {
        queue.async { [self] in
            setProperty(name, value) { [weak self] _, _ in
                guard let self else { return completion(nil) }
                getProperty(answer, completion: completion)
            }
        }
    }

    func setProperty(_ name: String, double value: Double) {
        queue.async { [self] in setDouble(name, value) }
    }

    /// Sets playback speed. On `ao_avfoundation`, flushes its ~4 s audio read-ahead buffer with a seek-in-place so
    /// changing speed does not introduce A/V clock drift.
    func setSpeed(_ speed: Double) {
        queue.async { [self] in
            let changed = abs(speed - currentSpeed) > 0.0005
            let needsFlush = changed && audioOutputDriver == "avfoundation" && gate == nil && fileLoaded
            currentSpeed = speed
            setDouble("speed", speed)
            guard needsFlush else { return }
            let pos = max(lastPosition, 0)
            command(["seek", String(format: "%.3f", pos), "absolute+exact"], description: "speed-flush")
        }
    }

    /// A small correction while a room catches up: without the seek in place, which would be seen and heard every time.
    /// The avfoundation output has seconds of sound ready, which follows late, so there it stays small; the room asks
    /// again until that was enough.
    func setRate(_ rate: Double, around speed: Double) {
        queue.async { [self] in
            let rate = audioOutputDriver == "avfoundation" ? min(max(rate, speed * 0.95), speed * 1.05) : rate
            currentSpeed = rate
            setDouble("speed", rate)
        }
    }

    /// mpv puts its tempo filter in when the speed leaves 1 and takes it out on the way back, and that is heard as a
    /// click. A room changes the rate all the time, so there the filter stays, until the next load after the room.
    func keepTempo(_ keep: Bool) {
        queue.async { [self] in
            wantsTempo = keep
            guard keep, !hasTempo else { return }
            hasTempo = true
            command(["af", "add", "@aroha-room:scaletempo2"], description: nil)
        }
    }

    /// Where the film is now, to about a frame. From any thread.
    var livePosition: Double {
        let now = Self.uptime
        return clock.withLock { $0.position + ($0.isRunning ? min(max(now - $0.at, 0), 0.1) * $0.rate : 0) }
    }

    private static var uptime: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    /// On `queue`, whenever a frame came or the film started, stopped or changed its speed.
    private func keepTime(at position: Double? = nil) {
        let now = Self.uptime, rate = currentSpeed
        let isRunning = gate == nil && fileLoaded && !isPausedState && !isStalled && !isSeeking
        clock.withLock {
            if let position { $0.position = position }
            if position != nil || isRunning != $0.isRunning { $0.at = now }
            $0.rate = rate
            $0.isRunning = isRunning
        }
    }

    /// A seek is over. The place it aimed at counts until a frame says better: the last one may still be from before it.
    private func landed() {
        isSeeking = false
        keepTime(at: aimed ?? lastPosition)
    }

    /// Re-decodes the current frame while paused (after display-layer wake/flush or subtitle changes).
    func redrawPausedFrame() {
        queue.async { [self] in
            guard !released, fileLoaded, (gate != nil ? wantPaused : isPausedState) else { return }
            command(["seek", "0", "relative+exact"], description: "redraw-paused")
        }
    }

    func command(_ args: [String]) {
        queue.async { [self] in command(args, description: nil) }
    }

    func command(_ args: [String], completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            guard mpv != nil else { return completion(false) }
            command(args, description: nil) { status, _ in completion(status >= 0) }
        }
    }

    func getProperty(_ name: String, completion: @escaping @Sendable (String?) -> Void) {
        queue.async { [self] in getPropertyOnQueue(name, completion: completion) }
    }

    private func getPropertyOnQueue(_ name: String, completion: @escaping @Sendable (String?) -> Void) {
        guard let mpv else { return completion(nil) }
        let id = nextId()
        replies[id] = { status, value in completion(status >= 0 ? value?.text : nil) }
        let status = mpv_get_property_async(mpv, id, name, MPV_FORMAT_STRING)
        if status < 0 { replies.removeValue(forKey: id)?(status, nil) }
    }

    func observe(id: UInt64, name: String) {
        queue.async { [self] in
            guard let mpv else { return }
            mpv_observe_property(mpv, id, name, MPV_FORMAT_STRING)
        }
    }

    func unobserve(id: UInt64) {
        queue.async { [self] in
            guard let mpv else { return }
            mpv_unobserve_property(mpv, id)
        }
    }

    func addExternal(_ track: ExternalTrack) {
        queue.async { [self] in
            if fileLoaded { add(track) } else { pendingExternal.append(track) }
        }
    }

    func stop() {
        queue.async { [self] in
            gate = nil
            requestedEntry = nil
            activeEntry = nil
            fileLoaded = false
            command(["stop"], description: nil)
        }
    }

    /// Screenshot to `file`. Hardware-decoded frames fast-path directly to `FrameCapture` without failing
    /// `screenshot-to-file` first; software frames use `screenshot-to-file` and fall back to `FrameCapture` only if
    /// the engine has not been released.
    func screenshot(to file: URL, includeSubtitles: Bool, completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            guard mpv != nil, !released else { return completion(false) }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if isHardwareDecoded {
                return captureFromDisplayLayer(includeSubtitles: includeSubtitles) { frame in
                    guard let frame = frame.value else {
                        Log.warn("mpv", "screenshot: no frame on the display layer")
                        return completion(false)
                    }
                    completion(FrameCapture.write(frame, to: file))
                }
            }
            command(["screenshot-to-file", file.path, includeSubtitles ? "subtitles" : "video"], description: "screenshot") { [weak self] status, _ in
                if status >= 0, FileManager.default.fileExists(atPath: file.path) { return completion(true) }
                guard let self, !self.released else { return completion(false) }
                self.captureFromDisplayLayer(includeSubtitles: includeSubtitles) { frame in
                    guard let frame = frame.value else {
                        Log.warn("mpv", "screenshot: no frame on the display layer")
                        return completion(false)
                    }
                    completion(FrameCapture.write(frame, to: file))
                }
            }
        }
    }

    /// Captures the current frame as a `CGImage` (for in-memory watermarking and preview toast).
    func captureImage(includeSubtitles: Bool, completion: @escaping @Sendable (UncheckedBox<CGImage?>) -> Void) {
        queue.async { [self] in
            guard mpv != nil, !released else { return completion(UncheckedBox(nil)) }
            if isHardwareDecoded {
                return captureFromDisplayLayer(includeSubtitles: includeSubtitles, completion: completion)
            }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-shot-\(UUID().uuidString).png")
            command(["screenshot-to-file", tmp.path, includeSubtitles ? "subtitles" : "video"], description: "screenshot-raw") { [weak self] status, _ in
                if status >= 0,
                   let source = CGImageSourceCreateWithURL(tmp as CFURL, nil),
                   let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                    try? FileManager.default.removeItem(at: tmp)
                    return completion(UncheckedBox(image))
                }
                try? FileManager.default.removeItem(at: tmp)
                guard let self, !self.released else { return completion(UncheckedBox(nil)) }
                self.captureFromDisplayLayer(includeSubtitles: includeSubtitles, completion: completion)
            }
        }
    }

    private var isHardwareDecoded: Bool {
        guard let hw = hwdecCurrent, !hw.isEmpty, hw != "no" else { return false }
        return true
    }

    private func captureFromDisplayLayer(includeSubtitles: Bool, completion: @escaping @Sendable (UncheckedBox<CGImage?>) -> Void) {
        DispatchQueue.main.async { [surface] in
            let image = MainActor.assumeIsolated {
                UncheckedBox(FrameCapture.image(displayLayer: surface.renderLayer, includeSubtitles: includeSubtitles))
            }
            DispatchQueue.global(qos: .userInitiated).async {
                completion(image)
            }
        }
    }

    /// Ends the handle. The surface's layers are hidden at once and leave the window once mpv let go of them.
    @MainActor
    func release() {
        surface.endPlayback()
        queue.async { [self] in
            guard !released else { return }
            released = true
            destroy()
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.layerRetireDelay) { [surface] in
                MainActor.assumeIsolated { surface.removeEndedLayers() }
            }
        }
    }

    // MARK: Setup (on queue)

    private func create(wid: Int64, startup: Startup) {
        setlocale(LC_NUMERIC, "C")
        guard let handle = mpv_create() else { return post(.startupFailed("mpv_create failed")) }
        var failure: String?
        func check(_ status: CInt, _ what: String) {
            guard status < 0 else { return }
            let message = "\(what): \(Self.errorString(status))"
            if failure == nil { failure = message } else { Log.error("mpv", message) }
        }
        check(mpv_request_log_messages(handle, "warn"), "request_log_messages")
        var wid = wid
        check(mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &wid), "wid")
        for (name, value) in startup.options {
            let status = mpv_set_option_string(handle, name, value)
            // Options a build doesn't know (no Lua: no load-* switches) are skipped.
            if status == MPV_ERROR_OPTION_NOT_FOUND.rawValue { continue }
            check(status, "\(name)=\(value)")
        }
        if failure == nil { check(mpv_initialize(handle), "mpv_initialize") }
        if failure == nil {
            for (name, format) in Self.observedProperties {
                check(mpv_observe_property(handle, 0, name, format), "observe \(name)")
            }
        }
        if let failure {
            mpv_terminate_destroy(handle)
            Log.error("mpv", failure)
            return post(.startupFailed(failure))
        }
        let target = Unmanaged.passRetained(WakeupTarget(engine: self))
        mpv_set_wakeup_callback(handle, { context in
            guard let context else { return }
            Unmanaged<WakeupTarget>.fromOpaque(context).takeUnretainedValue().engine?.scheduleDrain()
        }, target.toOpaque())
        mpv = handle
        wakeupTarget = target
        // The user's mpv.conf after the engine's own values; later app writes yield to it.
        for (name, value) in startup.userConfig {
            userNames.insert(name)
            setProperty(name, value)
        }
        setAppProperty("volume", String(startup.volume))
        Log.info("mpv", "mpv handle created")
    }

    private func destroy() {
        guard let mpv else { return }
        self.mpv = nil
        // After this returns no wakeup callback is running or can start.
        mpv_set_wakeup_callback(mpv, nil, nil)
        mpv_terminate_destroy(mpv)
        wakeupTarget?.release()
        wakeupTarget = nil
        for (_, reply) in replies { reply(-1, nil) }
        replies = [:]
        descriptions = [:]
        Log.info("mpv", "mpv handle destroyed")
    }

    // MARK: Requests (on queue)

    private func nextId() -> UInt64 {
        defer { nextRequestId += 1 }
        return nextRequestId
    }

    private func command(_ args: [String], description: String?, reply: (@Sendable (Int32, MpvValue?) -> Void)? = nil) {
        guard let mpv else { reply?(-1, nil); return }
        let id = nextId()
        if var shut = gate, shut.stage == .preparingPlugins {
            if args.first == "vf" {
                shut.expectsRestart = true
                shut.lastVfCommandId = id
                gate = shut
            } else if args.count >= 4, args[0] == "change-list", args[1] == "glsl-shaders", args[2] == "set", !args[3].isEmpty {
                shut.expectsShaders = true
                shut.lastShaderCommandId = id
                gate = shut
            }
        }
        descriptions[id] = description ?? args.joined(separator: " ")
        if let reply { replies[id] = reply }
        let cStrings = args.map { strdup($0) }
        defer { cStrings.forEach { free($0) } }
        var argv: [UnsafePointer<CChar>?] = cStrings.map { UnsafePointer($0) }
        argv.append(nil)
        let status = mpv_command_async(mpv, id, &argv)
        if status < 0 { complete(id, status, nil) }
    }

    private func setProperty(_ name: String, _ value: String, reply: (@Sendable (Int32, MpvValue?) -> Void)? = nil) {
        guard let mpv else { reply?(-1, nil); return }
        let id = nextId()
        descriptions[id] = name == "http-header-fields" ? "set \(name)" : "set \(name)=\(value)"
        if let reply { replies[id] = reply }
        let status = value.withCString { pointer in
            var data: UnsafePointer<CChar>? = pointer
            return mpv_set_property_async(mpv, id, name, MPV_FORMAT_STRING, &data)
        }
        if status < 0 { complete(id, status, nil) }
    }

    private func setDouble(_ name: String, _ value: Double) {
        guard let mpv else { return }
        let id = nextId()
        descriptions[id] = "set \(name)=\(value)"
        var data = value
        let status = mpv_set_property_async(mpv, id, name, MPV_FORMAT_DOUBLE, &data)
        if status < 0 { complete(id, status, nil) }
    }

    /// An app write: skipped where a line of the user's mpv.conf sets `name`.
    private func setAppProperty(_ name: String, _ value: String) {
        guard !userNames.contains(name) else { return }
        setProperty(name, value)
    }

    private func complete(_ id: UInt64, _ status: Int32, _ value: MpvValue?) {
        let description = descriptions.removeValue(forKey: id)
        if let reply = replies.removeValue(forKey: id) { reply(status, value) }
        if status < 0, let description {
            Log.warn("mpv", "\(description) failed: \(Self.errorString(status))")
        }
        if var shut = gate, shut.expectsRestart, shut.lastVfCommandId == id, status < 0 {
            shut.expectsRestart = false
            gate = shut
            if shut.stage == .settlingPipeline {
                if shut.expectsShaders {
                    if let shaderId = shut.lastShaderCommandId, descriptions[shaderId] != nil { return }
                    armShaderSettling(load: shut.load)
                } else {
                    openGate(shut.load)
                }
                return
            }
        }
        if let shut = gate, shut.stage == .settlingPipeline, !shut.expectsRestart, shut.expectsShaders,
           shut.lastShaderCommandId == id {
            armShaderSettling(load: shut.load)
        }
    }

    private func add(_ track: ExternalTrack) {
        let verb = track.kind == .subtitle ? "sub-add" : "audio-add"
        let location = track.url.isFileURL ? track.url.path : access?.address(track.url) ?? track.url.absoluteString
        command([verb, location, track.select ? "select" : "auto", track.title, track.language ?? ""],
                description: "\(verb) \(track.title)")
    }

    // MARK: Events (on queue)

    /// Copy the entry ID out of the command result before the next mpv_wait_event.
    private static func playlistEntry(_ data: UnsafeMutableRawPointer?) -> Int64? {
        guard let result = data?.assumingMemoryBound(to: mpv_event_command.self).pointee.result,
              result.format == MPV_FORMAT_NODE_MAP, let fields = result.u.list?.pointee else { return nil }
        for i in 0..<Int(fields.num) {
            if let key = fields.keys[i], mpvString(key) == "playlist_entry_id", fields.values[i].format == MPV_FORMAT_INT64 {
                return fields.values[i].u.int64
            }
        }
        return nil
    }

    fileprivate func scheduleDrain() {
        queue.async { [weak self] in self?.drainEvents() }
    }

    private func drainEvents() {
        while let mpv, let event = mpv_wait_event(mpv, 0), event.pointee.event_id != MPV_EVENT_NONE {
            handle(event.pointee)
        }
        if !pendingObserved.isEmpty {
            let batch = pendingObserved
            pendingObserved = []
            post(.observed(batch))
        }
        scheduleFlush()
    }

    /// mpv repeats the addresses it was given. The login in them stays here.
    private func cleaned(_ value: MpvValue) -> MpvValue {
        guard let string = value.string else { return value }
        return MpvValue(string: FilmAccess.cleaned(string, of: traces))
    }

    private func handle(_ event: mpv_event) {
        switch event.event_id {
        case MPV_EVENT_PROPERTY_CHANGE:
            guard let data = event.data else { return }
            let property = data.assumingMemoryBound(to: mpv_event_property.self).pointee
            let name = mpvString(property.name)
            guard activeEntry != nil || name == "speed" || name == "mute" || name == "volume" else { return }
            let value = cleaned(MpvValue(property))
            if event.reply_userdata != 0 {
                pendingObserved.append((event.reply_userdata, value.text))
            } else {
                propertyChanged(name, value)
            }
        case MPV_EVENT_COMMAND_REPLY, MPV_EVENT_SET_PROPERTY_REPLY:
            let entry = descriptions[event.reply_userdata] == "loadfile" ? Self.playlistEntry(event.data) : nil
            complete(event.reply_userdata, event.error, entry.map { MpvValue(int: $0) })
        case MPV_EVENT_GET_PROPERTY_REPLY:
            var value: MpvValue?
            if event.error >= 0, let data = event.data {
                value = cleaned(MpvValue(data.assumingMemoryBound(to: mpv_event_property.self).pointee))
            }
            complete(event.reply_userdata, event.error, value)
        case MPV_EVENT_START_FILE:
            guard let data = event.data else { return }
            let entry = data.assumingMemoryBound(to: mpv_event_start_file.self).pointee.playlist_entry_id
            guard entry == requestedEntry else { return }
            activeEntry = entry
            fileLoaded = false
        case MPV_EVENT_FILE_LOADED:
            guard activeEntry != nil else { return }
            fileLoaded = true
            let tracks = pendingExternal
            pendingExternal = []
            tracks.forEach(add)
            flush()
            post(.fileLoaded)
        case MPV_EVENT_PLAYBACK_RESTART:
            guard activeEntry != nil else { return }
            if gate != nil { gateCheck() } else {
                landed()
                flush()
                post(.seeked(acceptedSeek?.token))
                acceptedSeek = nil
            }
        case MPV_EVENT_END_FILE:
            guard let data = event.data else { return }
            let end = data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
            guard end.playlist_entry_id == activeEntry else { return }
            activeEntry = nil
            fileLoaded = false
            if end.reason == MPV_END_FILE_REASON_REDIRECT, end.playlist_insert_num_entries > 0 {
                requestedEntry = end.playlist_insert_id
                return
            }
            if end.reason == MPV_END_FILE_REASON_ERROR {
                let reason = Self.localized(Self.errorString(end.error))
                // Without a login of its own the film's address carries the sign-in, which can end.
                let refusal = access?.login == nil ? "登录已失效，或者没有播放权限" : "用户名或密码不对，或者没有权限"
                let message = isRefused ? refusal : lastErrorLine.map { "\(reason)（\($0)）" } ?? reason
                Log.error("mpv", "file ended with an error: \(message)")
                gate = nil
                flush()
                post(.endFile(error: message))
            } else if gate != nil {
                gate = nil
                flush()
                post(.endFile(error: "未能开始播放，请重试"))
            } else if end.reason == MPV_END_FILE_REASON_STOP || end.reason == MPV_END_FILE_REASON_QUIT {
                flush()
                post(.endFile(error: nil))
            }
        case MPV_EVENT_LOG_MESSAGE:
            guard let data = event.data, activeEntry != nil else { return }
            let message = data.assumingMemoryBound(to: mpv_event_log_message.self).pointee
            let prefix = message.prefix.map(mpvString) ?? ""
            let text = FilmAccess.cleaned(message.text.map(mpvString) ?? "", of: traces).trimmingCharacters(in: .whitespacesAndNewlines)
            if !fileLoaded, text.contains("HTTP error 401") { isRefused = true }
            let error = message.log_level.rawValue <= MPV_LOG_LEVEL_ERROR.rawValue
            // Stream URLs carry tokens: never into the message the player shows.
            if error { lastErrorLine = text.replacingOccurrences(of: #"[a-z]+://\S+"#, with: "<地址>", options: .regularExpression) }
            let line = "[\(prefix)] \(text)"
            if error { Log.error("mpv", line) } else { Log.warn("mpv", line) }
        default:
            break
        }
    }

    private func propertyChanged(_ name: String, _ value: MpvValue) {
        switch name {
        case "pause":
            if let flag = value.flag { isPausedState = flag }
            keepTime()
            // Behind the gate mpv is paused by the engine; the caller's wish is what's reported.
            if gate != nil { pending[name] = MpvValue(flag: wantPaused); return }
        case "time-pos":
            guard let v = value.double else { break }
            lastPosition = v
            // While a seek is under way the old place may still be reported.
            if isSeeking {
                if let aimed, abs(v - aimed) < 1 { self.aimed = nil }
            } else {
                aimed = nil
                keepTime(at: v)
            }
        case "paused-for-cache":
            isStalled = value.flag ?? false
            keepTime()
        case "seeking":
            if value.flag == true {
                isSeeking = true
                keepTime()
            } else { landed() }
        case "speed":
            if let v = value.double { currentSpeed = v; keepTime() }
        case "hwdec-current":
            hwdecCurrent = value.string
        case "video-params":
            videoParams = value.string
            pending[name] = value
            if let gate, gate.stage == .decodingFirstFrame, gate.waitingForParams, value.string != nil {
                gateCheck()
            } else if gate == nil, let format = DisplayFormat(videoParams: videoParams, fps: fps), format != presentedFormat {
                presentedFormat = format
                DispatchQueue.main.async { [surface] in MainActor.assumeIsolated { surface.present(format) } }
            }
            return
        case "container-fps":
            fps = value.double
        case "track-list":
            hasVideoTrack = value.string?.contains("\"type\":\"video\"") ?? false
        case "current-ao":
            audioOutputDriver = value.string ?? ""
            Log.info("mpv", "current-ao = \(value.string ?? "none")")
        case "current-vo":
            Log.info("mpv", "current-vo = \(value.string ?? "none")")
        default:
            break
        }
        pending[name] = value
    }

    private func scheduleFlush() {
        guard !pending.isEmpty else { return }
        let noisyOnly = pending.keys.allSatisfy { Self.noisy.contains($0) }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds &- lastFlush.uptimeNanoseconds) / 1e9
        if !noisyOnly || elapsed >= Self.throttle { return flush() }
        guard !flushScheduled else { return }
        flushScheduled = true
        queue.asyncAfter(deadline: .now() + (Self.throttle - elapsed)) { [weak self] in
            guard let self else { return }
            flushScheduled = false
            flush()
        }
    }

    private func flush() {
        guard !pending.isEmpty else { return }
        lastFlush = .now()
        let batch = pending
        pending = [:]
        post(.properties(batch))
    }

    private func post(_ event: Event) {
        guard !released else { return }
        onEvent(loadToken, event)
    }

    // MARK: Start gate (on queue)

    private func gateCheck() {
        guard var shut = gate, fileLoaded else { return }
        switch shut.stage {
        case .decodingFirstFrame:
            if !hasVideoTrack { return openGate(shut.load) }
            if videoParams != nil {
                shut.stage = .preparingPlugins
                gate = shut
                flush()
                post(.prepareStart(shut.load))
                return
            }
            guard !shut.waitingForParams else { return }
            shut.waitingForParams = true
            gate = shut
            let load = shut.load
            queue.asyncAfter(deadline: .now() + Self.videoParamsWait) { [weak self] in
                guard let self, let gate = self.gate, gate.load == load, gate.stage == .decodingFirstFrame else { return }
                Log.warn("mpv", "no video format after the first frame; starting without one")
                self.openGate(load)
            }
        case .preparingPlugins:
            break
        case .settlingPipeline:
            if shut.expectsRestart, shut.lastVfCommandId.map({ descriptions[$0] == nil }) ?? true {
                openGate(shut.load)
            }
        }
    }

    func finishPrepareStart(_ load: Int) {
        queue.async { [self] in
            guard var shut = gate, shut.load == load, shut.stage == .preparingPlugins else { return }
            if !shut.expectsRestart, !shut.expectsShaders {
                openGate(load)
                return
            }
            shut.stage = .settlingPipeline
            gate = shut
            queue.asyncAfter(deadline: .now() + .seconds(4)) { [weak self] in
                guard let self, let current = self.gate, current.load == load else { return }
                Log.warn("mpv", "pipeline settle timed out; opening start gate")
                self.openGate(load)
            }
            if !shut.expectsRestart, shut.expectsShaders {
                if let id = shut.lastShaderCommandId, descriptions[id] != nil {
                    return
                }
                armShaderSettling(load: load)
            }
        }
    }

    private func armShaderSettling(load: Int) {
        guard var shut = gate, shut.load == load, shut.stage == .settlingPipeline, !shut.settlingArmed else { return }
        shut.settlingArmed = true
        gate = shut
        queue.asyncAfter(deadline: .now() + .milliseconds(120)) { [weak self] in
            guard let self, !self.released, self.mpv != nil,
                  let current = self.gate, current.load == load, current.stage == .settlingPipeline else { return }
            self.getPropertyOnQueue("aroha-sr") { [weak self] _ in
                guard let self, let active = self.gate, active.load == load else { return }
                self.openGate(load)
            }
        }
    }

    private func openGate(_ load: Int) {
        guard !released, let gate, gate.load == load else { return }
        self.gate = nil
        let format = DisplayFormat(videoParams: videoParams, fps: fps)
        presentedFormat = format
        if !wantPaused { setProperty("pause", "no") }
        pending["pause"] = MpvValue(flag: wantPaused)
        flush()
        if let format {
            DispatchQueue.main.async { [surface] in MainActor.assumeIsolated { surface.present(format) } }
        }
        post(.started(format))
    }

    /// mpv's common end-of-file errors in Chinese.
    static func localized(_ reason: String) -> String {
        switch reason {
        case "loading failed": "加载失败"
        case "unrecognized file format": "无法识别的文件格式"
        case "no audio or video data played": "没有可播放的音视频"
        case "audio output initialization failed": "音频输出初始化失败"
        case "video output initialization failed": "视频输出初始化失败"
        case "nothing to play": "没有可播放的内容"
        default: reason
        }
    }

    static func errorString(_ status: CInt) -> String {
        mpv_error_string(status).map(mpvString) ?? "mpv error \(status)"
    }
}

private struct Gate {
    enum Stage {
        case decodingFirstFrame
        case preparingPlugins
        case settlingPipeline
    }

    let load: Int
    var stage: Stage = .decodingFirstFrame
    var waitingForParams = false
    var expectsRestart = false
    var expectsShaders = false
    var lastVfCommandId: UInt64?
    var lastShaderCommandId: UInt64?
    var settlingArmed = false
}

/// The wakeup callback's context: libmpv calls it on its own threads; it only schedules a drain on the engine's queue.
/// Weak, so a late callback never keeps a released engine alive.
private final class WakeupTarget: @unchecked Sendable {
    weak var engine: MpvEngine?
    init(engine: MpvEngine) { self.engine = engine }
}

struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
