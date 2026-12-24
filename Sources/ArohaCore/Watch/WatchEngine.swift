import Foundation

public struct WatchTime: Sendable {
    /// Monotonic, ms.
    public var local: Double
    /// The server's clock, ms; nil until the first reply.
    public var server: Double?

    public init(local: Double, server: Double?) {
        self.local = local
        self.server = server
    }
}

/// What the local player shows right now.
public struct WatchSnapshot: Equatable, Sendable {
    /// What is open. An item opened because of `WatchCommand.open` carries that command's media.
    public var media: WatchMedia?
    public var position: Double
    /// Needed to recognise the end of this copy.
    public var duration: Double?
    /// What was last commanded or chosen, not whether the picture moves.
    public var paused: Bool
    /// The chosen speed, also while paused or buffering.
    public var speed: Double
    /// Loaded and not buffering. Stays true at the end.
    public var ready: Bool
    public var seeking: Bool

    public init(media: WatchMedia? = nil, position: Double = 0, duration: Double? = nil, paused: Bool = true, speed: Double = 1,
                ready: Bool = false, seeking: Bool = false) {
        self.media = media
        // A player without a file may answer with NaN.
        self.position = position.isFinite ? position : 0
        self.duration = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.paused = paused
        self.speed = speed.isFinite && speed > 0 ? speed : 1
        self.ready = ready
        self.seeking = seeking
    }
}

/// What the player has to do. Positions are the local copy's, personal offset included. After `open` the snapshot must
/// carry exactly the media of the command, or the episode never counts as open.
public enum WatchCommand: Equatable, Sendable {
    case open(WatchMedia), play, pause, seek(Double), speed(Double)
}

/// What the viewer did. Positions are the local copy's.
public enum WatchAction: Equatable, Sendable {
    case open(WatchMedia, at: Double), play, pause, seek(Double), speed(Double)
    /// Go on without the members the room is waiting for.
    case skipWaiting
}

public struct WatchStep: Sendable {
    public var commands: [WatchCommand] = []
    /// To be sent to everyone with `keep`.
    public var publish: WatchRoomState?
    /// The next tick is wanted after this many ms.
    public var next = 250.0
}

/// Every number of the rules, in one place.
enum WatchTuning {
    /// Seconds off the room's position: ignored below `ignore`, chased by speed up to `jump`, then sought.
    /// In a room slower than normal the limit is that much lower: that is all a chase can catch up.
    static let ignore = 0.08, reached = 0.02, jump = 1.0
    /// A chase starts after this many measurements in a row, this far apart (ms): players report positions in
    /// steps of one frame.
    static let measurements = 3, measureEvery = 100.0
    /// It closes the gap in about `chase` seconds, within these speed changes, and is measured again when the gap is
    /// more than `ignore` off that plan.
    static let chase = 4.0, slowest = 0.05, fastest = 0.25
    /// While the room stands still: seconds off that are worth a seek.
    static let stopped = 0.05
    /// Seeks in a row that may miss before the room waits instead.
    static let jumps = 2

    // All in ms.
    /// Not ready for this long: the room waits.
    static let stall = 2000.0
    /// No second correcting seek this soon after a landing.
    static let settle = 2000.0
    /// A command the player did not follow is given again.
    static let obey = 1000.0
    /// Opens are at least this far apart, however fast the room changes its episode. While the player goes on showing
    /// another one, the same open is repeated only after `unanswered`: the app may be asking the viewer for a file.
    static let reopen = 1000.0, unanswered = 10_000.0
    static let publish = 250.0, publishAutomatic = 500.0
    /// How far ahead a seek is scheduled, so that everyone lands before the room goes on.
    static let seekLead = 300.0...1000.0
    /// Everyone starts together this long after the last one is ready.
    static let start = 300.0
    /// Whoever is still landing or starting when the room passes the end of their copy plays it out up to this much later.
    static let finish = 4000.0
    /// A repair its author did not send, by seat.
    static let repair = 1000.0, repairPerSeat = 300.0
    /// So long after joining, any repair that was due has come.
    static let learn = 3000.0
}

/// The rules of watching together: takes what the server, the viewer and the player say, and answers with what the
/// player has to do and what the room has to hear. Knows no network, no player and no clock.
public struct WatchEngine: Sendable {
    public enum MediaStatus: String, Codable, Sendable { case same, missing, other }

