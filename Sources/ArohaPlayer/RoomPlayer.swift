import Foundation
import Observation
import ArohaCore

public extension WatchMedia {
    /// The same episode for sure: an id both know, or the very same description.
    func isSame(as other: WatchMedia) -> Bool {
        match(other) == .same || (title == other.title && episode == other.episode && bangumi == other.bangumi && tmdb == other.tmdb)
    }
}

/// Stands between a room and the player: what the viewer does goes to the room, what the room orders goes to the player.
@MainActor
public final class RoomPlayer: WatchPlayer {
    public weak var party: WatchParty?
    /// How the others can recognise an item or a file. Must not wait for anything.
    public var describe: (MediaItem) -> WatchMedia = {
        WatchMedia(title: $0.seriesTitle ?? $0.title, episode: $0.kind == .episode ? $0.index : nil, duration: $0.runtime)
    }
    public var describeFile: (URL) -> WatchMedia = { WatchMedia(title: $0.deletingPathExtension().lastPathComponent) }
    /// The room moved to an episode nobody here chose: find it, then call `show` or `giveUp`.
    public var find: ((WatchMedia) -> Void)?
    /// A copy handed to `show` could not be opened.
    public var showFailed: ((WatchMedia, any Error) -> Void)?
    /// Nothing has to be found any more: a copy opens, or the viewer closed the player.
    public var findIsOver: (() -> Void)?

    /// What was opened, to open it again.
    enum Copy {
        case item(MediaItem)
        case file(URL, of: MediaItem?)

        /// The very same source, not only the same episode.
        func isSame(as other: Copy) -> Bool {
            switch (self, other) {
            case (.item(let one), .item(let two)): one.ref == two.ref
            case (.file(let one, _), .file(let two, _)): one == two
            default: false
            }
        }
    }

    /// Starts a copy at a position, paused or not.
    typealias Load = @MainActor (Double, Bool) -> Void

    private struct Choice {
        let media: WatchMedia
        let position: Double
        let copy: Copy
        let load: Load
    }

    private let model: PlayerModel
    private let launcher: PlaybackLauncher
    /// What the player shows, exactly as the room put it: in other words the others might not recognise it.
    private var shown: WatchMedia?
    private var last: (media: WatchMedia, copy: Copy)?
    /// The file opened last in this room and what for: the next episode may lie next to it.
    public private(set) var file: (url: URL, media: WatchMedia)?
    /// Picked by the viewer, until the room asks for it.
    private var chosen: Choice?
    /// The room's episode while a copy is being found, asked about or resolved.
    private var asked: WatchMedia?
    /// The room asked for its episode and has had no answer. Otherwise it has to be told that it is wanted here again.
    private var roomWaits = false
    /// The room's speed the player was last set to.
    private var speed: Double?
    private var isPaused: Bool?
    /// What follows once the film is over for everyone. Kept while this player stays at its end, because somebody may
    /// still take the room back.
    private var ending: (() -> Void)?
    private var hasFollowed = false
    private var endingWait: Task<Void, Never>?
    /// The wait for the moment at which this copy should be over, in case the room leaves it standing just before.
    private var playOutWait: Task<Void, Never>?

    public init() {
        model = .shared
        launcher = .shared
    }

    /// From here on the room decides. What is playing stays private until `share`.
    public func attach() {
        model.room = self
        speed = model.speed
        if let request = model.request, !isPrivate {
            let media = request.item.map(describe) ?? describeFile(request.url)
            shown = media
            remember(media, request.item.map(Copy.item) ?? .file(request.url, of: nil))
        }
        model.engine?.keepTempo(true)
        followRoom()
    }

    public func detach() {
        asked = nil
        chosen = nil
        let follow = hasFollowed ? nil : ending
        ending = nil
        endingWait?.cancel()
        playOutWait?.cancel()
        guard model.room === self else { return }
        model.room = nil
        model.endCorrection()
        // Alone again, there is nobody left to wait for.
        if model.phase == .ended { follow?() }
    }

    /// Makes what is playing the room's episode.
    public func share() {
        guard let media = watchSnapshot.media else { return }
        party?.act(.open(media, at: model.livePosition))
    }

    // MARK: What the room is told

    public var watchSnapshot: WatchSnapshot {
        guard let shown, model.request != nil, !isPrivate, !model.isFailed else { return WatchSnapshot() }
        let session = model.session
        // The container may claim more than there is: once the film is over, its end is known.
        let isOver = model.phase == .ended && session.seekTarget == nil
        return WatchSnapshot(media: shown, position: model.livePosition, duration: isOver ? model.livePosition : model.duration, paused: model.isPaused,
                             speed: model.playbackRate, ready: session.started && !session.pausedForCache,
                             seeking: session.seekTarget != nil || session.seeking)
    }

