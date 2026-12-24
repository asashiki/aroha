import Foundation
import Observation

/// What a room steers. `watchSnapshot` is read often and must be cheap.
@MainActor public protocol WatchPlayer: AnyObject {
    var watchSnapshot: WatchSnapshot { get }
    /// The room waits after `.open` until the episode is loaded, `reportMissing()` is called, or somebody skips the wait.
    /// While the player keeps showing another episode, the same `.open` comes again every 10 seconds: ignore it while the
    /// viewer is being asked something. From then on `watchSnapshot.media` must be the very one the command brought: with an
    /// entry of the app's own library there, the room waits for ever and has it opened again every 10 seconds.
    func perform(_ command: WatchCommand)
}

/// Watching together: one member's side of a room. Joins the connection, the shared state and the local player.
///
/// What the player already shows on joining stays private: to share it, call `act(.open(media, at: position))`.
@MainActor @Observable
public final class WatchParty {
    public enum Phase: Equatable, Sendable {
        case idle, connecting, connected, reconnecting
        case ended(WatchEnd)
    }

    public struct Member: Identifiable, Equatable, Sendable {
        public let seat: Int
        public let isMe: Bool
        public internal(set) var name = ""
        public internal(set) var ready = true
        public internal(set) var media = WatchEngine.MediaStatus.other
        public internal(set) var muted = true
        /// Where the room is when this member's copy has played out, in seconds. nil: not known, so do not wait for them.
        public internal(set) var end: Double?
        public var id: Int { seat }
    }

    public struct ChatLine: Identifiable, Equatable, Sendable {
        public let id: String
        /// Where its author sat when it was written, whoever sits there now. nil only for what this member wrote before
        /// having a seat at all: then `isMine` is true, and the present seat will do.
        public let seat: Int?
        /// Empty until its author's name is known.
        public internal(set) var name: String
        public let text: String
        public let isMine: Bool
        /// The room has it. Until then it is sent again after every reconnect.
        public internal(set) var isSent: Bool
        /// The name is still to come, as long as the author keeps the seat.
        var awaitsName = false
    }

    public private(set) var phase = Phase.idle
    /// Everyone in the room by seat, including this member.
    public private(set) var members: [Member] = []
    public private(set) var chat: [ChatLine] = []
    /// What the room is doing, own operations included at once.
    public private(set) var state: WatchRoomState?
    /// Where the room is right now in this member's own copy, `offset` included. nil while there is no state, or the server's
    /// time is not known: before the first connection and after sleep. It may lie beyond the end of this copy, which is for
    /// the app to handle. It moves with time, so reading it does not make a view update.
    public var position: Double? {
        guard let state = engine.state, let server = time.server else { return nil }
        return max(0, state.position(at: server) + engine.offset)
    }
    /// Grows each time an operation may not have reached the room, because the connection broke. Rather once too often: now
    /// and then it did get there.
    public private(set) var lostOperations = 0
    /// The room has been waiting for 30 seconds: offer `act(.skipWaiting)` and `keepWaiting()`.
    public private(set) var asksToSkip = false

    public var muted = true { didSet { refresh() } }
    /// This member has no copy of the room's episode, so nobody waits for them. Set by `reportMissing`, over when the
    /// room moves on, a copy is opened after all, or this member leaves.
    public private(set) var missing = false
    /// How many seconds later than the others' this copy is at the same scene.
    public var offset = 0.0 { didSet { engine.offset = offset; refresh() } }

    public let invite: WatchInvite
    /// What the others see. Cleaned and shortened on setting; a change reaches them at once.
    public var name: String {
        didSet {
            let cleaned = WatchMessage.name(name)
            // Setting it once more comes back here.
            guard name == cleaned else { return name = cleaned }
            guard name != oldValue else { return }
            if let me = members.firstIndex(where: \.isMe) { members[me].name = name }
            tell(.hello(name: name))
        }
    }
    /// Called for each operation of somebody else, with the seat, what it changed, and the room after it. Not for waiting,
    /// repairs, own operations, or what happened while this member was away. Dragging a slider makes several in a row:
    /// put those together before showing them.
    @ObservationIgnored public var onOperation: ((_ seat: Int, _ change: Set<WatchRoomState.Change>, _ state: WatchRoomState) -> Void)?
    /// For voice chat, in the order things happen. Set it before `join()`, or the first `joined` is missed.
    @ObservationIgnored public var onVoice: ((WatchVoiceEvent) -> Void)?