    public private(set) var seat: Int?
    public private(set) var members: Set<Int> = []
    /// The viewer's "my copy is ±N seconds": local position minus the room's.
    public var offset = 0.0 {
        didSet { if !offset.isFinite { offset = 0 } }
    }
    /// The app found no copy for the newest `open`. Cleared when the room moves to another episode.
    public var missing = false {
        didSet {
            // Answered. Should the room come back to that episode, it is asked for again.
            if missing { asked = nil }
            // Said about an earlier episode, while the next open is held back.
            if missing, let lastOpen, let roomMedia, !lastOpen.media.isSameEpisode(as: roomMedia) { missing = false }
        }
    }
    public private(set) var isReady = false
    public private(set) var mediaStatus = MediaStatus.other
    /// Local time (ms) since which the room is waiting for someone.
    public private(set) var waitingSince: Double?

    private struct Sent: Sendable {
        var state: WatchRoomState
        var now: Double
        /// Holds something the viewer did.
        var operation: Bool { !state.change.isDisjoint(with: WatchRoomState.operations) }
    }

    private let makeID: @Sendable () -> String
    private var connected = false
    /// Everything the server said, folded in its order.
    private var confirmed: WatchRoomState?
    /// The newest message as it came, and what `confirmed` was when the connection went.
    private var raw: WatchRoomState?
    private var known: WatchRoomState?
    /// Own messages whose echo is still out, and own changes not sent yet.
    private var pending: [Sent] = []
    private var draft: Sent?
    /// Messages with operations that may not have reached the server before the connection went, and what was done
    /// but never sent.
    private var unheard: [WatchRoomState] = []
    private var lost: Set<WatchRoomState.Change> = []
    /// Done while the server's time was unknown, so it only concerned this player.
    private var alone = false
    /// Opened before the room could be asked.
    private var early: (media: WatchMedia, position: Double)?
    /// The server has no state although this member knows one.
    private var unsaved = false
    private var rebasedSince: Double?
    /// Who came in later cannot tell whether the server's copy was complete, until someone who can has spoken.
    private var sure = true
    private var unsureSince: Double?
    /// Who was here before this member and still is.
    private var elders: Set<Int> = []
    /// What was heard since, kept until this member is sure.
    private var heard: [(state: WatchRoomState, now: Double)] = []
    private var lastPublish = -Double.infinity

    /// The last command for a property while the player has not shown it.
    private var toldPaused: (value: Bool, at: Double)?
    private var toldSpeed: (value: Double, at: Double)?
    private var queued: [WatchCommand] = []
    private var previous: (snapshot: WatchSnapshot, at: Double)?

    private var roomMedia: WatchMedia?
    /// The last `open` while the player has not shown the room's episode, and what it showed instead at that time.
    private var asked: (media: WatchMedia, shown: WatchMedia?)?
    private var lastOpen: (media: WatchMedia, at: Double)?
    private var opened = false
    private var loaded = false
    private var unreadySince: Double?

    private struct Seek: Sendable {
        var target: Double
        var issued: Double
        var seen = false
    }

    /// At the end of the file, until it has landed elsewhere. Aroha's player answers "play" there by starting again
    /// from 0:00.
    private var ended = false
    /// The room's run through the end of this copy: whether it came from before the end with this player, and whether
    /// the player has played there since and has stopped.
    private var due = false, begun = false, finished = false

    private var seek: Seek?
    private var seekTime = 500.0
    private var landed = (at: -Double.infinity, position: 0.0)
    private var justLanded = false
    /// Where the last jump while running aimed: a later change of plan may jump again at once.
    private var aim: (position: Double, at: Double)?
    private var stoppedTarget: Double?
    private var holding = false
    private var chase: (factor: Double, speed: Double, off: Double, since: Double)?
    private var measured = (count: 0, at: 0.0)
    /// Correcting seeks in a row that did not bring this player in line, and seeks in a row without any effect.
    private var jumps = 0, failed = 0
    /// The room has already waited once for the seek to this place.
    private var restarted = false

    public init(makeID: @escaping @Sendable () -> String = { UUID().uuidString }) {
        self.makeID = makeID
    }

    /// What the room agreed on, with this member's own unconfirmed changes on top.
    public var state: WatchRoomState? {
        var state = confirmed
        for sent in pending { state = .merge(state, sent.state, now: sent.now) }
        if let draft { state = .merge(state, draft.state, now: draft.now) }
        return state
    }

