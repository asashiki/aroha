import Foundation
import CoreGraphics
import ArohaCore

/// Per-file bookkeeping of `PlayerModel` (not observed).
@MainActor
final class PlayerSession {
    var subtitleSelection = SubtitleSelection()
    var generated = GeneratedSubtitles()
    /// What mpv was last told to show in a subtitle slot, until it has answered. A track list it made before that says
    /// nothing about it.
    var slotRequests: [SubtitleSlot: (id: Int?, number: Int)] = [:]
    var slotRequestCount = 0
    /// Subtitles being read for modules. They end with the film.
    var reads: [UUID: Task<[SubtitleCue], any Error>] = [:]
    func stopReads() { reads.values.forEach { $0.cancel() } }
    let viewing = ViewingRecorder()
    var loadToken = 0
    var started = false
    var endedSent = false
    var lastTickSecond = -1
    let actions = EpisodeActions()
    var chapterMarkers: [Marker] = []
    var eof = false
    /// Properties plugins set while no engine exists: replayed on the next engine.
    var pendingProperties: [(String, String)] = []
    var nextObserveId: UInt64 = 1000
    var engineToken = 0
    var seekTarget: Double?
    /// Where a seek goes that mpv has not heard of yet.
    var unsentSeek: Double?
    var seekToken = 0
    /// Only while somebody may ask for a picture that is gone, see `keepsRecentPictures`.
    var history: FrameHistory?
    var seekTargetTask: Task<Void, Never>?
    /// When the last seek was over, in uptime.
    var seekEnded = -Double.infinity
    var pausedForCache = false
    var seeking = false
    var loadTask: Task<Void, Never>?
    var stallTask: Task<Void, Never>?
    var stallTimeout: Duration = .seconds(30)
    var system: PlaybackSystemIntegration?
    /// Until then, speeds other than the viewer's are what a room left behind.
    var speedSettles = 0.0
    /// Decibels the film is pressed down by while friends talk, and what the user's mpv.conf sets.
    var duck = 0.0
    var ownGain = 0.0
}

struct PropertyObservation {
    let id: UInt64
    let name: String
    let handler: @MainActor (String?) -> Void
}

public extension PlayerModel {
    /// Also call on quit after a window has already stopped playback.
    func flushViewingHistory() async { await session.viewing.flush() }

    /// Rewrites a request before it loads; nil = leave it. Gets the request after earlier rewriters.
    typealias RequestRewriter = @MainActor (PlaybackRequest) async -> PlaybackRequest?

    /// Register a rewriter run on every `load`, before track providers and `loadfile` (e.g. swap in a cached local
    /// file). The first non-nil result replaces the request; track providers and external subtitles then apply to it.
    @discardableResult
    func addRequestRewriter(_ rewriter: @escaping RequestRewriter) -> UUID {
        let id = UUID()
        requestRewriters.append((id, rewriter))
        return id
    }
    func removeRequestRewriter(_ id: UUID) { requestRewriters.removeAll { $0.0 == id } }

    /// Keep the player's controls visible while `hold` (e.g. a plugin popover is open). Release with `false`.
    func holdControls(_ id: String, _ hold: Bool) {
        if hold { controlHolds.insert(id) } else { controlHolds.remove(id) }
    }
    var controlsHeld: Bool { !controlHolds.isEmpty }

    /// Extra mpv options applied when the engine is created, after the engine's own (e.g. `["vo": "null"]` for headless
    /// checks, or debugging). Set before the first `load`.
    nonisolated(unsafe) static var engineOptionOverrides: [String: String] = [:]
    /// For checks: plays without becoming what the media keys control, and without reading or writing what the user has
    /// watched and chosen.
    nonisolated(unsafe) static var isRehearsal = false

    /// Seconds the short / long seek keys move (settings, defaults 10 / 60).
    var seekShortSeconds: Double { Settings.double(.seekShort, default: 10) }
    var seekLongSeconds: Double { Settings.double(.seekLong, default: 60) }

    /// The current item is audio (a music track, an audio file, or a file whose only picture is cover art): the app
    /// shows the mini player instead of the full-window `PlayerScreen`.
    var isAudioOnly: Bool {
        guard let request else { return false }
        if let kind = request.item?.kind { if kind == .track { return true }; if kind != .unknown { return hasNoVideoYet } }
        if Self.audioExtensions.contains(request.url.pathExtension.lowercased()) { return true }
        return hasNoVideoYet
    }

    /// Tracks are known and none is video (cover art isn't listed as video).
    private var hasNoVideoYet: Bool {
        !tracks.isEmpty && !tracks.contains { $0.kind == .video }
    }

    static let audioExtensions: Set<String> = ["mp3", "flac", "m4a", "aac", "wav", "aiff", "aif", "ogg", "oga", "opus",
                                                "ape", "alac", "wv", "dsf", "dff", "wma", "mka", "tta"]

    /// Retry the current request after an error.
    func retry() {
        guard var request else { return }
        if let place = room?.place {
            request.startPosition = place
            return _load(request, paused: true)
        }
        if session.started, duration > 0, position < duration { request.startPosition = position }
        _load(request)
    }

    func togglePictureInPicture() { surface?.pictureInPicture.toggle() }

    /// Apply and persist a subtitle look (`sub-scale`, `sub-pos`, `sub-font`, `sub-color`, `sub-outline-size`).
    func setSubtitleStyle(_ style: SubtitleStyle) {
        let previous = Dictionary(uniqueKeysWithValues: subtitleStyle.mpvProperties)
        subtitleStyle = style
        style.save()
        for (name, value) in style.mpvProperties where name != "sub-pos" && previous[name] != value {
            engine?.setProperty(name, string: value)
        }
        applyEffectiveSubtitlePosition()
    }

    /// Temporarily lifts text subtitles just above the floating control bar while controls are visible.
    func setControlsOverlayVisible(_ visible: Bool, windowHeight: CGFloat = 0) {
        let heightChanged = windowHeight > 0 && abs(windowHeight - controlsWindowHeight) > 4
        if windowHeight > 0 { controlsWindowHeight = windowHeight }
        guard controlsOverlayVisible != visible || (visible && heightChanged) else { return }
        controlsOverlayVisible = visible
        applyEffectiveSubtitlePosition()
    }