    @ObservationIgnored private weak var player: (any WatchPlayer)?
    @ObservationIgnored private let cipher: WatchCipher
    @ObservationIgnored private let transport: any WatchTransport
    @ObservationIgnored private let now: @Sendable () -> Double
    /// Milliseconds of sleep in all.
    @ObservationIgnored private let slept: @Sendable () -> Double
    /// Proves to the server that a returning connection is the same member. Never shown to the room.
    @ObservationIgnored private let token = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()

    @ObservationIgnored private var engine = WatchEngine()
    @ObservationIgnored private var connection: WatchConnection?
    /// The connection the last welcome came from; nil while there is none.
    @ObservationIgnored private var link: Int?
    @ObservationIgnored private var serverOffset: Double?
    @ObservationIgnored private var timer: Task<Void, Never>?
    /// `slept` when the player was last looked at.
    @ObservationIgnored private var sleptBefore: Double?
    @ObservationIgnored private var isTicking = false
    /// Without a status: it has to be said again, whatever it is.
    @ObservationIgnored private var toldStatus: (status: WatchStatus?, at: Double)?
    /// Seats that came in and still need our name and status, and when each was last told.
    @ObservationIgnored private var newcomers: Set<Int> = []
    @ObservationIgnored private var introduced: [Int: Double] = [:]
    @ObservationIgnored private var askedAt: Double?
    /// Voice chat was told `joined` and not yet `roomLost`.
    @ObservationIgnored private var hasVoiceRoom = false
    @ObservationIgnored private var relays = WatchRelayDesk()

    /// The player is held weakly, so keep it as long as the room. Once it is gone, this member counts as someone who has
    /// closed the player.
    public convenience init(invite: WatchInvite, name: String, player: any WatchPlayer) {
        self.init(invite: invite, name: name, player: player, transport: WatchURLTransport(), now: WatchClock.local)
    }

    init(invite: WatchInvite, name: String, player: any WatchPlayer, transport: any WatchTransport, now: @escaping @Sendable () -> Double,
         slept: @escaping @Sendable () -> Double = WatchClock.slept) {
        self.invite = invite
        self.name = WatchMessage.name(name)
        self.player = player
        self.transport = transport
        self.now = now
        self.slept = slept
        cipher = WatchCipher(invite)
    }

    // MARK: Coming and going

    public func join() {
        guard connection == nil else { return }
        let connection = WatchConnection(url: invite.socketURL(member: token), transport: transport, now: now)
        self.connection = connection
        phase = .connecting
        Task { [weak self] in
            await connection.start()
            for await event in connection.events {
                guard let self, self.connection === connection else { break }
                self.handle(event)
            }
            await connection.stop()
        }
    }

    public func leave() {
        end(.idle)
        chat = []
    }

    private func end(_ phase: Phase) {
        if let connection { Task { await connection.stop() } }
        connection = nil
        link = nil
        timer?.cancel()
        // The player goes on alone, without the room's hold or catching up. At the end of a file, playing would start it over.
        if let state = engine.state, let player, engine.mediaStatus == .same {
            let seen = player.watchSnapshot
            player.perform(.speed(state.speed))
            let isOver = seen.duration.map { seen.position >= $0 - 1 } ?? false
            // While the room waits, its pause may still be on the way to the player.
            if !state.paused, !isOver, seen.paused || !state.wait.isEmpty { player.perform(.play) }
        }
        engine = WatchEngine()
        engine.offset = offset
        state = nil
        missing = false
        members = []
        asksToSkip = false
        sleptBefore = nil
        serverOffset = nil
        self.phase = phase
        // After everything else: whoever is told may join again right away.
        relays.disconnected()
        relays = WatchRelayDesk()
        loseVoiceRoom()
    }

    // MARK: Using it