    // MARK: What the server says

    /// Returns true when an operation of this member may not have made it into the room.
    @discardableResult
    public mutating func welcome(seat: Int, members: [Int], last: WatchRoomState?) -> Bool {
        if connected { disconnected() }
        self.seat = seat
        self.members = Set(members).union([seat])
        connected = true
        rebasedSince = nil
        unsureSince = nil
        elders = self.members.subtracting([seat])
        guard let last else {
            // The server has nothing readable: what is known goes back in. Whoever is alone names as a change what the
            // server may not have heard; with others here that may be older than what they did since.
            unsaved = confirmed != nil
            sure = elders.isEmpty
            heard = []
            for sent in unheard.reversed() where sure {
                let change = sent.change.intersection(WatchRoomState.operations)
                lost.formUnion(lost.contains(.media) ? change.intersection([.speed]) : change)
            }
            defer { (alone, unheard) = (false, []) }
            return alone || !(sure || unheard.isEmpty)
        }
        if last == raw, let known {
            // Nothing happened meanwhile. The merged state may say more than the server's copy.
            confirmed = known
        } else {
            confirmed = last
            sure = false
            startOver()
            heard = [(last, last.at)]
        }
        raw = last
        unsaved = false
        if elders.isEmpty { becomeSure() }
        let arrived = unheard.lastIndex { $0.id == last.id || $0.id == last.base } ?? -1
        let missed = !lost.isEmpty || alone || arrived < unheard.count - 1 || early != nil
        early = nil
        lost = []
        alone = false
        unheard = []
        return missed
    }

    public mutating func disconnected() {
        guard connected else { return }
        connected = false
        unheard = pending.filter(\.operation).map(\.state)
        if let draft { lost.formUnion(draft.state.change.intersection(WatchRoomState.operations)) }
        known = confirmed
        confirmed = state
        pending = []
        draft = nil
    }

    public mutating func memberJoined(_ seat: Int) {
        members.insert(seat)
        forget(elder: seat)
    }

    public mutating func memberLeft(_ seat: Int) {
        members.remove(seat)
        forget(elder: seat)
    }

    private mutating func forget(elder seat: Int) {
        elders.remove(seat)
        // Nobody left who could know better.
        if elders.isEmpty { becomeSure() }
    }

    /// A state message, already passed through `WatchRoomState.arrived`. `now` is the server time on it.
    public mutating func receive(_ state: WatchRoomState, now: Double) {
        if state.seat == seat, let echo = pending.firstIndex(where: { $0.state.id == state.id }) {
            pending.removeSubrange(...echo)
        }
        let before = confirmed
        confirmed = .merge(confirmed, state, now: now)
        // Elsewhere all of a sudden, by more than a message under way explains.
        if state.seat != seat, let before, let confirmed,
           abs(before.position(at: now) - confirmed.position(at: now)) > WatchTuning.jump * max(1, confirmed.speed) { startOver() }
        if !sure {
            heard.append((state, now))
            if let whole = completed() {
                confirmed = whole
                becomeSure()
            }
            unsureSince = nil
        }
        raw = state
        // While the server's copy still lacks something, the wait for a repair goes on.
        if confirmed?.rebased == false { rebasedSince = nil }
        unsaved = false
    }

    /// A broadcast nobody could read may have replaced the state the server keeps.
    public mutating func keptWasReplaced() {
        confirmed?.rebased = true
        raw?.rebased = true
    }

    /// The room as someone sees it who was there all the time, once that can be told: the author of a message with a
    /// base knew everything up to there, and what came after it was heard here.
    private func completed() -> WatchRoomState? {
        guard let newest = heard.last?.state, let start = heard.dropLast().lastIndex(where: { $0.state.id == newest.base }) else {
            return nil
        }
        guard start < heard.count - 2 else { return newest }
        return heard[(start + 1)...].reduce(newest) { .merge($0, $1.state, now: $1.now) }
    }

    private mutating func becomeSure() {
        sure = true
        heard = []
        unsureSince = nil
    }

    // MARK: What the viewer does

    public mutating func act(_ action: WatchAction, _ player: WatchSnapshot, _ time: WatchTime) {
        switch action {
        case .open(_, let number), .seek(let number), .speed(let number): guard number.isFinite else { return }
        case .play, .pause, .skipWaiting: break
        }
        look(player, time)
        perform(action, player, time)
        if case .seek = action { startOver() }
    }