    /// The player shows the room's episode, so whatever the viewer does here is for everyone.
    var steers: Bool {
        guard let shown, let media = party?.state?.media, model.request != nil, !isPrivate else { return false }
        return shown.isSame(as: media)
    }

    /// The next episode may follow by itself. Not while the player shows something of its own that has nothing to do with
    /// the room, nor before a room just entered has said what it is watching.
    var followsOn: Bool {
        guard let party else { return true }
        return party.state == nil ? party.phase != .connecting : steers
    }

    /// Music and live channels are nobody else's business.
    private var isPrivate: Bool {
        guard let request = model.request else { return false }
        return request.item.map { !Self.concerns($0) } ?? !Self.concerns(request.url)
    }

    static func concerns(_ item: MediaItem) -> Bool { ![.track, .liveChannel, .liveProgram].contains(item.kind) }
    static func concerns(_ file: URL) -> Bool { !PlayerModel.audioExtensions.contains(file.pathExtension.lowercased()) }

    func playerChanged() {
        settleRate()
        party?.playerChanged()
    }

    /// Whatever else plays here runs at the viewer's speed: the room, which was catching up, does not steer it any more.
    private func settleRate() {
        if !steers, model.request != nil, model.playbackRate != model.speed { model.setRate(model.speed, settle: false) }
    }

    /// Something opened that is nobody else's business, perhaps while the room's episode was on its way.
    func turnedAway() {
        if asked != nil { giveUp() }
    }

    /// There is no copy here, or none for now: nobody has to wait.
    public func giveUp() {
        asked = nil
        roomWaits = false
        party?.reportMissing()
    }

    /// Without this everyone would wait for a film that does not come.
    func loadFailed() {
        if model.isFailed, !model.session.started, steers {
            last = nil
            giveUp()
        }
        playerChanged()
    }

    /// The viewer closed the player, perhaps while the room's episode was still on its way. True when what was closed is
    /// none of the room's business, so that the episode goes on being found.
    func closed() -> Bool {
        guard !isPrivate else { return true }
        chosen = nil
        ending = nil
        if asked != nil { giveUp() }
        findIsOver?()
        return false
    }

    // MARK: What the room orders

    public func perform(_ command: WatchCommand) {
        if case .open(let media) = command { return open(media) }
        guard shown != nil, !isPrivate else { return }
        switch command {
        case .open: break
        case .play:
            // From its end the player would start over.
            if model.phase != .ended || model.session.seekTarget != nil { model._setPaused(false) }
        case .pause: model._setPaused(true)
        case .seek(let position):
            // A paused room wants every film at least half a second before its end. This one is over, and only a seek
            // to before its last second really goes back: anything less would have it end, and be followed, again.
            if model.phase == .ended, model.session.seekTarget == nil, position >= model.livePosition - 1 { return }
            let skipsToEnd = model.creditsSkipped(to: position)
            // Skipped by somebody whose copy marks it a little shorter: once is enough.
            if let marker = model.activeMarker, position >= marker.end - 5, position < marker.end { model.dropEpisodeAction() }
            model._seek(to: position, relative: false)
            // After the seek, which clears it: the next episode follows without a countdown, as it does alone.
            if skipsToEnd { model.session.actions.skippedToEnd = true }
        case .speed(let rate):
            // Anything but the room's own speed is only for catching up.
            let room = party?.state?.speed ?? rate
            let isRoom = abs(rate - room) < 0.0005
            model.show(speed: room)
            model.setRate(rate, settle: isRoom && speed != room)
            if isRoom { speed = room }
        }
    }