    /// What this member does, from every button, key and menu. It works in the room at once and without one as well.
    /// Whatever changes in the player otherwise is not an operation, and the player is brought back to the room.
    public func act(_ action: WatchAction) {
        guard connection != nil else { return actAlone(action) }
        engine.act(action, snapshot, time)
        refresh()
    }

    /// There is no room to agree with.
    private func actAlone(_ action: WatchAction) {
        switch action {
        case .open(let media, let position):
            player?.perform(.open(media))
            if position > 0 { player?.perform(.seek(position)) }
        case .play: player?.perform(.play)
        case .pause: player?.perform(.pause)
        case .seek(let position): player?.perform(.seek(position))
        case .speed(let speed): player?.perform(.speed(speed))
        case .skipWaiting: break
        }
    }

    /// Call when the player has loaded, buffered, sought or closed something, so that it is looked at right away.
    public func playerChanged() { refresh() }

    public func send(chat text: String) {
        let text = WatchMessage.chat(text)
        guard connection != nil, !text.isEmpty else { return }
        let line = ChatLine(id: UUID().uuidString, seat: engine.seat, name: name, text: text, isMine: true, isSent: false)
        add(line)
        tell(.chat(id: line.id, text: text))
    }

    /// Passes something on to the voice chat of the member on this seat. At most 8192 bytes of UTF-8, and about 30 in
    /// ten seconds; what the viewer does goes first. Thrown away when it is longer, while not connected, or when nobody
    /// is there, so voice chat has to repeat what matters.
    public func send(signal: String, to seat: Int) {
        guard let connection, let link, let own = engine.seat, isOther(seat), members.contains(where: { $0.seat == seat }),
              let plain = WatchMessage.signal(signal).encoded(seat: own) else { return }
        let text = WatchUp.send(cipher.seal(plain), to: seat)
        // Escapes can make a text many times longer, and the server ends the connection for a message above its limit.
        guard text.utf8.count <= 16_384 else { return }
        connection.send(signal: text, to: seat, link: link)
    }

    /// A relay for members who cannot reach each other: the last one while it is good for five more minutes, else a new
    /// one. nil when the server has none or gives none, after five seconds without an answer, and without a room.
    public func relay() async -> WatchRelay? {
        guard let connection, let link else { return nil }
        return await relays.relay(at: now()) { connection.send(WatchUp.relay, link: link, answered: false) }
    }

    /// The answer to `WatchCommand.open` when there is nothing to open.
    public func reportMissing() {
        engine.missing = true
        refresh()
    }

    /// Asks again after another 30 seconds.
    public func keepWaiting() {
        askedAt = now()
        asksToSkip = false
    }

    // MARK: Events

    private func handle(_ event: WatchConnection.Event) {
        switch event {
        case .offset(let offset): serverOffset = offset
        case .welcome(let link, let seat, let seats, let last): welcome(link, seat, seats, last)
        case .join(let seat):
            if !members.contains(where: { $0.seat == seat }) {
                members.append(Member(seat: seat, isMe: false))
                members.sort { $0.seat < $1.seat }
            }
            newcomers.insert(seat)
            engine.memberJoined(seat)
            tellVoice(.personJoined(seat), about: seat)
        case .leave(let seat):
            members.removeAll { $0.seat == seat }
            newcomers.remove(seat)
            // Whoever takes the seat next did not write these.
            for line in chat.indices where chat[line].seat == seat { chat[line].awaitsName = false }
            engine.memberLeft(seat)
            tellVoice(.personLeft(seat), about: seat)
        case .message(let envelope): receive(envelope)
        case .relay(let offer):
            let time = time
            relays.answer(time.server.flatMap { offer?.relay(at: $0) }, at: time.local)
        case .down:
            link = nil
            phase = .reconnecting
            engine.disconnected()
            relays.disconnected()
            loseVoiceRoom()
        case .ended(let reason):
            engine.disconnected()
            return end(.ended(reason))
        }
        refresh()
    }