    private mutating func perform(_ action: WatchAction, _ player: WatchSnapshot, _ time: WatchTime) {
        guard let s = state, let now = time.server else { return performAlone(action, player, time) }
        switch action {
        case .open(let media, let position):
            guard !media.isSameEpisode(as: s.media) else {
                // The way back in for someone who had closed the player or had no copy, with the usual time to load.
                if !shows(player, media) { (missing, opened, asked, unreadySince) = (false, false, nil, time.local) }
                return
            }
            put(opening(media, at: position, player, now, speed: s.speed), [.media], now)
        case .pause:
            guard !s.paused else { return }
            edit([.paused], now) { $0.paused = true }
        case .play:
            guard s.paused else { return }
            edit([.paused], now) { $0.paused = false }
        case .seek(let position):
            let place = shared(position), lead = lead
            edit([.position], now) {
                $0.position = place
                $0.at = now
                if !$0.paused, $0.wait.isEmpty { $0.at += lead }
            }
        case .speed(let speed):
            let speed = min(max(speed, 0.25), 4)
            guard speed != s.speed else { return }
            edit([.speed], now) { $0.speed = speed }
        case .skipWaiting:
            guard !s.wait.isEmpty else { return }
            edit([.skip], now) {
                $0.skip = Set($0.skip + $0.wait).sorted()
                $0.wait = []
            }
        }
    }

    /// The room has no state, or its time is unknown: operations only concern this player, except opening something.
    private mutating func performAlone(_ action: WatchAction, _ player: WatchSnapshot, _ time: WatchTime) {
        if case .open = action {} else { alone = alone || state != nil }
        switch action {
        case .open(let media, let position):
            if connected, let now = time.server {
                put(opening(media, at: position, player, now, speed: nil), [.media], now)
            } else {
                early = (media, position)
                if !shows(player, media) { open(media, player, time.local) }
            }
        case .play: queued.append(.play)
        case .pause: queued.append(.pause)
        case .seek(let position): queued.append(.seek(position))
        case .speed(let speed): queued.append(.speed(speed))
        case .skipWaiting: break
        }
    }

    private mutating func open(_ media: WatchMedia, _ player: WatchSnapshot, _ local: Double) {
        asked = (media, player.media)
        lastOpen = (media, local)
        opened = false
        queued.append(.open(media))
    }

    private func opening(_ media: WatchMedia, at position: Double, _ player: WatchSnapshot, _ now: Double,
                         speed: Double?) -> WatchRoomState {
        let open = shows(player, media)
        let ready = open && player.ready && !player.seeking
        // Opening means watching, except when someone shares what already stands paused on their screen. The beginning
        // is the room's, whatever the offset.
        return WatchRoomState(seat: 0, id: "", media: media, position: position <= 0 ? 0 : shared(position), at: now,
                              speed: speed ?? (open ? min(max(player.speed, 0.25), 4) : 1),
                              paused: state == nil && open && player.paused,
                              wait: members.filter { !ready || $0 != seat }.sorted())
    }

    /// A local position as the room counts it.
    private func shared(_ position: Double) -> Double { min(max(0, position - offset), 360_000) }

    /// Changes the shared state from here on; the timeline up to now stays what it was.
    private mutating func edit(_ change: Set<WatchRoomState.Change>, _ now: Double, _ body: (inout WatchRoomState) -> Void) {
        guard var s = state else { return }
        s.position = s.position(at: now)
        s.at = max(s.at, now)
        let waiting = !s.wait.isEmpty
        body(&s)
        if waiting, s.wait.isEmpty { s.at = max(s.at, now + WatchTuning.start) }
        put(s, change, now)
    }

    private mutating func put(_ state: WatchRoomState, _ change: Set<WatchRoomState.Change>, _ now: Double) {
        var s = state
        s.rebased = false
        // Opening another episode settles everything about the old one except the speed.
        var before = connected ? draft?.state.change ?? [] : lost
        if change.contains(.media) { before.formIntersection([.speed]) }
        if let old = draft?.state.media, !old.isSameEpisode(as: s.media) { before.remove(.position) }
        s.change = change.union(before)
        guard connected, let seat else {
            lost = s.change.intersection(WatchRoomState.operations)
            confirmed = s
            return
        }
        s.seat = seat
        s.id = draft?.state.id ?? makeID()
        s.base = base
        draft = Sent(state: s, now: now)
    }