    var effectiveSubtitlePosition: Double {
        guard controlsOverlayVisible else { return subtitleStyle.position }
        #if os(iOS)
        // A phone on its side is low, and its bar takes more of it.
        let height = controlsWindowHeight > 0 ? Double(controlsWindowHeight) : 375.0
        let barClearancePct = max(60.0, min(91.0, (1.0 - 108.0 / height) * 100.0))
        #else
        let height = controlsWindowHeight > 0 ? Double(controlsWindowHeight) : 960.0
        let barClearancePct = max(84.0, min(91.0, (1.0 - 118.0 / max(height, 600.0)) * 100.0))
        #endif
        return min(subtitleStyle.position, barClearancePct)
    }

    private func applyEffectiveSubtitlePosition() {
        engine?.setProperty("sub-pos", double: effectiveSubtitlePosition)
        if isPaused { redrawPausedFrame() }
    }

    #if os(iOS)
    /// Something covers the right of the film: the subtitles go to the middle of the first `width` points of the screen, and
    /// lines of plain ones become short enough for it. Nil gives them the whole screen again.
    func setSubtitleRoom(_ width: Double?) {
        guard let surface else { return }
        let screen = surface.bounds.size, covered = width.map { max(0, screen.width - $0) } ?? 0
        surface.shiftSubtitles(by: -covered / 2)
        // Margins are measured on a canvas 720 high. 19 is what mpv begins with.
        let margin = covered > 0 && screen.height > 0 ? Int((covered / 2 + 16) * 720 / screen.height) : 19
        engine?.setProperty("sub-margin-x", string: String(margin))
        if isPaused { redrawPausedFrame() }
    }
    #endif

    /// Redrawing seeks in place, which takes mpv out of its end: the film would stand there paused and nothing would
    /// follow. So a finished film is left alone.
    internal func redrawPausedFrame() {
        if phase != .ended { engine?.redrawPausedFrame() }
    }

    /// The surface lost its picture. At the end that matters less than the state while something is about to follow.
    private func restoreLostPicture() {
        if phase == .ended {
            if case .next = episodeAction { return }
            if room?.isOver == false || PlaybackLauncher.shared.isResolving { return }
        }
        engine?.redrawPausedFrame()
    }

    /// Select the secondary subtitle track (`secondary-sid`), or nil to turn off dual subtitles.
    func selectSecondarySubtitle(_ id: Int?) {
        if let id, id == selectedSubtitle?.id { return }
        let before = secondarySubtitle
        session.generated.release(.secondary)
        showSubtitle(id, in: .secondary)
        rememberSubtitles(editingPrimary: false, before: before)
        if isPaused { redrawPausedFrame() }
    }

    /// Drop both per-show overrides and return to the selection mpv made for this file.
    func resetSubtitleSelection() { restoreSubtitleSelection(reset: true) }

    private func restoreSubtitleSelection(reset: Bool = false) {
        if reset { [SubtitleSlot.primary, .secondary].forEach { session.generated.release($0) } }
        let own = session.generated
        guard session.started, var desired = session.subtitleSelection
            .restore(tracks: tracks.filter { !own.isGenerated($0) }, reset: reset) else { return }
        if !reset {
            // A module's subtitle stays where it was put.
            if own.isGenerated(selectedSubtitle) { desired.primary = selectedSubtitle?.id }
            if own.isGenerated(secondarySubtitle) { desired.secondary = secondarySubtitleId }
        }
        guard desired.primary != selectedSubtitle?.id || desired.secondary != secondarySubtitleId else { return }
        // mpv rejects assigning a track to both slots. Release the previous upper track before swapping.
        if secondarySubtitleId != nil { showSubtitle(nil, in: .secondary) }
        showSubtitle(desired.primary, in: .primary)
        if let id = desired.secondary { showSubtitle(id, in: .secondary) }
        if isPaused { redrawPausedFrame() }
    }

    /// Load a local external subtitle file via `sub-add` and select it.
    func loadExternalSubtitle(_ url: URL) {
        let track = ExternalTrack(
            kind: .subtitle,
            url: url,
            title: url.deletingPathExtension().lastPathComponent,
            language: nil,
            select: true
        )
        session.subtitleSelection.addingFile(title: track.title)
        addExternal(track)
        if isPaused { redrawPausedFrame() }
        osdMessage = "已加载字幕：\(url.lastPathComponent)"
    }

    /// Change video zoom / aspect presentation mode (`fit`, `fill`, `16:9`, `4:3`).
    func setVideoZoomMode(_ mode: VideoZoomMode) {
        videoZoomMode = mode
        surface?.applyZoomMode(mode)
        osdMessage = "画面：\(mode.label)"
    }

    /// Waits until the picture is the one `livePosition` speaks of, for `limit` at most. Returns at once when no seek is
    /// under way. Ask `confirmed` for the position once the picture is taken.
    func placeForScreenshot(limit: Duration = .seconds(1.5)) async -> ScreenshotPlace {
        let load = session.loadToken
        let deadline = ContinuousClock.now.advanced(by: limit)
        while !isPictureSettled, session.loadToken == load, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return ScreenshotPlace(load: load, seek: session.seekToken, position: isPictureSettled ? livePosition : nil)
    }

    /// nil when it isn't certain: the seek never arrived, or another one began while the picture was taken.
    func confirmed(_ place: ScreenshotPlace) -> Double? {
        guard session.loadToken == place.load, session.seekToken == place.seek, isPictureSettled else { return nil }
        return place.position
    }

    /// The new picture reaches the screen a moment after mpv reports the end of a seek.
    var isPictureSettled: Bool {
        session.seekTarget == nil && !session.seeking && ProcessInfo.processInfo.systemUptime - session.seekEnded >= 0.08
    }