    private func welcome(_ link: Int, _ seat: Int, _ seats: [Int], _ last: WatchEnvelope?) {
        self.link = link
        phase = .connected
        let known = Dictionary(uniqueKeysWithValues: members.filter { !$0.isMe }.map { ($0.seat, $0) })
        members = Set(seats).union([seat]).sorted().map { $0 == seat ? Member(seat: $0, isMe: true, name: name) : known[$0] ?? Member(seat: $0, isMe: false) }
        newcomers = []
        // The seats may have changed hands meanwhile.
        for line in chat.indices { chat[line].awaitsName = false }
        introduced = [:]
        toldStatus = nil
        let kept = last.flatMap { envelope -> WatchRoomState? in
            guard case .state(let state) = open(envelope) else { return nil }
            return state
        }
        if engine.welcome(seat: seat, members: seats, last: kept) { lostOperations += 1 }
        tell(.hello(name: name))
        for line in chat where line.isMine && !line.isSent { tell(.chat(id: line.id, text: line.text)) }
        hasVoiceRoom = true
        onVoice?(.joined(others: members.map(\.seat).filter(isOther)))
    }

    /// A seat somebody else can have, whatever the server says.
    private func isOther(_ seat: Int) -> Bool { (1...4).contains(seat) && seat != engine.seat }

    private func tellVoice(_ event: WatchVoiceEvent, about seat: Int) {
        guard let link, isOther(seat) else { return }
        connection?.forgetSignals(to: seat, link: link)
        onVoice?(event)
    }

    private func loseVoiceRoom() {
        guard hasVoiceRoom else { return }
        hasVoiceRoom = false
        onVoice?(.roomLost)
    }

    private func open(_ envelope: WatchEnvelope) -> WatchMessage? {
        cipher.open(envelope.body).flatMap { WatchMessage($0, in: envelope) }
    }

    private func receive(_ envelope: WatchEnvelope) {
        guard let message = open(envelope) else {
            // Perhaps the server keeps this now, and whoever comes next could not read it.
            if envelope.seq != nil { engine.keptWasReplaced() }
            return
        }
        guard let index = members.firstIndex(where: { $0.seat == envelope.from }) else { return }
        let isMine = members[index].isMe
        switch message {
        case .state(let state):
            engine.receive(state, now: envelope.now)
            if !isMine { tellOperation(state) }
        case .hello(let name):
            guard !isMine else { return }
            members[index].name = name
            for line in chat.indices where chat[line].awaitsName && chat[line].seat == envelope.from && !name.isEmpty {
                chat[line].name = name
                chat[line].awaitsName = false
            }
        case .status(let status):
            guard !isMine else { return }
            members[index].ready = status.ready
            members[index].media = status.media
            members[index].muted = status.muted
            members[index].end = status.end
        case .chat(let id, let text):
            if let line = chat.firstIndex(where: { $0.id == id }) {
                // Our own line coming back, or one that was sent again after a reconnect.
                if isMine { chat[line].isSent = true }
            } else {
                let name = members[index].name
                add(ChatLine(id: id, seat: envelope.from, name: name, text: text, isMine: isMine, isSent: true, awaitsName: name.isEmpty))
            }
        case .signal(let text):
            if !isMine, isOther(envelope.from) { onVoice?(.signal(text, from: envelope.from)) }
        case .other: break
        }
    }

    private func tellOperation(_ sent: WatchRoomState) {
        guard let state = engine.state else { return }
        var change = sent.change.subtracting([.wait])
        // A seek in the episode before is void.
        if !sent.media.isSameEpisode(as: state.media) { change.remove(.position) }
        if !change.isEmpty { onOperation?(sent.seat, change, state) }
    }

    private func add(_ line: ChatLine) {
        chat.append(line)
        if chat.count > 500 { chat.removeFirst() }
    }

    // MARK: Telling the room

    /// Thrown away while there is no connection: after the next welcome everything still true is told again.
    private func tell(_ message: WatchMessage, to other: Int? = nil) {
        guard let connection, let link, let seat = engine.seat, let plain = message.encoded(seat: seat) else { return }
        let (keep, notice): (Bool, WatchConnection.Notice?) = switch message {
        case .state: (true, nil)
        case .hello: (false, .hello(to: other))
        case .status: (false, .status(to: other))
        case .chat, .signal, .other: (false, nil)
        }
        connection.send(WatchUp.send(cipher.seal(plain), keep: keep, to: other), link: link, answered: other == nil, as: notice)
    }