    /// The newest message from the server, never an own one still under way. Only who knows that nothing is missing may
    /// claim it, because the others take the whole message for the truth.
    private var base: String? { sure ? confirmed?.id : nil }

    private var lead: Double { min(max(seekTime, WatchTuning.seekLead.lowerBound), WatchTuning.seekLead.upperBound) }

    // MARK: The loop

    /// Compares the player with the room. Call it after every event and whenever `WatchStep.next` has passed.
    public mutating func tick(_ player: WatchSnapshot, _ time: WatchTime) -> WatchStep {
        look(player, time)
        var step = WatchStep(commands: queued)
        queued = []
        guard let now = time.server, state != nil else { return step }
        checkWaiting(player, time.local, now)
        align(player, time.local, now, &step)
        step.publish = publish(time.local, now, &step)
        step.next = max(5, step.next)
        return step
    }

    /// Takes in what the room and the player did since the last look.
    private mutating func look(_ player: WatchSnapshot, _ time: WatchTime) {
        if let early, connected, time.server != nil {
            self.early = nil
            perform(.open(early.media, at: shows(player, early.media) ? player.position : early.position), player, time)
        }
        if let now = time.server, let s = state {
            if !connected, !s.wait.isEmpty {
                // Nobody can say that the wait is over.
                confirmed?.wait = []
                confirmed?.at = now
            }
            if connected, unsaved, !lost.isEmpty {
                put(s, lost, now)
                lost = []
            }
            follow(s.media, player, time.local)
        }
        if isAtEnd(player) { ended = true } else if !player.seeking { ended = false }
        watchSeek(player, time.local)
        previous = (player, time.local)
    }

    /// Has the room's episode opened: when the room moves to it, and when the player turns to another one later.
    private mutating func follow(_ media: WatchMedia, _ player: WatchSnapshot, _ local: Double) {
        if roomMedia.map({ !$0.isSameEpisode(as: media) }) ?? true {
            roomMedia = media
            missing = false
            opened = false
            loaded = false
            unreadySince = local
            seek = nil
            startOver()
            // The app drops a load when the room moves on. Should the room come back, it has to be asked again.
            if let asked, !asked.media.isSameEpisode(as: media) { self.asked = nil }
        }
        if shows(player, media) {
            asked = nil
            opened = true
            missing = false
            loaded = loaded || (player.ready && !player.seeking)
            return
        }
        loaded = false
        seek = nil
        startOver()
        // Closed by the viewer, who may be looking around while the room goes on.
        if missing || (opened && player.media == nil) { return }
        var pause = WatchTuning.reopen
        if let asked, asked.media.isSameEpisode(as: media) {
            guard let shown = player.media else { return }
            if asked.shown?.isSameEpisode(as: shown) == true { pause = WatchTuning.unanswered }
        }
        if local - (lastOpen?.at ?? -.infinity) >= pause { open(media, player, local) }
    }

    /// A new place to go to: what went wrong on the way to the last one says nothing about it.
    private mutating func startOver() {
        aim = nil
        stoppedTarget = nil
        jumps = 0
        failed = 0
        restarted = false
        (due, begun, finished) = (false, false, false)
    }

    /// Notices when a seek has landed, and gives up on one without effect.
    private mutating func watchSeek(_ player: WatchSnapshot, _ local: Double) {
        guard let seek, let last = previous else { return }
        guard !player.seeking else {
            self.seek?.seen = true
            return
        }
        /// Seconds off the stretch that playing from there can have covered.
        func distance(_ from: Double, _ ms: Double) -> Double {
            max(from - player.position, player.position - from - ms / 1000 * max(last.snapshot.speed, player.speed), 0)
        }
        let sought = distance(seek.target, local - seek.issued)
        let played = distance(last.snapshot.position, last.snapshot.paused && player.paused ? 0 : local - last.at)
        // While it plays, half a frame more or less is no landing.
        if sought <= 1, seek.seen || sought + (player.paused ? 0 : 0.1) < played {
            seekTime = local - seek.issued
            land(player, local)
        } else if local - seek.issued > WatchTuning.obey {
            self.seek = nil
            stoppedTarget = nil
            failed += 1
            if failed >= WatchTuning.jumps { landed.at = local }
        }
    }

    private mutating func land(_ player: WatchSnapshot, _ local: Double) {
        seek = nil
        landed = (local, player.position)
        justLanded = true
        failed = 0
    }