    /// macOS 14.4+ exposes the displayed video and subtitle layers for both hardware and software decoding.
    /// The older mpv fallback can only capture one variant. Do not pair two successive frames.
    func captureScreenshotFrame(includeSubtitles: Bool) async -> ScreenshotFrame? {
        guard let engine, request != nil else { return nil }
        let token = session.loadToken
        // AVFoundation can briefly expose no display buffer while a new surface
        // is being presented. Only retry the initial read, never preview edits.
        if #available(macOS 14.4, *) {
            for delay in [0, 16, 32, 48] {
                if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                guard !Task.isCancelled, self.engine === engine, session.loadToken == token else { return nil }
                if let frame = FrameCapture.capture(displayLayer: engine.surface.renderLayer) { return frame }
            }
        }
        guard let frame = await captureRawFrame(includeSubtitles: includeSubtitles),
              self.engine === engine, session.loadToken == token else { return nil }
        return ScreenshotFrame(video: frame, subtitled: nil)
    }

    /// Captures the current video frame as a `CGImage` (for watermarking and preview toast).
    func captureRawFrame(includeSubtitles: Bool) async -> CGImage? {
        guard let engine, request != nil else { return nil }
        let box = await withCheckedContinuation { continuation in
            engine.captureImage(includeSubtitles: includeSubtitles) { continuation.resume(returning: $0) }
        }
        return box.value
    }

    /// Returns a unique, sanitized PNG file URL inside `screenshotFolder` (appends `_2`, `_3` on collision). It is taken
    /// from then on, also while nothing has been written there yet.
    func nextScreenshotURL() -> URL {
        let folder = Self.screenshotFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var title = request?.title ?? "Aroha"
        if let label = request?.item?.episodeLabel { title += " " + label.replacingOccurrences(of: ":", with: "") }
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let safeTitle = String(
            title.components(separatedBy: invalid).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .prefix(48)
        )
        let stem = safeTitle.isEmpty ? "Aroha" : safeTitle
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let stamp = formatter.string(from: Date())
        var candidate = folder.appendingPathComponent("\(stem)_\(stamp).png")
        var idx = 1
        // A name holds the second it was given in, so only those of the same second can meet.
        if Self.givenNames.stamp != stamp { Self.givenNames = (stamp, []) }
        while Self.givenNames.paths.contains(candidate.path) || FileManager.default.fileExists(atPath: candidate.path) {
            idx += 1
            candidate = folder.appendingPathComponent("\(stem)_\(stamp)_\(idx).png")
        }
        Self.givenNames.paths.insert(candidate.path)
        return candidate
    }

    /// Next subtitle track (… → off → first …).
    func cycleSubtitle() {
        let subs = tracks.filter { $0.kind == .subtitle }
        guard !subs.isEmpty else { osdMessage = "无字幕"; return }
        let index = subs.firstIndex { $0.isSelected }
        let next: Track? = index.map { $0 + 1 < subs.count ? subs[$0 + 1] : nil } ?? subs.first
        selectTrack(.subtitle, id: next?.id)
        osdMessage = "字幕：\(next?.displayTitle ?? "关闭")"
    }

    func cycleAudio() {
        let audio = tracks.filter { $0.kind == .audio }
        guard audio.count > 1 else { osdMessage = audio.first.map { "音轨：\($0.displayTitle)" } ?? "无音轨"; return }
        let index = audio.firstIndex { $0.isSelected } ?? -1
        let next = audio[(index + 1) % audio.count]
        selectTrack(.audio, id: next.id)
        osdMessage = "音轨：\(next.displayTitle)"
    }

    /// Screenshot with the user's subtitle setting (`SettingKey.screenshotIncludeSubtitles`, default `false`).
    func screenshot(ago: Double = 0) async -> URL? {
        await screenshot(includeSubtitles: Settings.bool(.screenshotIncludeSubtitles, default: false), ago: ago)
    }

    /// Whether `screenshot` can go back in time. It holds on to the pictures of a few seconds, so only while it is of use.
    var keepsRecentPictures: Bool {
        get { session.history != nil }
        set {
            guard newValue != keepsRecentPictures else { return }
            session.history?.stop()
            session.history = newValue ? FrameHistory(self) : nil
        }
    }

    /// Where screenshots go: `SettingKey.screenshotFolder` or `~/Pictures/Aroha`.
    static var screenshotFolder: URL {
        let custom = Settings.string(.screenshotFolder, default: "")
        if !custom.isEmpty { return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true) }
        return ArohaPaths.screenshots
    }
}

extension PlayerModel {
    /// The screenshot files named in the current second.
    private static var givenNames: (stamp: String, paths: Set<String>) = ("", [])

    // MARK: Load / stop

    /// `paused`: a room starts it when everyone is there.
    func _load(_ request: PlaybackRequest, paused: Bool = false) {
        session.viewing.begin(.playback(request))
        if let previous = self.request, session.started, !session.endedSent {
            emit(.ended(previous, position: position, completed: false))
        }
        session.loadTask?.cancel()
        // Rewriters and subtitle providers can await the network before the replacement is issued.
        engine?.setPaused(true)
        session.loadToken += 1
        let token = session.loadToken
        session.started = false
        session.endedSent = false
        session.lastTickSecond = -1
        session.actions.reset()
        session.eof = false
        clearSeekTarget()
        session.pausedForCache = false
        session.seeking = false
        self.request = request
        phase = .loading
        isPaused = paused
        watchForStall()
        position = request.startPosition
        duration = request.source?.duration ?? 0
        buffered = 0
        tracks = []
        secondarySubtitleId = nil
        session.stopReads()
        session.generated.clear()
        session.slotRequests = [:]
        session.subtitleSelection = SubtitleSelection(request: request)
        chapters = request.chapters
        session.chapterMarkers = Self.markers(fromChapters: request.chapters, duration: duration)
        activeMarker = nil
        video = .init()
        stats = .init()
        isBuffering = false
        let providers = Array(trackProviders.values)
        let rewriters = requestRewriters.map(\.1)
        session.loadTask = Task { @MainActor in
            var request = request
            for rewriter in rewriters {
                guard !Task.isCancelled else { return }
                if let rewritten = await rewriter(request) { request = rewritten; break }
            }
            guard token == self.session.loadToken else { return }
            if self.request != request { self.request = request }
            let provided = await Self.runProviders(providers, request: request)
            guard token == self.session.loadToken, self.request == request else { return }
            self.session.loadTask = nil
            let engine = self.ensureEngine()
            // Plugins set options (shaders, vf) here, before loadfile.
            self.emit(.willLoad(request))
            engine.load(MpvEngine.Load(
                token: token,
                access: FilmAccess(request),
                startPosition: request.startPosition,
                title: [request.title, request.subtitle].compactMap { $0 }.joined(separator: " · "),
                properties: Self.perFileProperties(),
                external: request.externalSubtitles + provided,
                paused: self.isPaused
            ))
            Log.info("player", "load \(request.title) at \(Int(request.startPosition)) s, \(provided.count) provided tracks")
        }
        room?.playerChanged()
    }

