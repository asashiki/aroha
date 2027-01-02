import AppKit
import Foundation
import CoreGraphics
import Observation
import ArohaCore

/// The one player. Observable state for the UI; commands for the UI and plugins; events for plugins.
/// CONTRACT FILE — signatures are shared by ArohaUI and ArohaPlugins. Bodies are implemented by the player module;
/// change a signature only together with its callers.
@MainActor @Observable
public final class PlayerModel {
    public static let shared = PlayerModel()

    // MARK: State (read-only for callers)
    public internal(set) var phase: PlayerPhase = .idle
    public internal(set) var request: PlaybackRequest?
    public internal(set) var position: Double = 0
    public internal(set) var duration: Double = 0
    /// Seconds buffered ahead of `position`.
    public internal(set) var buffered: Double = 0
    public internal(set) var isPaused: Bool = true
    public internal(set) var speed: Double = 1
    /// How fast the film really runs. Differs from `speed`, the viewer's choice, only while a room catches up.
    public internal(set) var playbackRate: Double = 1
    public internal(set) var volume: Double = 100
    public internal(set) var isMuted: Bool = false
    public internal(set) var tracks: [Track] = []
    public internal(set) var chapters: [Chapter] = []
    public internal(set) var video: VideoInfo = .init()
    public internal(set) var stats: PlaybackStats = .init()
    /// The marker (intro / credits) the position is inside, for the skip button.
    public internal(set) var activeMarker: Marker?
    /// Short-lived message for the OSD ("已截图", "字幕：…").
    public var osdMessage: String?

    public var selectedAudio: Track? { tracks.first { $0.kind == .audio && $0.isSelected } }
    public var selectedSubtitle: Track? { tracks.first { $0.kind == .subtitle && $0.isSelected } }
    /// Secondary subtitle track (`secondary-sid`), when dual subtitles are enabled.
    public var secondarySubtitle: Track? {
        guard let secondarySubtitleId else { return nil }
        return tracks.first { $0.kind == .subtitle && $0.id == secondarySubtitleId }
    }
    public var isActive: Bool { request != nil }

    // MARK: Plugin hooks
    public typealias EventHandler = @MainActor (PlaybackEvent) -> Void
    @ObservationIgnored var eventHandlers: [UUID: EventHandler] = [:]
    public typealias StartPreparer = @MainActor (PlaybackRequest, VideoInfo) -> Void
    @ObservationIgnored var startPreparers: [UUID: StartPreparer] = [:]
    /// Track providers run on every load; their tracks are added with `sub-add` / `audio-add`.
    public typealias TrackProvider = @MainActor (PlaybackRequest) async -> [ExternalTrack]
    @ObservationIgnored var trackProviders: [UUID: TrackProvider] = [:]

    @ObservationIgnored var engine: MpvEngine?

    // MARK: Added state (player module)
    /// Waiting for the network (`paused-for-cache`) or seeking.
    public internal(set) var isBuffering: Bool = false
    public internal(set) var requiresFilterSeekResync: Bool = false
    /// Picture in picture can start (first frame up, PIP available) / is showing.
    public internal(set) var canPictureInPicture: Bool = false
    public internal(set) var isPictureInPicture: Bool = false
    /// The subtitle look (persisted in `SettingKey.subtitle*`); change it with `setSubtitleStyle`.
    public internal(set) var subtitleStyle: SubtitleStyle = .load()
    /// Transient flag tracking whether the bottom player control bar is currently shown (lifts subtitles cleanly).
    @ObservationIgnored var controlsOverlayVisible: Bool = false
    /// Current player window height in points (used to compute a gentle, non-intrusive subtitle lift).
    @ObservationIgnored var controlsWindowHeight: CGFloat = 0
    /// Selected secondary subtitle track id (`secondary-sid`), nil when off.
    public internal(set) var secondarySubtitleId: Int?
    /// Video aspect / zoom mode (fit, fill, 16:9, 4:3).
    public internal(set) var videoZoomMode: VideoZoomMode = .fit
    /// The surface the video view shows; nil while idle.
    @ObservationIgnored var surface: VideoSurface?
    /// The window films play in. Keys of a module that are for the film belong to this window alone.
    @ObservationIgnored public weak var window: NSWindow?
    public nonisolated static let windowIdentifier = "aroha-player"
    /// For what the viewer has just picked. The automatic next episode leaves them where they are.
    public func bringForward() {
        guard isActive, !isAudioOnly, let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }
    /// Internal per-file bookkeeping (not observed).
    @ObservationIgnored var session = PlayerSession()
    /// Plugin property observations, re-registered on every new engine.
    @ObservationIgnored var propertyObservers: [UUID: PropertyObservation] = [:]
    /// Request rewriters (plugins), run before track providers and `loadfile`.
    @ObservationIgnored var requestRewriters: [(UUID, RequestRewriter)] = []
    /// Optional snapshot provider registered by a danmaku overlay plugin to composite danmaku onto screenshots.
    @ObservationIgnored public var danmakuSnapshotProvider: (@MainActor () -> CGImage?)?
    /// Ids holding the control bar visible (an open plugin popover …); see `holdControls`.
    public internal(set) var controlHolds: Set<String> = []
    /// The control bar is on screen (set by the player screen), so overlays can come and go with it.
    public var controlsVisible = true
    /// Room the title has to leave for what an overlay shows at the top right.
    public var titleTrailingReserve: CGFloat = 0
    /// Asked about return and enter while no text is being edited; true = used.
    @ObservationIgnored public var returnKey: (@MainActor () -> Bool)?
    /// The room that decides about playback; nil when watching alone.
    public weak var room: RoomPlayer?
    /// Bumped when a new surface appears, so `PlayerVideoView` swaps it in.
    var surfaceGeneration = 0

    public init() {
        session.viewing.onWatched = { [weak self] in self?.watchRuleMet() }
    }

    /// Subscribe to playback events. Keep the token; pass it to `removeObserver`.
    @discardableResult
    public func addObserver(_ handler: @escaping EventHandler) -> UUID {
        let id = UUID(); eventHandlers[id] = handler; return id
    }
    public func removeObserver(_ id: UUID) { eventHandlers[id] = nil }

    @discardableResult
    public func addStartPreparer(_ preparer: @escaping StartPreparer) -> UUID {
        let id = UUID(); startPreparers[id] = preparer; return id
    }
    public func removeStartPreparer(_ id: UUID) { startPreparers[id] = nil }

    @discardableResult
    public func addTrackProvider(_ provider: @escaping TrackProvider) -> UUID {
        let id = UUID(); trackProviders[id] = provider; return id
    }
    public func removeTrackProvider(_ id: UUID) { trackProviders[id] = nil }

    func emit(_ event: PlaybackEvent) {
        for handler in eventHandlers.values { handler(event) }
    }
}