    /// While the room stands still: right there, or where the seek to that place ended.
    private func isInPlace(_ player: WatchSnapshot, _ place: Double) -> Bool {
        abs(player.position - place) <= WatchTuning.stopped
            || (stoppedTarget.map { abs($0 - place) < 0.02 } == true && abs(player.position - landed.position) <= WatchTuning.stopped)
    }

    /// Keeps this member's own entry in `wait` and `skip` true, and clears out members who left.
    private mutating func checkWaiting(_ player: WatchSnapshot, _ local: Double, _ now: Double) {
        guard let s = state else { return }
        waitingSince = s.wait.isEmpty ? nil : waitingSince ?? local
        let closed = opened && player.media == nil
        // At the end of a shorter copy nothing is left to load, or to wait for.
        let past = loaded && isPast(s, player, now), atEnd = past && isAtEnd(player)
        let settled = atEnd || isSettled(player)
        unreadySince = settled ? nil : unreadySince ?? local
        let unready = unreadySince.map { local - $0 } ?? 0
        mediaStatus = missing ? .missing : closed ? .other : .same
        isReady = mediaStatus == .same && loaded && unready < WatchTuning.obey
        guard connected, let seat else { return }

        let waited = s.wait.contains(seat), skipped = s.skip.contains(seat)
        // A player that cannot get there has done what it can.
        if mediaStatus != .same
            || (settled && (!waited || atEnd || failed >= WatchTuning.jumps || isInPlace(player, target(s, player, now)))) {
            if waited || skipped {
                edit([.wait], now) {
                    $0.wait = WatchRoomState.seats($0.wait, set: seat, to: false)
                    $0.skip = WatchRoomState.seats($0.skip, set: seat, to: false)
                }
            }
        } else if !waited, !skipped, !past, unready > WatchTuning.stall {
            waitForMe(seat, now)
        }
        // Without a base nobody would take over more than this member's own seat.
        if sure, seat == members.min(), !members.isSuperset(of: s.wait + s.skip) {
            edit([.wait], now) { [members] in
                $0.wait.removeAll { !members.contains($0) }
                $0.skip.removeAll { !members.contains($0) }
            }
        }
    }

    private mutating func waitForMe(_ seat: Int, _ now: Double) {
        edit([.wait], now) { $0.wait = WatchRoomState.seats($0.wait, set: seat, to: true) }
    }

    /// Brings the player to where the room is.
    private mutating func align(_ player: WatchSnapshot, _ local: Double, _ now: Double, _ step: inout WatchStep) {
        guard let s = state, loaded, !missing, shows(player, s.media) else {
            chase = nil
            holding = false
            return
        }
        let here = s.position(at: now) + offset, place = target(s, player, now)
        let out = playsOut(s, here, player, now)
        // Played out, and the room is past it as well: any command would take the player out of its end.
        if let end = player.duration, here >= end, isAtEnd(player, within: 0.05) {
            chase = nil
            holding = false
            return
        }
        // This copy may be shorter than the room's: it stands at its end until the room comes back.
        let past = isPast(s, player, now) && !out
        if past, isAtEnd(player), s.runs(at: now) { return }
        // With a negative offset the room starts before this copy does: it stands at 0 until then.
        let runs = s.runs(at: now) && here >= 0 && !past
        if !runs, !s.paused, s.wait.isEmpty, !past || !s.runs(at: now) {
            step.next = min(step.next, max(s.at - now, 0) + max(-here, 0) / s.speed * 1000)
        }
        if !runs { jumps = 0 }
        if !runs || !isSettled(player) {
            chase = nil
            holding = false
            measured.count = 0
        }
        if isSettled(player) {
            let off = player.position - place
            if !runs {
                // A player that goes on in spite of the pause would be off again at once.
                if player.paused, !isInPlace(player, place),
                   failed < WatchTuning.jumps || local - landed.at > WatchTuning.settle {
                    stoppedTarget = place
                    jump(to: place, player, local, &step)
                }
            } else {
                stoppedTarget = nil
                if out, isAtEnd(player) {
                    // The last second is not corrected any more, only not begun before the room is there.
                    let early = player.position - here
                    chase = nil
                    holding = (holding || justLanded) && early > WatchTuning.ignore
                    if holding { step.next = min(step.next, early / s.speed * 1000) }
                } else {
                    correct(off, s, player, place, local, now, &step)
                }
                justLanded = false
            }
        }
        let mayPlay = !ended || (out && isSettled(player) && !isAtEnd(player, within: 0.05))
        tell(paused: !runs || holding, speed: s.speed * (chase?.factor ?? 1), mayPlay: mayPlay, player, local, &step)
        if seek != nil || toldPaused != nil || toldSpeed != nil { step.next = min(step.next, 50) }
    }