    /// `keepingPendingStart`: only what is open ends; what was picked after it still opens, by the viewer or by a room.
    func _stop(keepingPendingStart: Bool = false) {
        let keepsRoomsEpisode = keepingPendingStart || room?.closed() ?? false
        session.viewing.finish()
        session.actions.reset()
        if self === PlayerModel.shared, !keepingPendingStart { PlaybackLauncher.shared.cancelPendingStart(keepingRoom: keepsRoomsEpisode) }
        guard request != nil || engine != nil else { return }
        if let request, session.started, !session.endedSent {
            session.endedSent = true
            emit(.ended(request, position: position, completed: false))
        }
        session.loadToken += 1
        session.loadTask?.cancel()
        session.loadTask = nil
        session.stallTask?.cancel()
        session.stallTask = nil
        session.engineToken += 1
        session.started = false
        clearSeekTarget()
        engine?.release()
        engine = nil
        surface = nil
        surfaceGeneration += 1
        request = nil
        phase = .idle
        isPaused = true
        isBuffering = false
        position = 0
        duration = 0
        buffered = 0
        tracks = []
        secondarySubtitleId = nil
        session.stopReads()
        session.generated.clear()
        session.slotRequests = [:]
        videoZoomMode = .fit
        controlsOverlayVisible = false
        controlsWindowHeight = 0
        chapters = []
        activeMarker = nil
        canPictureInPicture = false
        isPictureInPicture = false
        playbackRate = 1
        systemIntegration.update(self)
        room?.playerChanged()
    }