    private func followRoom() {
        withObservationTracking {
            _ = party?.state
            // Who the next episode waits for.
            _ = party?.members
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.model.room === self else { return }
                self.followRoom()
            }
        }
        guard let state = party?.state else { return }
        // The room can come back to what is on screen without any command. What it asked for before is over then.
        if let asked, !asked.isSame(as: state.media) {
            self.asked = nil
            roomWaits = false
        }
        if let chosen, !chosen.media.isSame(as: state.media) { self.chosen = nil }
        // The same goes for a speed the player happens to run at already.
        if steers { model.show(speed: state.speed) }
        if isPaused != state.paused {
            isPaused = state.paused
            model.roomPaused()
        }
        awaitEnd()
        awaitPlayOut()
    }

    // MARK: The end

    /// How much longer than the room's a copy may be and still be the same cut.
    private static let longestOverrun = 180.0
    /// This close to its end a copy counts as reached by the room.
    private static let endSlack = 0.1

    /// Copies differ in length, and whoever has a shorter one must not cut off the others' ending: the next episode
    /// waits until the room has passed the end of every copy of it.
    func whenOver(_ follow: @escaping () -> Void) {
        ending = follow
        hasFollowed = false
        awaitEnd()
    }

    /// In the room's time: when the next episode may follow. My own end always counts. `others` holds an entry for every
    /// other member who counts: where their copy ends, or nil. With any of them there, the room's length is waited for
    /// at least. Without `room`, the own end stands for it.
    static func latestEnd(own: Double, room: Double?, others: [Double?]) -> Double {
        guard !others.isEmpty else { return own }
        let length = room ?? own
        let theirs = others.reduce(length) { max($0, $1 ?? length) }
        return max(own, min(theirs, length + longestOverrun))
    }

    /// Seconds of the room's time until it is over for everyone who counts; not above 0 once it is. Only asked while this
    /// player is at its end. nil while the room's time is unknown.
    private var leftToEnd: Double? {
        guard let party, let state = party.state, let position = party.position else { return nil }
        // Who has this episode, or has not said anything yet. Whoever closed the player watches no ending.
        let others = party.members.filter { !$0.isMe && ($0.media == .same || $0.name.isEmpty) }.map(\.end)
        // Alone, this player having ended is all there is to wait for.
        guard !others.isEmpty else { return 0 }
        // In the room's time, without this member's own shift.
        let end = Self.latestEnd(own: model.livePosition - party.offset, room: state.media.duration, others: others)
        return end - Self.endSlack - (position - party.offset)
    }

    /// Whether nobody's ending is still running. Asked while this player is at its end.
    var isOver: Bool { !steers || (leftToEnd ?? 0) <= 0 }

    /// The film here is over and nothing hangs on that any more, so that play may start it again.
    var playsAgain: Bool {
        if case .next = model.episodeAction { return false }
        return isOver
    }

    /// Looks again with every change in the room.
    private func awaitEnd() {
        endingWait?.cancel()
        endingWait = nil
        guard let follow = ending else { return }
        // Played again, or the room has moved on: nothing follows.
        guard model.phase == .ended, steers else { return ending = nil }
        if let left = leftToEnd, left > 0, let state = party?.state {
            // Somebody went back after all: what was about to follow is off, and the wait begins anew.
            if hasFollowed {
                hasFollowed = false
                model.dropEpisodeAction()
            }
            // While the room stands still, so does this.
            guard !state.paused, state.wait.isEmpty else { return }
            endingWait = Task { [weak self] in
                try? await Task.sleep(for: .seconds(left / state.speed))
                if !Task.isCancelled { self?.awaitEnd() }
            }
        } else if !hasFollowed {
            hasFollowed = true
            follow()
        }
    }

    /// A room that stops right before the end of a copy leaves it paused there and orders no `.play` any more. The copy
    /// then plays out the rest, so that it ends the ordinary way, with everything that hangs on that.
    private func awaitPlayOut() {
        playOutWait?.cancel()
        playOutWait = nil
        guard let party, party.members.contains(where: { !$0.isMe }), let state = party.state, !state.paused, state.wait.isEmpty,
              let position = party.position, steers, model.phase != .ended, model.duration > 0 else { return }
        let left = max(model.duration - Self.endSlack - position, 0)
        playOutWait = Task { [weak self] in
            // A little late: a copy that plays is over by then, and a room that has just resumed is running.
            try? await Task.sleep(for: .seconds(left / state.speed + 0.4))
            if !Task.isCancelled { self?.playOut() }
        }
    }

    private func playOut() {
        guard model.room === self, steers, let state = party?.state, !state.paused, state.wait.isEmpty,
              let position = party?.position else { return }
        // The room is not there yet after all.
        if position < model.duration - Self.endSlack { return awaitPlayOut() }
        // The engine takes the whole last second for finished, and a seek may land anywhere in it. A copy that has not
        // played since it was loaded was opened behind its end: nobody watched it, and playing it out would count it.
        guard model.phase == .paused, model.session.seekTarget == nil, model.session.lastTickSecond >= 0,
              model.duration - model.livePosition <= 1 else { return }
        // From a little further back: the end is then reached anew, and reported. Right where the copy was left, mpv
        // does not always say again that it has ended.
        model._seek(to: model.duration - 0.5, relative: false)
        model._setPaused(false)
    }

    // MARK: Opening

    private func open(_ media: WatchMedia) {
        roomWaits = true
        if let choice = chosen {
            chosen = nil
            if choice.media.isSame(as: media) { return begin(media, choice.copy, at: choice.position, choice.load) }
        }
        // Comes again every few seconds while something else is on screen.
        if let asked, asked.isSame(as: media) { return }
        look(for: media)
    }

    private func look(for media: WatchMedia) {
        asked = media
        if model.request != nil, !isPrivate { model._setPaused(true) }
        if let last, last.media.isSame(as: media) { return open(last.copy, as: media) }
        // The next episode is nearly always in the list around the one that was playing.
        if let item = launcher.queue.first(where: { describe($0).isSame(as: media) }) { return open(.item(item), as: media) }
        search(for: media)
    }

    private func search(for media: WatchMedia) {
        if let find { find(media) } else { giveUp() }
    }

    private func open(_ copy: Copy, as media: WatchMedia) {
        switch copy {
        case .item(let item): show(media, item: item, isGuess: true)
        case .file(let url, let item?): launcher.playFile(url, of: item, as: media)
        case .file(let url, nil): show(media, file: url)
        }
    }

    /// Loads this copy as the room's episode.
    public func show(_ media: WatchMedia, item: MediaItem) { show(media, item: item, isGuess: false) }

    /// `isGuess`: nobody has looked elsewhere yet.
    private func show(_ media: WatchMedia, item: MediaItem, isGuess: Bool) {
        asked = media
        Task {
            var failure: any Error = CancellationError()
            do {
                if try await launcher.play(item, as: media) { return }
            } catch { failure = error }
            // Something else was opened meanwhile, or the viewer closed the player.
            guard let asked, asked.isSame(as: media), !(failure is CancellationError) else { return }
            last = nil
            if isGuess { return search(for: media) }
            giveUp()
            showFailed?(media, failure)
        }
    }

    public func show(_ media: WatchMedia, file: URL) {
        asked = media
        launcher.playFile(file, as: media)
    }

    /// Opens the room's episode again after the player was closed.
    public func returnToFilm() {
        guard let media = party?.state?.media else { return }
        if steers {
            if model.isFailed { model.retry() }
        } else {
            look(for: media)
        }
    }

    /// The viewer picked something. Everyone is told, and it loads when the room asks for it, which is at once unless
    /// somebody was faster. The same goes for the room's own episode when it is not open here.
    func choose(_ media: WatchMedia, _ copy: Copy, at position: Double, _ load: @escaping Load) {
        guard let party else { return begin(media, copy, at: position, load) }
        var media = media
        if let room = party.state?.media, room.isSame(as: media) {
            media = room
            // It is waiting for exactly this.
            if roomWaits { return begin(room, copy, at: position, load) }
        }
        chosen = Choice(media: media, position: position, copy: copy, load: load)
        party.act(.open(media, at: position))
        // On screen already, so nobody will ask for it. Another copy of it loads where the room is.
        if watchSnapshot.media?.isSame(as: media) == true {
            chosen = nil
            if let last, !last.copy.isSame(as: copy) { begin(media, copy, at: position, load) }
        }
    }

    /// A copy of the room's episode is ready to load. False when the room has moved on: an old answer must not pull
    /// everyone back.
    func answer(_ media: WatchMedia, _ copy: Copy, _ load: @escaping Load) -> Bool {
        guard let asked, asked.isSame(as: media), party?.state?.media.isSame(as: media) != false else { return false }
        choose(media, copy, at: 0, load)
        return true
    }

    private func remember(_ media: WatchMedia, _ copy: Copy) {
        last = (media, copy)
        if case .file(let url, nil) = copy, url.isFileURL { file = (url, media) }
    }

    private func begin(_ media: WatchMedia, _ copy: Copy, at position: Double, _ load: Load) {
        asked = nil
        chosen = nil
        roomWaits = false
        shown = media
        remember(media, copy)
        findIsOver?()
        guard let state = party?.state, state.media.isSame(as: media) else { return load(position, false) }
        // Before mpv says anything: a new engine runs at normal speed, and the room must not take that for an answer.
        model.show(speed: state.speed)
        model.setRate(state.speed, settle: false)
        speed = state.speed
        // The room starts it when everyone is there. Unknown time: from the start, the room corrects it.
        load(party?.position ?? 0, true)
    }

    /// Where to load the open episode once more; nil when that is up to the viewer.
    var place: Double? { steers ? party?.position ?? 0 : nil }
}