    /// Whether the room gets to the end of this copy with this player, which may still be landing, and the file has not
    /// played out since. Whoever comes later only stands there: the end of their file would come in the middle of
    /// everybody's episode.
    private mutating func playsOut(_ s: WatchRoomState, _ here: Double, _ player: WatchSnapshot, _ now: Double) -> Bool {
        guard let end = player.duration else { return false }
        guard s.runs(at: now) else {
            due = here < end || (due && !finished)
            (begun, finished) = (false, false)
            return false
        }
        due = due || here < end
        guard here >= end - 1 else { return false }
        if isAtEnd(player), isSettled(player), !holding {
            if !player.paused { begun = true } else if begun { finished = true }
        }
        return due && !finished && (here - end) / s.speed * 1000 <= WatchTuning.finish
    }

    private mutating func correct(_ off: Double, _ s: WatchRoomState, _ player: WatchSnapshot, _ place: Double,
                                  _ local: Double, _ now: Double, _ step: inout WatchStep) {
        let moved = aim.map { abs($0.position + (now - $0.at) / 1000 * s.speed - place) > 0.3 } ?? true
        if abs(off) < WatchTuning.ignore {
            jumps = 0
            restarted = false
        }
        if abs(off) > WatchTuning.jump * min(1, s.speed), moved || local - landed.at > WatchTuning.settle {
            if moved { jumps = 0 }
            if jumps == WatchTuning.jumps, !restarted, !isPast(s, player, now), connected, let seat, !s.skip.contains(seat) {
                // Seeking takes longer here than the room can guess: start again together, once.
                restarted = true
                step.next = 0
                return waitForMe(seat, now)
            }
            jumps += 1
            chase = nil
            holding = false
            measured.count = 0
            aim = (place, now)
            let ahead = min(seekTime, WatchTuning.seekLead.upperBound) / 1000 * s.speed
            return jump(to: min(place + ahead, player.duration.map { max(0, $0 - 0.5) } ?? .infinity), player, local, &step)
        }
        if holding || (justLanded && off > WatchTuning.ignore) {
            // Landed early: stand still until the room is here.
            holding = off > 0
            chase = nil
            if holding { step.next = min(step.next, off / s.speed * 1000) }
            return
        }
        if let chase, chase.speed != s.speed { self.chase = nil }
        guard !player.paused, chase != nil || !differ(player.speed, s.speed) else {
            // Not running yet, or not at the room's speed, so there is nothing to measure.
            chase = nil
            measured.count = 0
            return
        }
        if let chase {
            let there = abs(off) <= WatchTuning.reached || (off > 0) == (chase.factor > 1)
            let planned = chase.off + (local - chase.since) / 1000 * s.speed * (chase.factor - 1)
            if there || abs(off - planned) > WatchTuning.ignore { self.chase = nil }
        } else if abs(off) < WatchTuning.ignore {
            measured.count = 0
        } else {
            if measured.count == 0 || local - measured.at >= WatchTuning.measureEvery * 0.9 {
                measured = (measured.count + 1, local)
            }
            step.next = min(step.next, WatchTuning.measureEvery)
            if measured.count == WatchTuning.measurements {
                let change = min(max(abs(off) / (WatchTuning.chase * s.speed), WatchTuning.slowest), WatchTuning.fastest)
                chase = (off > 0 ? 1 - change : 1 + change, s.speed, off, local)
                measured.count = 0
            }
        }
        if let chase { step.next = min(step.next, abs(off) / (s.speed * abs(chase.factor - 1)) * 1000) }
    }

    private mutating func jump(to position: Double, _ player: WatchSnapshot, _ local: Double, _ step: inout WatchStep) {
        seek = Seek(target: position, issued: local)
        step.commands.append(.seek(position))
    }