    /// A missing first frame or a stalled demuxer must eventually give the user a retry/close action.
    private func watchForStall() {
        session.stallTask?.cancel()
        session.stallTask = nil
        guard phase == .loading || phase == .buffering else { return }
        let timeout = session.stallTimeout
        session.stallTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled, let self, self.phase == .loading || self.phase == .buffering else { return }
            self.session.loadToken += 1
            self.session.loadTask?.cancel()
            self.session.loadTask = nil
            self.engine?.stop()
            let reason = self.phase == .loading ? "等待播放超时" : "缓冲超时"
            self.handle(.endFile(error: reason + "，请检查片源或网络后重试"))
        }
    }

    private func clearSeekTarget() {
        session.seekTarget = nil
        session.unsentSeek = nil
        session.seekTargetTask?.cancel()
        session.seekTargetTask = nil
    }

    private static func runProviders(_ providers: [TrackProvider], request: PlaybackRequest) async -> [ExternalTrack] {
        guard !providers.isEmpty else { return [] }
        let tasks = providers.map { provider in Task { @MainActor in await provider(request) } }
        // A provider that takes too long is cancelled rather than holding the file back forever.
        let deadline = Task { @MainActor in
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { tasks.forEach { $0.cancel() } }
        }
        var all: [ExternalTrack] = []
        await withTaskCancellationHandler {
            for task in tasks { all += await task.value }
        } onCancel: {
            tasks.forEach { $0.cancel() }
        }
        deadline.cancel()
        return all
    }

    private static func perFileProperties() -> [(String, String)] {
        var props: [(String, String)] = [
            ("hwdec", Settings.bool(.hardwareDecoding, default: true) ? "videotoolbox" : "no"),
            ("audio-delay", String(Settings.double(.audioDelay, default: 0))),
        ]
        let alang = Settings.string(.defaultAudioLanguage, default: "")
        if !alang.isEmpty { props.append(("alang", alang)) }
        // An mpv handle can play many episodes. Do not inherit numeric track IDs or a stale language list.
        props.append(("sid", "auto"))
        props.append(("secondary-sid", "no"))
        props.append(("slang", Settings.string(.defaultSubtitleLanguage, default: SubtitleStyle.defaultLanguages)))
        return props
    }

    // MARK: Engine

    var systemIntegration: PlaybackSystemIntegration {
        if let system = session.system { return system }
        let system = PlaybackSystemIntegration()
        session.system = system
        return system
    }

    @discardableResult
    func ensureEngine() -> MpvEngine {
        if let engine { return engine }
        if let stored = UserDefaults.standard.object(forKey: "player.volume") as? Double { volume = stored }
        let surface = VideoSurface()
        surface.pictureInPicture.onPlay = { [weak self] in self?.play() }
        surface.pictureInPicture.onPause = { [weak self] in self?.pause() }
        surface.pictureInPicture.isPlaying = { [weak self] in !(self?.showsPlay ?? true) }
        surface.pictureInPicture.onActiveChange = { [weak self] in self?.isPictureInPicture = $0 }
        surface.onNeedsRedrawPausedFrame = { [weak self] in self?.restoreLostPicture() }
        #if os(iOS)
        surface.pictureInPicture.place = { [weak self] in (self?.position ?? 0, self?.duration ?? 0) }
        surface.pictureInPicture.onSkip = { [weak self] in self?.seek(by: $0) }
        surface.pictureInPicture.onClose = { [weak self] in self?.stop() }
        #endif
        surface.applyZoomMode(videoZoomMode)
        session.engineToken += 1
        let token = session.engineToken
        let engine = MpvEngine(surface: surface, startup: Self.startup(style: subtitleStyle, volume: volume)) { [weak self] load, event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // An old file's callbacks can still be in flight on the same engine.
                    guard let self, self.session.engineToken == token else { return }
                    if load != self.session.loadToken {
                        guard case .startupFailed = event else { return }
                    }
                    self.handle(event)
                }
            }
        }
        self.engine = engine
        self.surface = surface
        surfaceGeneration += 1
        for observation in propertyObservers.values { engine.observe(id: observation.id, name: observation.name) }
        for (name, value) in session.pendingProperties { engine.setProperty(name, string: value) }
        session.pendingProperties = []
        if room != nil {
            engine.keepTempo(true)
            engine.setRate(playbackRate, around: speed)
        }
        session.ownGain = MpvUserConfig.parse(Settings.string(.mpvConf, default: "")).last { $0.0 == "volume-gain" }.flatMap { Double($0.1) } ?? 0
        if session.duck != 0 { duck(by: session.duck) }
        _ = systemIntegration
        return engine
    }

    static func startup(style: SubtitleStyle, volume: Double) -> MpvEngine.Startup {
        #if os(iOS)
        let sound = "audiounit,avfoundation", ahead = "100MiB", behind = "30MiB"
        #else
        let sound = "coreaudio,avfoundation", ahead = "200MiB", behind = "60MiB"
        #endif
        var options: [(String, String)] = [
            ("vo", "avfoundation"),
            // Subtitles on the VO's own layer next to the display layer, not a Core Image composite of every frame.
            ("avfoundation-composite-osd", "no"),
            // Samples carry mpv's display time against a free-running timebase (no clock jumps on seek / stop).
            ("avfoundation-presentation", "host"),
            ("ao", sound),
            ("hwdec-codecs", "all"),
            ("hwdec-software-fallback", "yes"),
            ("target-colorspace-hint", "auto"),
            // The end is a state: a seek after it works; `eof-reached` reports it.
            ("keep-open", "yes"),
            ("idle", "yes"),
            ("volume-max", "150"),
            ("stop-screensaver", "no"),
            ("input-default-bindings", "no"),
            ("input-vo-keyboard", "no"),
            ("osc", "no"),
            ("ytdl", "no"),
            ("load-stats-overlay", "no"), ("load-console", "no"), ("load-auto-profiles", "no"), ("load-select", "no"),
            ("load-positioning", "no"), ("load-commands", "no"), ("load-context-menu", "no"), ("load-scripts", "no"),
            ("demuxer-max-bytes", ahead),
            ("demuxer-max-back-bytes", behind),
            ("cache-pause-wait", "1"),
            // A jump asks the server anew. Without these one lost connection or 502 loses the jump, and the film goes on
            // from where it was. Waits 0, 1 and 3 seconds; also what a server that is really gone costs before the error.
            ("stream-lavf-o", "reconnect_on_network_error=1,reconnect_on_http_error=[502,503,504],reconnect_delay_max=3"),
            ("screenshot-directory", PlayerModel.screenshotFolder.path),
            ("screenshot-format", "png"),
            // Music: cover art isn't shown as video (no video output opens for an audio file).
            ("audio-display", "no"),
        ]
        if let fonts = SubtitleFonts.directory {
            options += [("sub-fonts-dir", fonts), ("sub-fallback-font", SubtitleFonts.bundledFamily)]
        }
        options += style.mpvProperties.filter { $0.0 != "sub-font" || !$0.1.isEmpty }
        for (name, value) in engineOptionOverrides {
            options.removeAll { $0.0 == name }
            options.append((name, value))
        }
        return MpvEngine.Startup(options: options, userConfig: MpvUserConfig.parse(Settings.string(.mpvConf, default: "")), volume: volume)
    }

    // MARK: Events from the engine

    /// A change in one of these makes the room look at the player right away.
    private static let roomProperties: Set<String> = ["pause", "speed", "paused-for-cache", "seeking", "eof-reached", "duration"]

    private func tellRoom(about event: MpvEngine.Event) {
        guard let room else { return }
        switch event {
        case .properties(let values): if !Self.roomProperties.isDisjoint(with: values.keys) { room.playerChanged() }
        case .started, .seeked, .seekFailed: room.playerChanged()
        case .endFile, .startupFailed: room.loadFailed()
        case .observed, .fileLoaded: break
        }
    }

    func handle(_ event: MpvEngine.Event) {
        defer { tellRoom(about: event) }
        switch event {
        case .properties(let values):
            apply(values)
        case .observed(let values):
            for (id, value) in values {
                for observation in propertyObservers.values where observation.id == id { observation.handler(value) }
            }
        case .fileLoaded:
            break
        case .started:
            clearSeekTarget()
            guard let request, !session.started else { return }
            session.started = true
            phase = isPaused ? .paused : .playing
            if !isPaused, !isBuffering {
                session.viewing.sample(position: position, duration: duration, speed: speed)
            }
            watchForStall()
            canPictureInPicture = surface?.pictureInPicture.possible ?? false
            engine?.setProperty("sub-pos", double: effectiveSubtitlePosition)
            restoreSubtitleSelection()
            session.generated.waiting.forEach(addExternal)
            emit(.started(request, video))
            updateMarker()
            systemIntegration.update(self)
        case .seeked(let token):
            guard session.started, session.seekTarget == nil || token == session.seekToken else { return }
            session.seekEnded = ProcessInfo.processInfo.systemUptime
            clearSeekTarget()
            emit(.seeked(position))
            systemIntegration.update(self)
        case .seekFailed(let token):
            guard token == session.seekToken, session.seekTarget != nil else { return }
            clearSeekTarget()
            osdMessage = "跳转失败，请重试"
        case .endFile(let error):
            clearSeekTarget()
            guard let error, request != nil else { return }
            session.viewing.finish()
            phase = .failed(error)
            session.actions.reset()
            activeMarker = nil
            watchForStall()
            isPaused = true
            isBuffering = false
            systemIntegration.update(self)
        case .startupFailed(let message):
            session.viewing.finish()
            phase = .failed("播放器启动失败：\(message)")
            watchForStall()
            isPaused = true
            session.engineToken += 1
            engine?.release()
            engine = nil
            surface = nil
        }
    }

    private func apply(_ values: [String: MpvValue]) {
        var pauseChanged = false
        let previouslyPlaying = phase == .playing && !isBuffering && !isPaused && session.seekTarget == nil
        let previousSpeed = speed
        for (name, value) in values {
            switch name {
            case "time-pos":
                if let v = value.double, session.seekTarget == nil { position = v }
            case "duration":
                if let v = value.double, v > 0 { duration = v; session.chapterMarkers = Self.markers(fromChapters: chapters, duration: v) }
            case "pause":
                if let v = value.flag, v != isPaused { isPaused = v; pauseChanged = true }
            case "paused-for-cache", "seeking":
                // Recomputed below from both.
                break
            case "demuxer-cache-duration": buffered = value.double ?? 0
            case "speed":
                // What a room orders is known already, and what it does to catch up is nobody's choice.
                guard let v = value.double, room?.steers != true else { break }
                if v != playbackRate { playbackRate = v }
                if v != speed, ProcessInfo.processInfo.systemUptime < session.speedSettles { break }
                show(speed: v)
            case "volume": if let v = value.double { volume = v }
            case "mute": if let v = value.flag { isMuted = v }
            case "track-list": tracks = Self.parseTracks(value.string)
            case "secondary-sid":
                if let s = value.string, let id = Int(s) {
                    secondarySubtitleId = id
                } else {
                    secondarySubtitleId = nil
                }
            case "chapter-list":
                let parsed = Self.parseChapters(value.string)
                if !parsed.isEmpty || request?.chapters.isEmpty != false { chapters = parsed.isEmpty ? (request?.chapters ?? []) : parsed }
                session.chapterMarkers = Self.markers(fromChapters: chapters, duration: duration)
            case "video-params": applyVideoParams(value.string)
            case "container-fps": if let v = value.double { video.fps = v }
            case "estimated-vf-fps": stats.estimatedVFFPS = value.double ?? 0
            case "display-fps": stats.displayFPS = value.double ?? 0
            case "frame-drop-count": stats.droppedFrames = Int(value.int ?? 0)
            case "decoder-frame-drop-count": stats.decoderDroppedFrames = Int(value.int ?? 0)
            case "avsync": stats.avsync = value.double ?? 0
            case "video-bitrate": stats.bitrate = value.double ?? 0
            case "hwdec-current": video.hwdec = value.string
            case "video-codec": video.codec = value.string
            default: break
            }
        }
        if values["track-list"] != nil || values["secondary-sid"] != nil { keepSlotRequests() }
        if values["track-list"] != nil {
            settleGeneratedSubtitles()
            restoreSubtitleSelection()
        }
        if let v = values["paused-for-cache"]?.flag { session.pausedForCache = v }
        if let v = values["seeking"]?.flag {
            if session.seeking, !v { session.seekEnded = ProcessInfo.processInfo.systemUptime }
            session.seeking = v
        }
        let buffering = session.pausedForCache || session.seeking
        if buffering != isBuffering { isBuffering = buffering }
        stats.cacheSeconds = buffered
        // A single batch can contain both EOF and the final time-pos. Resolve them
        // after reading all fields so dictionary order cannot drop the last segment.
        let ending = values["eof-reached"]?.flag == true && !session.eof
        if let eof = values["eof-reached"]?.flag {
            session.eof = eof
            // It has left its end, and may be back there already: of two changes in a row only the last is reported.
            if phase == .ended, !eof || ending, let request {
                session.viewing.begin(.playback(request))
                session.endedSent = false
                phase = isPaused ? .paused : .playing
            }
        }
        if session.started, !isFailed, phase != .ended {
            let playing = !isPaused && !isBuffering && session.seekTarget == nil
            let advanced = values["time-pos"]?.double != nil && !session.seeking && session.seekTarget == nil
            if (advanced && (previouslyPlaying || playing)) || (playing && (!previouslyPlaying || speed != previousSpeed)) {
                session.viewing.sample(position: position, duration: duration, speed: speed)
            }
            if ending { session.viewing.finish() }
            else if !playing && previouslyPlaying { session.viewing.interrupt() }
        }
        if ending { reachedEnd() }
        if session.started, phase != .ended, !isFailed {
            let next: PlayerPhase = isBuffering && !isPaused ? .buffering : (isPaused ? .paused : .playing)
            if phase != next { phase = next; watchForStall() }
        }
        if pauseChanged, session.started {
            emit(.paused(isPaused))
            systemIntegration.update(self)
            surface?.pictureInPicture.playingChanged()
        }
        if values["time-pos"] != nil, session.seekTarget == nil { positionChanged() }
    }

    var isFailed: Bool { if case .failed = phase { return true }; return false }

    private func applyVideoParams(_ json: String?) {
        guard let json, let data = json.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        video.width = (dict["dw"] as? NSNumber ?? dict["w"] as? NSNumber)?.intValue ?? 0
        video.height = (dict["dh"] as? NSNumber ?? dict["h"] as? NSNumber)?.intValue ?? 0
        video.pixelFormat = (dict["hw-pixelformat"] as? String) ?? (dict["pixelformat"] as? String)
        let gamma = dict["gamma"] as? String
        video.isHDR = gamma == "pq" || gamma == "hlg" || ((dict["sig-peak"] as? NSNumber)?.doubleValue ?? 0) > 1
    }

    private func positionChanged() {
        guard request != nil, session.started else { return }
        let second = Int(position)
        if second != session.lastTickSecond, !isPaused {
            session.lastTickSecond = second
            emit(.tick(position: position, duration: duration))
            if second % 15 == 0 { systemIntegration.update(self) }
        }
        updateMarker()
    }

    /// The recorder saw normal playback past 90 % for long enough.
    func watchRuleMet() {
        guard let request, session.started else { return }
        emit(.nearlyFinished(request))
    }

    private func reachedEnd() {
        session.actions.clear()
        activeMarker = nil
        phase = .ended
        watchForStall()
        isBuffering = false
        guard let request, !session.endedSent else { return }
        session.endedSent = true
        // Opened behind its end, by a room long past it, and never played: nobody watched this to the end.
        let played = request.startPosition < duration - 0.5 || duration <= 0 || session.lastTickSecond >= 0
        emit(.ended(request, position: duration > 0 ? duration : position, completed: played))
        systemIntegration.update(self)
    }

    // MARK: Commands

    func _setPaused(_ paused: Bool) {
        if phase == .loading {
            isPaused = paused
            if session.loadTask != nil { return }
        }
        if phase == .ended, !paused, session.seekTarget == nil {
            // Play again from the start.
            _seek(to: 0, relative: false)
        }
        guard let engine else { return }
        // At its end mpv pauses again as soon as it resumes, so a seek away from there has to come first.
        if !paused { sendSeek() }
        engine.setPaused(paused)
    }

    // MARK: In a room

    /// Better than `position`, which comes only a few times a second. While a seek is under way, where it goes.
    var livePosition: Double {
        if let target = session.seekTarget { return target }
        return session.started ? engine?.livePosition ?? position : position
    }

    /// The speed the viewers chose.
    func show(speed value: Double) {
        guard value != speed else { return }
        speed = value
        emit(.speedChanged(value))
        systemIntegration.update(self)
    }

    /// The rate the film runs at. `settle`: a new speed, not a correction.
    func setRate(_ rate: Double, settle: Bool) {
        playbackRate = rate
        if settle { engine?.setSpeed(rate) } else { engine?.setRate(rate, around: speed) }
    }

    /// Back to the viewer's speed, whatever the room was doing.
    func endCorrection() {
        session.speedSettles = ProcessInfo.processInfo.systemUptime + 1
        setRate(speed, settle: false)
        engine?.keepTempo(false)
    }

    /// The play buttons outside the window show what a press would do, and the room has just changed that.
    func roomPaused() {
        systemIntegration.update(self)
        surface?.pictureInPicture.playingChanged()
    }

    /// Somebody else skipped the credits this film was in: it counts as seen here as well. True when they reach to the
    /// end of the file.
    func creditsSkipped(to target: Double) -> Bool {
        guard let request, session.started, let marker = EpisodeActions
            .resolve(request.markers + session.chapterMarkers, fallback: [], duration: duration)
            .first(where: { $0.kind == .credits && livePosition >= $0.start && livePosition < $0.end && target >= $0.end - 0.6 }) else { return false }
        session.viewing.skipCredits(from: marker.start, at: livePosition)
        return marker.end >= duration - 0.5
    }

    /// Presses the film down while friends talk: 0 or negative. The viewer's volume stays as it is.
    public func duck(by decibels: Double) {
        session.duck = decibels
        engine?.setProperty("volume-gain", double: session.ownGain + decibels)
    }

    func _seek(to seconds: Double, relative: Bool) {
        guard engine != nil, session.started, !isFailed, seconds.isFinite else { return }
        session.viewing.interrupt()
        if phase == .ended {
            session.actions.clear()
            // Whatever mpv says about its end from here on is news.
            session.eof = false
        }
        session.actions.skippedToEnd = false
        var target = relative ? position + seconds : seconds
        if duration > 0 { target = min(target, max(duration - 0.5, 0)) }
        target = max(target, 0)
        position = target
        session.seekTarget = target
        session.unsentSeek = target
        session.seekToken += 1
        session.seekTargetTask?.cancel()
        session.seekTargetTask = Task { @MainActor [weak self] in
            // Reflect every key press immediately, but only decode the final target of a burst.
            try? await Task.sleep(for: .milliseconds(45))
            guard !Task.isCancelled else { return }
            self?.sendSeek()
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, let self else { return }
            self.session.seekTarget = nil
            self.session.seekTargetTask = nil
        }
        updateMarker()
    }

    private func sendSeek() {
        guard let target = session.unsentSeek else { return }
        session.unsentSeek = nil
        engine?.seek(to: target, token: session.seekToken)
    }

    func _setProperty(_ name: String, _ value: Any) {
        switch value {
        case let v as Double:
            switch name {
            case "volume":
                let v = min(max(v, 0), 150)
                volume = v
                UserDefaults.standard.set(v, forKey: "player.volume")
                engine?.setProperty(name, double: v)
            case "speed":
                let v = min(max(v, 0.25), 4)
                session.speedSettles = 0
                engine?.setSpeed(v)
            default:
                engine?.setProperty(name, double: v)
            }
        case let v as Bool:
            if name == "mute" { isMuted = v }
            engine?.setProperty(name, string: v ? "yes" : "no")
        default:
            _setPropertyString(name, "\(value)")
        }
    }

    /// Every change of a subtitle slot. It counts at once and until mpv has answered; then mpv's word does, also when it
    /// could not show the track.
    func showSubtitle(_ id: Int?, in slot: SubtitleSlot) {
        session.slotRequestCount += 1
        let number = session.slotRequestCount
        session.slotRequests[slot] = (id, number)
        keepSlotRequests()
        guard let engine else {
            session.slotRequests[slot] = nil
            return
        }
        // Before the track goes there: mpv strips the upper subtitle of its looks, and a small line would come out large.
        if slot == .secondary, let id,
           !MpvUserConfig.parse(Settings.string(.mpvConf, default: "")).contains(where: { $0.0 == "secondary-sub-ass-override" }) {
            let isOwn = session.generated.isGenerated(tracks.first { $0.kind == .subtitle && $0.id == id })
            engine.setProperty("secondary-sub-ass-override", string: isOwn ? "scale" : "strip")
        }
        let answer = slot == .primary ? "track-list" : "secondary-sid"
        engine.setProperty(slot == .primary ? "sid" : "secondary-sid", string: id.map(String.init) ?? "no", reading: answer) { [weak self] value in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.session.slotRequests[slot]?.number == number else { return }
                    self.session.slotRequests[slot] = nil
                    if let value { self.apply([answer: MpvValue(string: value)]) }
                }
            }
        }
    }

    private func keepSlotRequests() {
        if let request = session.slotRequests[.primary] {
            tracks = tracks.map { track in
                var track = track
                if track.kind == .subtitle { track.isSelected = track.id == request.id }
                return track
            }
        }
        if let request = session.slotRequests[.secondary] { secondarySubtitleId = request.id }
    }

    func _selectTrack(_ kind: Track.Kind, id: Int?) {
        if kind == .subtitle {
            let before = selectedSubtitle
            session.generated.release(.primary)
            if let id, id == secondarySubtitleId { showSubtitle(nil, in: .secondary) }
            showSubtitle(id, in: .primary)
            rememberSubtitles(editingPrimary: true, before: before)
            // A paused frame keeps the old subtitles until it is decoded again.
            if isPaused { redrawPausedFrame() }
            return
        }
        tracks = tracks.map { t in
            var t = t
            if t.kind == kind { t.isSelected = t.id == id }
            return t
        }
        engine?.setProperty(kind == .video ? "vid" : "aid", string: id.map(String.init) ?? "auto")
    }

    func _addExternal(_ track: ExternalTrack) { engine?.addExternal(track) }

    func _setPropertyString(_ name: String, _ value: String) {
        if let engine {
            engine.setProperty(name, string: value)
        } else {
            session.pendingProperties.removeAll { $0.0 == name }
            session.pendingProperties.append((name, value))
        }
    }

    func _command(_ args: [String]) { engine?.command(args) }

    func _getProperty(_ name: String) async -> String? {
        guard let engine else { return nil }
        return await withCheckedContinuation { continuation in
            engine.getProperty(name) { continuation.resume(returning: $0) }
        }
    }

    func _observe(_ name: String, _ handler: @escaping @MainActor (String?) -> Void) -> UUID {
        let uuid = UUID()
        session.nextObserveId += 1
        let observation = PropertyObservation(id: session.nextObserveId, name: name, handler: handler)
        propertyObservers[uuid] = observation
        engine?.observe(id: observation.id, name: name)
        return uuid
    }

    func _unobserve(_ id: UUID) {
        guard let observation = propertyObservers.removeValue(forKey: id) else { return }
        engine?.unobserve(id: observation.id)
    }

    func _screenshot(includeSubtitles: Bool, ago: Double) async -> URL? {
        guard let engine, request != nil else { return nil }
        if ago > 0, let moment = session.history?.moment(ago: ago), let request, let frame = FrameCapture.draw(moment.shown) {
            let file = nextScreenshotURL(), image = includeSubtitles ? frame.subtitled ?? frame.video : frame.video
            let ok = await Task.detached { FrameCapture.write(image, to: file) }.value
            return await finished(file, ok, ScreenshotMetadata(request, position: moment.position))
        }
        let place = await placeForScreenshot()
        guard self.engine === engine, session.loadToken == place.load, let request else { return nil }
        let file = nextScreenshotURL()
        let ok = await withCheckedContinuation { continuation in
            engine.screenshot(to: file, includeSubtitles: includeSubtitles) { continuation.resume(returning: $0) }
        }
        return await finished(file, ok, ScreenshotMetadata(request, position: confirmed(place)))
    }

    /// The file is complete, whichever way it was written.
    private func finished(_ file: URL, _ ok: Bool, _ metadata: ScreenshotMetadata) async -> URL? {
        if ok { await Task.detached { _ = metadata.embed(in: file) }.value }
        osdMessage = ok ? "已截图" : "截图失败"
        if ok { Log.info("player", "screenshot \(file.lastPathComponent)") }
        return ok ? file : nil
    }

    // MARK: Parsing

    static let trackKinds: [String: Track.Kind] = ["video": .video, "audio": .audio, "sub": .subtitle]

    static func parseTracks(_ json: String?) -> [Track] {
        guard let json, let data = json.data(using: .utf8),
              let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        return list.compactMap { t in
            guard let id = (t["id"] as? NSNumber)?.intValue, let type = t["type"] as? String,
                  let kind = Self.trackKinds[type] else { return nil }
            if kind == .video, (t["albumart"] as? Bool) == true { return nil }
            var track = Track(id: id, kind: kind, title: t["title"] as? String, language: t["lang"] as? String,
                              codec: t["codec"] as? String, isExternal: (t["external"] as? Bool) ?? false,
                              // Both subtitle slots report selected=true. The menu's active row must denote the lower one.
                              isSelected: (t["selected"] as? Bool) == true && (t["main-selection"] as? Int ?? 0) == 0,
                              isDefault: (t["default"] as? Bool) ?? false)
            track.file = t["external-filename"] as? String
            track.stream = (t["ff-index"] as? NSNumber)?.intValue
            return track
        }
    }

    static func parseChapters(_ json: String?) -> [Chapter] {
        guard let json, let data = json.data(using: .utf8),
              let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        return list.compactMap { c in
            guard let time = (c["time"] as? NSNumber)?.doubleValue else { return nil }
            return Chapter(start: time, title: c["title"] as? String)
        }
    }

    /// Intro / credits from chapters named like "Opening" / "OP" / "片头" and "Ending" / "ED" / "片尾".
    static func markers(fromChapters chapters: [Chapter], duration: Double) -> [Marker] {
        var result: [Marker] = []
        for (index, chapter) in chapters.enumerated() {
            guard let title = chapter.title?.lowercased() else { continue }
            // The last chapter has no known boundary. A scene can follow an unmarked ending.
            guard index + 1 < chapters.count else { continue }
            let end = chapters[index + 1].start
            guard end > chapter.start else { continue }
            let words = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            if words.contains("opening") || words.contains("op") || title.contains("片头") || words.contains("intro") || title.contains("オープニング") {
                result.append(Marker(kind: .intro, start: chapter.start, end: end))
            } else if words.contains("ending") || words.contains("ed") || title.contains("片尾") || words.contains("credits") || title.contains("エンディング") {
                result.append(Marker(kind: .credits, start: chapter.start, end: end))
            }
        }
        return result
    }
}