    /// Only when the player itself shows the room's episode: right after a change the engine counts the new one as open,
    /// while the player still has the length of the one before. A copy that is over before the room begins ends at 0.
    private func end(of seen: WatchSnapshot) -> Double? {
        guard let media = engine.state?.media, seen.media?.isSameEpisode(as: media) == true, let duration = seen.duration else { return nil }
        return max(0, ((duration - engine.offset) * 10).rounded() / 10)
    }

    private func introduce(_ seen: WatchSnapshot, at now: Double) {
        let status = WatchStatus(ready: engine.isReady, media: player == nil ? .other : engine.mediaStatus, muted: muted, end: end(of: seen))
        if let me = members.firstIndex(where: \.isMe) {
            var member = members[me]
            (member.ready, member.media, member.muted, member.end) = (status.ready, status.media, status.muted, status.end)
            if members[me] != member { members[me] = member }
        }
        // At most twice a second, however fast the player flips between ready and not ready.
        if toldStatus == nil || toldStatus!.status != status && now - toldStatus!.at >= 500 {
            toldStatus = (status, now)
            tell(.status(status))
        }
        // Someone who keeps reconnecting must not make everyone else send without end.
        for seat in newcomers where now - (introduced[seat] ?? -.infinity) >= 2000 {
            introduced[seat] = now
            newcomers.remove(seat)
            tell(.hello(name: name), to: seat)
            tell(.status(status), to: seat)
        }
    }

    // MARK: Ticking

    private var snapshot: WatchSnapshot { player?.watchSnapshot ?? WatchSnapshot() }

    private var time: WatchTime {
        let local = now()
        return WatchTime(local: local, server: hasSlept ? nil : serverOffset.map { local + $0 })
    }

    /// The Mac slept, and its clock drifted against the server's: follow nobody before both are asked again. An app that
    /// was only held up for a while still knows the time.
    private var hasSlept: Bool { sleptBefore.map { slept() - $0 > 5000 } ?? false }

    /// Lets the engine look at the player now, and again when it wants to.
    private func refresh() {
        guard connection != nil else { return }
        // Nothing will ever open here, so nobody has to wait for it.
        if player == nil { engine.missing = true }
        // A player may report a change while it is performing a command: look again right after.
        guard !isTicking else { return schedule(after: 0) }
        isTicking = true
        defer { isTicking = false }

        if hasSlept {
            serverOffset = nil
            let connection = connection
            Task { await connection?.reconnectNow() }
        }
        sleptBefore = slept()
        let time = time, seen = snapshot
        let step = engine.tick(seen, time)
        schedule(after: step.next)
        // First, because whoever performs a command may ask what it is for.
        if state != engine.state {
            if let old = state?.media, let new = engine.state?.media, !old.isSameEpisode(as: new) {
                // What everyone said about the end was about the episode before.
                for index in members.indices { members[index].end = nil }
                toldStatus?.status = nil
            }
            state = engine.state
        }
        if missing != (engine.missing && player != nil) { missing.toggle() }
        for command in step.commands { player?.perform(command) }
        if let publish = step.publish {
            tell(.state(publish))
            // The others forget this member's end when they hear of another episode, so it has to follow once more.
            if publish.change.contains(.media) { toldStatus?.status = nil }
        }
        if link != nil { introduce(seen, at: time.local) }
        askAboutWaiting(at: time.local)
    }

    private func schedule(after delay: Double) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delay))
            if !Task.isCancelled { self?.refresh() }
        }
    }

    private func askAboutWaiting(at now: Double) {
        guard let since = engine.waitingSince else {
            askedAt = nil
            if asksToSkip { asksToSkip = false }
            return
        }
        if !asksToSkip, now - max(since, askedAt ?? since) >= 30_000 { asksToSkip = true }
    }
}

// The token and the address with the room number are enough to take over the seat, so a dump must not show them.
extension WatchParty: CustomReflectable {
    nonisolated public var customMirror: Mirror { Mirror(self, children: ["invite": invite]) }
}