    /// Whatever the player does by itself is commanded back. One command per property at a time: the next waits until
    /// the player shows the last one, or did not follow it for too long.
    private mutating func tell(paused: Bool, speed: Double, mayPlay: Bool, _ player: WatchSnapshot, _ local: Double,
                               _ step: inout WatchStep) {
        if let told = toldSpeed, !differ(told.value, player.speed) || local - told.at > WatchTuning.obey { toldSpeed = nil }
        if let told = toldPaused, told.value == player.paused || local - told.at > WatchTuning.obey { toldPaused = nil }
        if toldSpeed == nil, differ(player.speed, speed) {
            toldSpeed = (speed, local)
            step.commands.append(.speed(speed))
        }
        if toldPaused == nil, player.paused != paused, paused || mayPlay {
            toldPaused = (paused, local)
            step.commands.append(paused ? .pause : .play)
        }
    }

    /// Sends own changes, or a repair when the copy the server keeps lacks something.
    private mutating func publish(_ local: Double, _ now: Double, _ step: inout WatchStep) -> WatchRoomState? {
        guard connected, let seat else { return nil }
        if !sure {
            let since = unsureSince ?? local
            unsureSince = since
            if local - since > WatchTuning.learn, pending.isEmpty {
                // Someone who was here all the time would have repaired the server's copy by now.
                confirmed = raw
                becomeSure()
            }
        }
        if draft?.state.change.isEmpty == true, confirmed?.rebased == false, !unsaved { draft = nil }
        if let draft, draft.state.change == [.wait] {
            var before = confirmed
            for sent in pending { before = .merge(before, sent.state, now: sent.now) }
            if let before, state?.says(the: before, now: now) == true { self.draft = nil }
        }
        if sure || unsaved, draft == nil, pending.isEmpty, let confirmed, confirmed.rebased || unsaved {
            let since = rebasedSince ?? local
            rebasedSince = since
            // Its author repairs it, or the smallest seat when the author is gone. The others step in after a while,
            // because either may have come too late to know.
            let gone = !members.contains(confirmed.seat) && seat == members.min()
            let due = unsaved || confirmed.seat == seat || gone ? since
                : since + WatchTuning.repair + WatchTuning.repairPerSeat * Double(seat)
            if local >= due { put(confirmed, [], now) } else { step.next = min(step.next, due - local) }
        }
        guard let draft, var s = state else { return nil }
        var change = draft.state.change
        if !draft.state.media.isSameEpisode(as: s.media) {
            // The room went to another episode while this waited to be sent: a seek in the old one is void.
            change.remove(.position)
            if change.isEmpty {
                self.draft = nil
                return nil
            }
        }
        let due = lastPublish + (draft.operation ? WatchTuning.publish : WatchTuning.publishAutomatic)
        guard local >= due else {
            step.next = min(step.next, due - local)
            return nil
        }
        s.position = s.position(at: now)
        s.at = max(s.at, now)
        if change.contains(.position), !s.paused, s.wait.isEmpty { s.at = max(s.at, now + lead) }
        s.rebased = false
        s.seat = seat
        s.id = draft.state.id
        s.change = change
        s.base = base
        pending.append(Sent(state: s, now: now))
        self.draft = nil
        unsaved = false
        lastPublish = local
        return s
    }

    // MARK: Helpers

    private func shows(_ player: WatchSnapshot, _ media: WatchMedia) -> Bool {
        player.media?.isSameEpisode(as: media) == true
    }

    private func isAtEnd(_ player: WatchSnapshot, within seconds: Double = 1) -> Bool {
        player.duration.map { player.position >= $0 - seconds } ?? false
    }

    private func isPast(_ s: WatchRoomState, _ player: WatchSnapshot, _ now: Double) -> Bool {
        player.duration.map { s.position(at: now) + offset >= $0 - 0.5 } ?? false
    }

    /// Players may round the speed they show.
    private func differ(_ one: Double, _ other: Double) -> Bool { abs(one - other) >= 0.01 }

    /// Loaded, not buffering, and no seek under way.
    private func isSettled(_ player: WatchSnapshot) -> Bool {
        loaded && player.ready && !player.seeking && seek == nil && roomMedia.map { shows(player, $0) } == true
    }

    private func target(_ s: WatchRoomState, _ player: WatchSnapshot, _ now: Double) -> Double {
        min(max(0, s.position(at: now) + offset), player.duration.map { max(0, $0 - 0.5) } ?? .infinity)
    }
}

private extension WatchRoomState {
    /// What a viewer does, as opposed to waiting and repairs.
    static let operations: Set<Change> = [.media, .position, .paused, .speed, .skip]
}