/// The user's mpv.conf text: `name=value` lines (a leading `--` allowed), `#` comments, `name` alone = `yes`.
enum MpvUserConfig {
    static func parse(_ text: String) -> [(String, String)] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            var line = stripComment(raw.trimmingCharacters(in: .whitespaces)).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("--") { line.removeFirst(2) }
            guard !line.isEmpty, !line.hasPrefix("[") else { return nil }
            guard let eq = line.firstIndex(of: "=") else { return (line, "yes") }
            let name = line[..<eq].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2,
               (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
                value = String(value.dropFirst().dropLast())
            }
            return name.isEmpty ? nil : (name, value)
        }
    }

    /// Strips a `#` comment, but not from a value in quotes, so that `sub-color="#FFFFFF"` survives. Quotes count only
    /// at the start of the value: the apostrophe in `osd-msg1=It's on # note` opens nothing.
    private static func stripComment(_ line: String) -> String {
        var quote: Character?
        var escaped = false
        var seenEquals = false, startsValue = false
        for index in line.indices {
            let ch = line[index]
            if escaped {
                escaped = false
            } else if let q = quote {
                if q == "\"", ch == "\\" { escaped = true }
                else if ch == q { quote = nil }
            } else if ch == "#" {
                return String(line[..<index])
            } else if startsValue, ch == "\"" || ch == "'" {
                quote = ch
                startsValue = false
            } else if ch == "=", !seenEquals {
                seenEquals = true
                startsValue = true
            } else if !ch.isWhitespace {
                startsValue = false
            }
        }
        return line
    }
}

/// The bundled subtitle fonts (`Resources/subtitle-fonts`, copied into the app bundle).
enum SubtitleFonts {
    static let bundledFamily = "Go Noto Current-Regular"
    static let directory: String? = {
        if let url = Bundle.main.url(forResource: "subtitle-fonts", withExtension: nil) { return url.path }
        if let url = Bundle.main.resourceURL?.appendingPathComponent("subtitle-fonts"),
           FileManager.default.fileExists(atPath: url.path) { return url.path }
        Log.warn("player", "no subtitle-fonts in the app bundle; libass falls back to CoreText")
        return nil
    }()
}
