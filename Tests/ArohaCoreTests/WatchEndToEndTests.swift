import Foundation
import Testing
@testable import ArohaCore

private let show = (1...4).map { WatchMedia(title: "青之箱 第二季", episode: $0, bangumi: .init(subject: 548156, episode: $0), duration: 1420) }

/// Repeatable choices; what they meet on the network and in the server still differs from run to run.
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func chance(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &self) < p }
    mutating func pick(_ range: ClosedRange<Double>) -> Double { .random(in: range, using: &self) }
}

/// A network with delay, jitter and three ways to break. Keeps the order of messages, as TCP does.
private final class RoughTransport: WatchTransport, @unchecked Sendable {
    enum Cut: CaseIterable {
        case clean, abrupt
        /// The client gives up while the server still believes in the connection.
        case oneSided
    }

    final class Socket: WatchSocket, @unchecked Sendable {
        let inner: any WatchSocket
        private let incoming: AsyncStream<(due: Double, line: Result<String, WatchSocketClosed>)>
        private let arrive: AsyncStream<(due: Double, line: Result<String, WatchSocketClosed>)>.Continuation
        private let leave: AsyncStream<(due: Double, text: String)>.Continuation
        private let delay: @Sendable () -> Double
        private var tasks: [Task<Void, Never>] = []

        init(_ inner: any WatchSocket, delay: @escaping @Sendable () -> Double, tap: (@Sendable (String) -> Void)?) {
            self.inner = inner
            self.delay = delay
            (incoming, arrive) = AsyncStream.makeStream()
            let (outgoing, leave) = AsyncStream<(due: Double, text: String)>.makeStream()
            self.leave = leave
            tasks.append(Task { [arrive] in
                var last = 0.0
                while !Task.isCancelled {
                    let line: Result<String, WatchSocketClosed>
                    do { line = .success(try await inner.receive()) } catch { line = .failure(error as? WatchSocketClosed ?? WatchSocketClosed()) }
                    if case .success(let text) = line { tap?(text) }
                    last = max(last, WatchClock.local() + delay())
                    arrive.yield((last, line))
                    if case .failure = line { return }
                }
            })
            tasks.append(Task {
                var last = 0.0
                for await (due, text) in outgoing {
                    last = max(last, due)
                    try? await Task.sleep(for: .milliseconds(max(0, last - WatchClock.local())))
                    if Task.isCancelled { return }
                    try? await inner.send(text)
                }
            })
        }

        func send(_ text: String) async throws { leave.yield((WatchClock.local() + delay(), text)) }

        func receive() async throws -> String {
            for await (due, line) in incoming {
                try? await Task.sleep(for: .milliseconds(max(0, due - WatchClock.local())))
                return try line.get()
            }
            throw WatchSocketClosed()
        }

        func close() {
            sever()
            inner.close()
        }

        /// What is still on its way is lost, in both directions.
        func sever() {
            for task in tasks { task.cancel() }
            arrive.finish()
            leave.finish()
        }
    }

    private struct NoNetwork: WatchSocket {
        func send(_ text: String) async throws { throw WatchSocketClosed() }
        func receive() async throws -> String {
            try? await Task.sleep(for: .milliseconds(20))
            throw WatchSocketClosed()
        }
        func close() {}
    }

    private let lock = NSLock()
    private var current: Socket?
    private var abandoned: [Socket] = []
    private var isDown = false
    private let base: Double
    private let tap: (@Sendable (String) -> Void)?

    init(base: Double, tap: (@Sendable (String) -> Void)? = nil) {
        self.base = base
        self.tap = tap
    }

    func open(_ url: URL) -> any WatchSocket {
        lock.withLock {
            if isDown { return NoNetwork() }
            let base = base
            // Mostly quick, now and then a hiccup.
            let socket = Socket(WatchURLTransport().open(url), delay: { base * .random(in: 1...1.6) + (.random(in: 0..<1) < 0.05 ? .random(in: 50...250) : 0) }, tap: tap)
            current = socket
            return socket
        }
    }

    func cut(_ cut: Cut) {
        lock.withLock {
            isDown = true
            guard let socket = current else { return }
            switch cut {
            case .clean: socket.close()
            case .abrupt:
                (socket.inner as! WatchURLTransport.Socket).task.cancel()
                socket.sever()
            case .oneSided:
                abandoned.append(socket)
                socket.sever()
            }
        }
    }

    func restore() { lock.withLock { isDown = false } }
    func hangUp() { lock.withLock { for socket in abandoned { socket.inner.close() } } }
}

/// Plays without a picture. Everything takes time: commands, starting, seeking, loading, stalls.
@MainActor private final class FakePlayer: WatchPlayer {
    private(set) var media: WatchMedia?
    private var position = 0.0
    private var isPaused = true
    private var speed = 1.0
    private var isLoaded = false
    private var isStalled = false
    private var isSeeking = false
    /// Counts seeks and loads, so that a late landing of an earlier one does nothing.
    private var jumps = 0
    private var startsAt = 0.0
    private var settled = WatchClock.local()
    private var plans: [(at: Double, run: () -> Void)] = []
    private var dice: Dice
    private let rate: Double
    var library = show
    var seekTime = 60.0...900
    var loadTime = 200.0...1800
    var changed: () -> Void = {}
    var cannotOpen: () -> Void = {}
    private(set) var commands: [WatchCommand] = []

    init(seed: UInt64) {
        dice = Dice(state: seed)
        rate = 1 + dice.pick(-0.0002...0.0002)
    }

    private func settle() {
        let now = WatchClock.local()
        while let next = plans.indices.min(by: { plans[$0].at < plans[$1].at }), plans[next].at <= now {
            let plan = plans.remove(at: next)
            move(to: plan.at)
            plan.run()
        }
        move(to: now)
    }

    private func move(to time: Double) {
        if isLoaded, !isPaused, !isStalled, !isSeeking {
            position = min(duration, position + max(0, time - max(settled, startsAt)) / 1000 * speed * rate)
        }
        settled = max(settled, time)
    }

    private func plan(after delay: Double, _ run: @escaping () -> Void) {
        settle()
        plans.append((WatchClock.local() + delay, run))
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delay + 1))
            self?.settle()
            self?.changed()
        }
    }

    /// Of every episode, in this member's copies.
    var duration = 1420.0
    var isRunning: Bool { settle(); return isLoaded && !isPaused && !isStalled && !isSeeking }
    var exactPosition: Double { settle(); return position }

    var watchSnapshot: WatchSnapshot {
        settle()
        return WatchSnapshot(media: media, position: (position * 24).rounded(.down) / 24, duration: isLoaded ? duration : nil, paused: isPaused, speed: speed,
                             ready: isLoaded && !isStalled && !isSeeking, seeking: isSeeking)
    }

    func perform(_ command: WatchCommand) {
        commands.append(command)
        if case .open(let media) = command, !library.contains(media) { return cannotOpen() }
        apply(command)
    }

    /// Also what the player does without being told.
    func apply(_ command: WatchCommand) {
        switch command {
        case .open(let media):
            settle()
            self.media = media
            (isLoaded, isSeeking, isPaused, position) = (false, false, false, 0)
            jumps += 1
            let jump = jumps
            plan(after: dice.pick(loadTime)) { [self] in
                guard jump == jumps else { return }
                isLoaded = true
                startsAt = settled
            }
        case .play:
            let lag = dice.pick(20...150)
            plan(after: dice.pick(2...25)) { [self] in
                if isPaused { startsAt = settled + lag }
                isPaused = false
            }
        case .pause: plan(after: dice.pick(2...25)) { [self] in isPaused = true }
        case .speed(let value): plan(after: dice.pick(2...25)) { [self] in speed = value }
        case .seek(let target):
            settle()
            guard isLoaded else { return }
            isSeeking = true
            position = min(max(target, 0), duration)
            jumps += 1
            let jump = jumps
            plan(after: dice.pick(seekTime)) { [self] in
                guard jump == jumps else { return }
                isSeeking = false
                startsAt = settled
            }
        }
    }

    /// By the viewer.
    func close() {
        settle()
        jumps += 1
        media = nil
        (isLoaded, isSeeking, isPaused, position) = (false, false, true, 0)
        changed()
    }

    func stall(for time: Double) {
        settle()
        isStalled = true
        plan(after: time) { [self] in isStalled = false }
    }

    func recover() {
        settle()
        isStalled = false
        changed()
    }
}

/// One member with a player, a wrong clock and a bad network.
@MainActor private final class Guest {
    let player: FakePlayer
    let transport: RoughTransport
    let party: WatchParty
    private(set) var ops: [(change: WatchRoomState.Change, at: Double)] = []
    var lastCut = -Double.infinity

    /// `other`: a transport to use instead of the rough one.
    init(_ invite: WatchInvite, name: String, seed: UInt64, base: Double? = nil, clock: PushedClock = PushedClock(),
         through other: (any WatchTransport)? = nil, tap: (@Sendable (String) -> Void)? = nil) {
        var dice = Dice(state: seed)
        player = FakePlayer(seed: seed &+ 1)
        transport = RoughTransport(base: base ?? dice.pick(5...80), tap: tap)
        let ahead = dice.pick(-1e9...1e9), rate = 1 + dice.pick(-0.0001...0.0001)
        party = WatchParty(invite: invite, name: name, player: player, transport: other ?? transport, now: { clock.now() * rate + ahead },
                           slept: { clock.slept() })
        player.changed = { [weak party] in party?.playerChanged() }
        player.cannotOpen = { [weak party] in party?.reportMissing() }
    }

    func act(_ action: WatchAction) {
        party.act(action)
        let change: WatchRoomState.Change = switch action {
        case .open: .media
        case .play, .pause: .paused
        case .seek: .position
        case .speed: .speed
        case .skipWaiting: .skip
        }
        ops.append((change, WatchClock.local()))
    }

    /// The player changes by itself: a script, the system, the end of a file.
    func stray(_ command: WatchCommand) {
        player.apply(command)
        player.changed()
    }

    var hasEpisode: Bool { party.state.map { player.library.contains($0.media) } ?? false }
    var isSettled: Bool {
        let seen = player.watchSnapshot
        return party.phase == .connected && party.state?.wait == [] && (!hasEpisode || seen.ready && seen.media == party.state?.media)
    }
    var scene: Double { player.exactPosition - party.offset }
    /// With a negative offset the copy begins after the room's first seconds and can only stand at its own beginning.
    var isBeforeItsBeginning: Bool { party.offset < 0 && player.exactPosition < 0.05 }
}

/// The system's sockets, counted for as long as they live.
private final class CountedTransport: WatchTransport, @unchecked Sendable {
    private struct Entry { weak var socket: WatchURLTransport.Socket? }
    private let lock = NSLock()
    private var entries: [Entry] = []
    var alive: Int { lock.withLock { entries.count { $0.socket != nil } } }

    func open(_ url: URL) -> any WatchSocket {
        let socket = WatchURLTransport().open(url)
        lock.withLock { entries.append(Entry(socket: socket as? WatchURLTransport.Socket)) }
        return socket
    }
}

final class PushedClock: @unchecked Sendable {
    private let lock = NSLock()
    private var ahead = 0.0, asleep = 0.0
    func now() -> Double { lock.withLock { WatchClock.local() + ahead } }
    func slept() -> Double { lock.withLock { asleep } }
    /// Time in which the app gets nothing done, while everything else goes on.
    func push(_ time: Double) { lock.withLock { ahead += time } }
    func sleep(_ time: Double) { lock.withLock { (ahead, asleep) = (ahead + time, asleep + time) } }
}

/// The room's messages in the server's order, as one member who is never cut off received them.
private final class RoomLog: @unchecked Sendable {
    private let cipher: WatchCipher
    private let lock = NSLock()
    private var entries: [(at: Double, state: WatchRoomState)] = []
    var states: [(at: Double, state: WatchRoomState)] { lock.withLock { entries } }

    init(_ invite: WatchInvite) { cipher = WatchCipher(invite) }

    func add(_ text: String) {
        guard case .message(let envelope) = WatchDown(text), let data = cipher.open(envelope.body),
              case .state(let state) = WatchMessage(data, in: envelope) else { return }
        lock.withLock { entries.append((WatchClock.local(), state)) }
    }
}

private func sameContent(_ a: WatchRoomState, _ b: WatchRoomState) -> Bool {
    let at = max(a.at, b.at)
    return a.media == b.media && a.paused == b.paused && a.speed == b.speed && Set(a.wait) == Set(b.wait) && Set(a.skip) == Set(b.skip)
        && abs(a.position(at: at) - b.position(at: at)) < 0.05
}

@Suite(.enabled(if: LocalRoomServer.node != nil, "needs node to run the room server"))
@MainActor struct WatchEndToEndTests {
    private static let seed = ProcessInfo.processInfo.environment["WATCH_SEED"].flatMap { UInt64($0) } ?? .random(in: 0..<1_000_000)

    /// Four people for 15 seconds of operations, stalls and broken connections, in several rooms at once.
    @Test func fourPlayersEndUpTogether() async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for room in 0..<6 {
                group.addTask { try await self.play(on: server, seed: Self.seed &* 100 &+ UInt64(room)) }
            }
            try await group.waitForAll()
        }
    }

    private func play(on server: LocalRoomServer, seed: UInt64) async throws {
        let note: Comment = "WATCH_SEED=\(Self.seed), room \(seed % 100)"
        var dice = Dice(state: seed)
        let invite = server.invite(), log = RoomLog(invite)
        let tap: @Sendable (String) -> Void = { log.add($0) }
        let guests: [Guest] = (1...4).map {
            Guest(invite, name: "guest \($0)", seed: seed &* 10 &+ UInt64($0), tap: $0 == 1 ? tap : nil)
        }
        if dice.chance(0.4) { guests[3].player.library = Array(show.prefix(2)) }
        if dice.chance(0.3) { guests[2].party.offset = dice.pick(-3...3) }
        guests[1].player.seekTime = 1000...2000
        for guest in guests {
            guest.party.join()
            try await Task.sleep(for: .milliseconds(dice.pick(0...200)))
        }
        for guest in guests { #expect(await eventually { guest.party.phase == .connected && guest.party.members.count == 4 }, note) }
        guests[0].act(.open(show[0], at: 30))
        // Before the room has an episode, a seek concerns only the own player.
        #expect(await eventually { guests.allSatisfy { $0.party.state != nil } }, note)

        let started = WatchClock.local(), end = started + 15_000
        var restores: [(at: Double, guest: Guest)] = []
        while case let now = WatchClock.local(), now < end {
            for item in restores where item.at <= now { item.guest.transport.restore() }
            restores.removeAll { $0.at <= now }
            let guest = guests.randomElement(using: &dice)!
            switch dice.pick(0...1) {
            case ..<0.65: act(guest, &dice)
            case ..<0.7: guest.stray([.pause, .play, .speed(2), .seek(dice.pick(0...1300))].randomElement(using: &dice)!)
            case ..<0.85: guest.player.stall(for: dice.chance(0.6) ? dice.pick(100...1500) : dice.pick(1500...4000))
            case ..<0.92 where guest !== guests[0] && !restores.contains { $0.guest === guest }:
                guest.lastCut = now
                guest.transport.cut(RoughTransport.Cut.allCases.randomElement(using: &dice)!)
                restores.append((now + dice.pick(0...1200), guest))
            default: break
            }
            // Sometimes right on top of each other.
            try await Task.sleep(for: .milliseconds(dice.chance(0.3) ? dice.pick(0...40) : dice.pick(100...700)))
        }
        for guest in guests {
            guest.transport.restore()
            guest.player.recover()
        }

        // Five seconds in a row in which everybody is ready.
        let stopped = WatchClock.local()
        var unready = stopped
        while case let now = WatchClock.local(), now < unready + 5000, now < stopped + 25_000 {
            if !guests.allSatisfy({ $0.isSettled }) { unready = now }
            try await Task.sleep(for: .milliseconds(20))
        }
        let settled = WatchClock.local()
        #expect(settled < stopped + 25_000, "somebody is never ready. \(note)")
        for _ in 0..<20 {
            compare(guests, note)
            try await Task.sleep(for: .milliseconds(250))
        }
        // A player that changes by itself is brought back, and nobody hears of it.
        for command in [WatchCommand.pause, .play, .speed(2), .seek(700)] {
            guests[0].stray(command)
            #expect(await eventually(within: 8) {
                let seen = guests[0].player.watchSnapshot
                return guests[0].player.isRunning == guests[1].player.isRunning && seen.speed == guests[0].party.state?.speed
                    && abs(guests[0].scene - guests[1].scene) <= 0.2
            }, "\(command) stays. \(note)")
        }
        #expect(!log.states.contains { $0.at > settled }, "the room still talks. \(note)")
        checkOperations(guests, log, note)

        // Whoever comes later finds the same room.
        guests[3].party.leave()
        #expect(await eventually { guests[0].party.members.count == 3 }, note)
        let fresh = Guest(invite, name: "fresh", seed: seed &+ 7)
        fresh.party.join()
        #expect(await eventually { fresh.party.state != nil && fresh.party.members.filter { !$0.name.isEmpty }.count == 4 }, note)
        if let seen = fresh.party.state, let here = guests[0].party.state { #expect(sameContent(seen, here), note) }
        for guest in guests + [fresh] {
            guest.party.leave()
            guest.transport.hangUp()
        }
    }

    private func act(_ guest: Guest, _ dice: inout Dice) {
        let here = guest.player.exactPosition
        switch dice.pick(0...1) {
        case ..<0.25: guest.act(.pause)
        case ..<0.55: guest.act(.play)
        case ..<0.65: guest.act(.seek(dice.pick(0...1300)))
        case ..<0.8: guest.act(.seek(max(0, here + (dice.chance(0.5) ? 10 : -10))))
        case ..<0.88: guest.act(.speed([0.75, 1, 1.25, 1.5].randomElement(using: &dice)!))
        case ..<0.94: guest.act(.open(show.randomElement(using: &dice)!, at: 0))
        default: if guest.party.state?.wait.isEmpty == false { guest.act(.skipWaiting) }
        }
    }

    private func compare(_ guests: [Guest], _ note: Comment) {
        guard let state = guests[0].party.state else { return _ = #expect(Bool(false), "no state. \(note)") }
        for guest in guests {
            #expect(guest.party.phase == .connected, note)
            #expect(guest.party.state.map { sameContent($0, state) } == true, "\(String(describing: guest.party.state)) is not \(state). \(note)")
        }
        #expect(state.wait.isEmpty, "\(state). \(note)")
        let watching = guests.filter(\.hasEpisode)
        for guest in watching { #expect(guest.player.media == state.media && guest.player.isRunning == !state.paused, "\(state) \(guest.player.watchSnapshot). \(note)") }
        let scenes = watching.filter { !$0.isBeforeItsBeginning }.map(\.scene)
        #expect(scenes.max()! - scenes.min()! <= 0.2, "\(scenes) \(state). \(note)")
    }

    /// Folds the server's order by hand: the last word on each thing must be what the room does.
    private func checkOperations(_ guests: [Guest], _ log: RoomLog, _ note: Comment) {
        let states = log.states.map(\.state)
        guard let result = guests[0].party.state else { return }
        if let last = states.last(where: { $0.change.contains(.media) }) { #expect(result.media == last.media, note) }
        if let last = states.last(where: { !$0.change.isDisjoint(with: [.paused, .media]) }) { #expect(result.paused == last.paused, note) }
        // A new episode goes on at the speed the room has.
        if let last = states.last(where: { $0.change.contains(.speed) }) { #expect(result.speed == last.speed, note) }

        for (index, guest) in guests.enumerated() {
            // Every seek made well after the last cut had a working connection and must have arrived, unless somebody
            // changed the episode at that moment: a seek in the old one is void.
            let seat = guest.party.members.first(where: \.isMe)?.seat
            for seek in guest.ops.filter({ $0.change == .position }).map(\.at) where seek > guest.lastCut + 8000 {
                let around = log.states.filter { (seek - 500...seek + 1500).contains($0.at) }
                #expect(around.contains { $0.state.change.contains(.media) || $0.at > seek && $0.state.seat == seat && $0.state.change.contains(.position) },
                        """
                        guest \(index + 1) at seat \(seat ?? 0) lost a seek: \
                        \(around.map { "\(Int($0.at - seek)) ms: \($0.state.seat) \($0.state.change.map(\.rawValue)) episode \($0.state.media.episode ?? 0)" }). \(note)
                        """)
            }
        }
        // Nothing the program did to a player may come back as somebody's operation.
        for (at, state) in log.states {
            guard let guest = guests.first(where: { $0.party.members.first(where: \.isMe)?.seat == state.seat }) else { continue }
            for change in state.change where change != .wait {
                #expect(guest.ops.contains { $0.change == change && (at - 2500...at).contains($0.at) },
                        "seat \(state.seat) did not do this: \(change). \(note)")
            }
        }
    }

    @Test func aFifthPersonIsToldWhy() async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let invite = server.invite()
        let guests = (1...5).map { Guest(invite, name: "guest \($0)", seed: UInt64($0), base: 2) }
        for guest in guests.dropLast() {
            guest.party.join()
            #expect(await eventually { guest.party.phase == .connected })
        }
        let fifth = guests[4].party
        fifth.join()
        #expect(await eventually { fifth.phase == .ended(.full) })
        try await Task.sleep(for: .seconds(1.5))
        #expect(fifth.phase == .ended(.full))
        #expect(guests[0].party.members.count == 4)

        // Somebody goes, and asking again works.
        guests[0].party.leave()
        #expect(await eventually { guests[1].party.members.count == 3 })
        fifth.join()
        #expect(await eventually { fifth.phase == .connected && fifth.members.count == 4 })
        for guest in guests { guest.party.leave() }
    }

    @Test func namesChatAndStatusReachEveryone() async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let invite = server.invite()
        let (a, b) = (Guest(invite, name: "小明", seed: 1, base: 2), Guest(invite, name: "小红\u{202e}", seed: 2, base: 2))
        a.party.join()
        #expect(await eventually { a.party.phase == .connected })
        a.party.send(chat: "有人吗")
        a.act(.open(show[0], at: 0))
        #expect(await eventually { a.party.chat.first?.isSent == true })
        b.player.library = []
        b.party.join()
        #expect(await eventually { a.party.members.map(\.name) == ["小明", "小红"] && b.party.members.map(\.name) == ["小明", "小红"] })
        b.party.muted = false
        #expect(await eventually { a.party.members.last?.muted == false && a.party.members.last?.media == .missing })
        #expect(a.party.members.last?.isMe == false && b.party.members.last?.isMe == true)

        // Typed while the connection is gone: shown at once, delivered once later.
        a.transport.cut(.oneSided)
        #expect(await eventually { a.party.phase == .reconnecting })
        a.party.send(chat: " 刚才断了 ")
        #expect(a.party.chat.map(\.isSent) == [true, false])
        a.transport.restore()
        #expect(await eventually { b.party.chat.map(\.text) == ["刚才断了"] && a.party.chat.allSatisfy(\.isSent) })
        try await Task.sleep(for: .milliseconds(300))
        #expect(b.party.chat.count == 1 && a.party.chat.count == 2)
        #expect(b.party.chat.first?.name == "小明" && b.party.chat.first?.isMine == false)
        a.party.leave()
        #expect(await eventually { b.party.members.count == 1 })
        b.party.leave()
        a.transport.hangUp()
    }

    @Test func everybodyKnowsWhereEachCopyEnds() async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let invite = server.invite()
        let a = Guest(invite, name: "a", seed: 1, base: 2), b = Guest(invite, name: "b", seed: 2, base: 2)
        b.player.duration = 1417.3
        b.party.offset = -2.5
        for guest in [a, b] {
            guest.party.join()
            #expect(await eventually { guest.party.phase == .connected })
        }
        for episode in show.prefix(2) {
            a.act(.open(episode, at: 0))
            // Nothing is left of the episode before, not even for a moment.
            #expect(a.party.members.allSatisfy { $0.end == nil })
            #expect(await eventually(within: 8) {
                b.party.state?.media == episode && [a, b].allSatisfy { $0.party.members.map(\.end) == [1420, 1419.8] }
            })
        }
        for guest in [a, b] { guest.party.leave() }
    }

    @Test func waitingAsksAfterThirtySecondsAndSleepIsMadeUpFor() async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let invite = server.invite(), clock = PushedClock()
        let (a, b) = (Guest(invite, name: "a", seed: 1, base: 2, clock: clock), Guest(invite, name: "b", seed: 2, base: 2))
        b.player.loadTime = 600_000...600_000
        for guest in [a, b] {
            guest.party.join()
            #expect(await eventually { guest.party.phase == .connected })
        }
        a.act(.open(show[0], at: 0))
        #expect(await eventually { a.party.state?.wait == [2] })
        // The player needs a moment to obey.
        #expect(await eventually(within: 1) { !a.player.isRunning })
        func wait(seconds: Double) async throws {
            clock.push(seconds * 1000)
            a.party.playerChanged()
            try await Task.sleep(for: .milliseconds(5))
        }
        try await wait(seconds: 24)
        #expect(!a.party.asksToSkip && !a.player.isRunning)
        try await wait(seconds: 8)
        #expect(a.party.asksToSkip)
        a.party.keepWaiting()
        try await wait(seconds: 24)
        #expect(!a.party.asksToSkip)
        try await wait(seconds: 8)
        #expect(a.party.asksToSkip)
        a.act(.skipWaiting)
        #expect(await eventually { b.party.state?.wait == [] && b.party.state?.skip == [2] && a.player.isRunning })
        #expect(!a.party.asksToSkip)
        #expect(a.party.phase == .connected)

        // The Mac slept: connect again and set the clock, which the pushing has put far off.
        clock.sleep(60_000)
        a.party.playerChanged()
        // The server runs on this Mac, so its time is known here.
        var off = Double.infinity
        #expect(await eventually(within: 8) {
            guard let state = a.party.state, a.player.isRunning else { return false }
            off = a.scene - state.position(at: Date().timeIntervalSince1970 * 1000)
            return abs(off) < 0.1
        }, "off by \(off), \(a.party.phase), \(a.player.watchSnapshot), \(a.player.commands.suffix(12)), \(String(describing: a.party.state))")
        for guest in [a, b] { guest.party.leave() }
    }

    @Test func theRightRoomWithTheWrongKeyShowsNothing() async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let invite = server.invite()
        let guest = Guest(invite, name: "a", seed: 1, base: 2)
        guest.party.join()
        #expect(await eventually { guest.party.phase == .connected })
        guest.act(.open(show[0], at: 0))
        guest.party.send(chat: "秘密")
        #expect(await eventually { guest.party.chat.first?.isSent == true })

        let spy = RawClient(invite)
        let last = try #require(await spy.welcome()?.last)
        #expect(WatchCipher(WatchInvite()).open(last.body) == nil)
        #expect(WatchCipher(invite).open(last.body) != nil)
        // A stranger's messages are noise to the room.
        let state = guest.party.state
        let forged = WatchCipher(WatchInvite()).seal(try #require(WatchMessage.chat(id: "x", text: "x").encoded(seat: 2)))
        await spy.send(WatchUp.send(forged, keep: true))
        try await Task.sleep(for: .milliseconds(300))
        #expect(guest.party.chat.count == 1 && guest.party.state?.media == state?.media)
        spy.close()
        guest.party.leave()
    }

    @Test func aHostileMemberCannotShakeTheRoom() async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let invite = server.invite(), cipher = WatchCipher(invite)
        let guests = (1...2).map { Guest(invite, name: "guest \($0)", seed: UInt64($0), base: 2) }
        for guest in guests {
            guest.party.join()
            #expect(await eventually { guest.party.phase == .connected })
        }
        guests[0].act(.open(show[0], at: 100))
        #expect(await eventually { guests.allSatisfy(\.player.isRunning) })

        // What breaks the rules of the server costs only the sender's connection.
        for (line, count) in [("garbage", 1), (WatchUp.send(String(repeating: "A", count: 17_000)), 1), (WatchUp.clock(1), 61)] {
            let client = RawClient(invite)
            _ = await client.welcome()
            for _ in 0..<count { await client.send(line) }
            #expect([4008, 4010].contains(await client.closeCode()))
        }

        let hostile = RawClient(invite)
        let welcome = try #require(await hostile.welcome())
        // A message of somebody else, sent again under the own seat.
        let copied = try #require(welcome.last)
        await hostile.send(WatchUp.send(copied.body, keep: true))
        // Numbers no player should ever see, under the own name.
        let media = #""media":{"title":"\#(String(repeating: "x", count: 3000))","episode":1,"bangumi":[548156,1],"duration":-1}"#
        for values in [
            #""position":1e308,"at":-1e308,"speed":1e9,"paused":false,"wait":[1,2,3,4,5,-1,1,1],"skip":[99]"#,
            #""position":-1e308,"at":1e308,"speed":-5,"paused":true,"wait":[],"skip":[]"#,
            #""position":1e999,"at":0,"speed":1,"paused":false,"wait":[],"skip":[]"#,
            #""position":5,"at":0,"speed":1e-300,"paused":false,"wait":[9007199254740993],"skip":[]"#,
        ] {
            for change in [#""media""#, #""position","speed","paused","wait","skip""#, ""] {
                let state = #"{"v":1,"k":"state","seat":\#(welcome.seat),"id":"\#(UUID().uuidString)","change":[\#(change)],\#(media),\#(values)}"#
                await hostile.send(WatchUp.send(cipher.seal(Data(state.utf8)), keep: true))
                try await Task.sleep(for: .milliseconds(60))
            }
        }
        hostile.close()
        // Coming and going as fast as possible, each time asking everyone to introduce themselves.
        for _ in 0..<60 {
            let visitor = RawClient(invite)
            _ = await visitor.welcome()
            visitor.close()
        }
        for guest in guests {
            #expect(guest.party.phase == .connected && guest.party.lostOperations == 0)
            #expect(guest.party.chat.isEmpty)
            for command in guest.player.commands {
                switch command {
                case .seek(let position): #expect((0...360_000).contains(position))
                case .speed(let speed): #expect((0.18...5.01).contains(speed))
                case .open(let media): #expect(media.title.count <= 200 && media.duration == nil || media == show[0])
                default: break
                }
            }
        }
        #expect(await eventually { guests[0].party.members.count == 2 })

        // The others take the room back with one operation each.
        guests[0].act(.open(show[1], at: 0))
        guests[0].act(.speed(1))
        guests[0].act(.play)
        #expect(await eventually(within: 8) { guests.allSatisfy { $0.player.media == show[1] && $0.player.isRunning } })
        try await Task.sleep(for: .seconds(4))
        #expect(abs(guests[0].scene - guests[1].scene) <= 0.2)
        for guest in guests { guest.party.leave() }
    }

    @Test func aRestartedServerLearnsTheRoomFromItsMembers() async throws {
        let first = try await LocalRoomServer()
        let invite = first.invite(), log = RoomLog(invite), tap: @Sendable (String) -> Void = { log.add($0) }
        let guests = [Guest(invite, name: "guest 1", seed: 1, base: 2, tap: tap), Guest(invite, name: "guest 2", seed: 2, base: 2)]
        for guest in guests {
            guest.party.join()
            #expect(await eventually { guest.party.phase == .connected })
        }
        guests[0].act(.open(show[2], at: 600))
        #expect(await eventually { guests[1].party.state != nil })
        guests[1].act(.speed(1.25))
        // Running is not enough: a player also runs between loading and its jump to the room's place, while the room waits.
        #expect(await eventually { guests.allSatisfy { $0.isSettled && $0.player.isRunning && $0.party.state?.speed == 1.25 } })
        var line = try #require(guests[0].party.state)
        let told = log.states.count
        first.stop()
        #expect(await eventually { guests.allSatisfy { $0.party.phase == .reconnecting } })
        // Nobody stops watching because of it, give or take a correction that was just under way.
        #expect(await eventually(within: 2) { guests.allSatisfy { $0.player.isRunning } })

        let second = try await LocalRoomServer(port: first.port)
        defer { second.stop() }
        #expect(await eventually(within: 12) { guests.allSatisfy { $0.party.phase == .connected } })
        let fresh = Guest(invite, name: "fresh", seed: 9, base: 2)
        #expect(await eventually { guests.allSatisfy { $0.party.members.count == 2 } })
        fresh.party.join()
        #expect(await eventually { fresh.party.state != nil })
        let states = (guests + [fresh]).compactMap { $0.party.state }
        #expect(states.count == 3)
        // The timeline goes on as if nothing had happened. It stands still only where a message says that somebody waits.
        for state in log.states.dropFirst(told).map(\.state) + states {
            #expect(state.media == show[2] && state.speed == 1.25 && !state.paused)
            // A member may still be one message behind the log, and no state says where the room was before its own time.
            let at = max(state.at, line.at)
            #expect(abs(state.position(at: at) - line.position(at: at)) < 0.5, "\(state) after \(line)")
            line = state
        }
        for guest in guests + [fresh] { guest.party.leave() }
    }

    /// Connections that stand halfway, on the system's sockets, until the network is good again.
    @Test(arguments: [Relay.Mode.deaf, .mute]) func aConnectionStuckHalfwayComesBackByItself(_ mode: Relay.Mode) async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let relay = try await Relay(to: server)
        defer { relay.stop() }
        let invite = server.invite(), sockets = CountedTransport(), clock = PushedClock()
        let a = Guest(invite, name: "a", seed: 1, base: 2)
        let b = Guest(relay.invite(invite), name: "b", seed: 2, clock: clock, through: sockets)
        a.party.join()
        #expect(await eventually { a.party.phase == .connected })
        a.act(.open(show[0], at: 100))
        #expect(await eventually { a.player.isRunning })
        func isBack() -> Bool {
            b.party.phase == .connected && a.player.isRunning && b.player.isRunning && b.player.media == show[0] && abs(a.scene - b.scene) <= 0.2
        }
        func getStuck() async {
            relay.mode = mode
            relay.cut()
            let before = relay.count
            #expect(await eventually { relay.count > before })
            #expect(b.party.phase == .reconnecting)
        }

        // On the very first try.
        relay.mode = mode
        b.party.join()
        #expect(await eventually { relay.count == 1 })
        try await Task.sleep(for: .seconds(1))
        #expect(b.party.phase == .connecting)
        relay.mode = .pass
        #expect(await eventually(within: 25) { isBack() })

        // While coming back, with something to catch up on.
        await getStuck()
        a.act(.seek(500))
        relay.mode = .pass
        #expect(await eventually(within: 25) { isBack() && a.scene > 499 })

        // Waking up does not wait for the stuck one.
        await getStuck()
        relay.mode = .pass
        clock.sleep(60_000)
        b.party.playerChanged()
        #expect(await eventually(within: 3) { b.party.phase == .connected })
        #expect(await eventually(within: 12) { isBack() })

        // Leaving while stuck leaves nothing behind.
        await getStuck()
        b.party.leave()
        #expect(b.party.phase == .idle)
        #expect(await eventually(within: 2) { sockets.alive == 0 })
        let count = relay.count
        try await Task.sleep(for: .seconds(2))
        #expect(relay.count == count)
        a.party.leave()
    }

    /// The server takes a request that was held up on the way for a newer connection of the same member.
    @Test func aLateRequestOfAnEarlierTryDoesNotEndTheRoom() async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let relay = try await Relay(to: server)
        defer { relay.stop() }
        let invite = server.invite()
        let a = Guest(invite, name: "a", seed: 1, base: 2)
        let b = Guest(relay.invite(invite), name: "b", seed: 2, through: WatchURLTransport())
        a.party.join()
        #expect(await eventually { a.party.phase == .connected })
        a.act(.open(show[0], at: 100))

        relay.mode = .late
        b.party.join()
        #expect(await eventually { relay.count == 1 })
        try await Task.sleep(for: .milliseconds(200))
        b.party.leave()
        relay.mode = .pass
        b.party.join()
        #expect(await eventually(within: 0.7) { b.party.phase == .connected })
        #expect(await eventually(within: 2) { b.party.phase == .reconnecting })
        #expect(await eventually(within: 3) { b.party.phase == .connected })
        #expect(await eventually(within: 12) { a.player.isRunning && b.player.isRunning && abs(a.scene - b.scene) <= 0.2 })
        #expect(b.party.phase == .connected && a.party.members.count == 2)
        for guest in [a, b] { guest.party.leave() }
    }

    @Test func aMemberWithoutAPlayerHoldsNobodyUp() async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let invite = server.invite()
        let a = Guest(invite, name: "a", seed: 1, base: 2)
        // Nobody keeps this player.
        let b = WatchParty(invite: invite, name: "b", player: FakePlayer(seed: 9))
        a.party.join()
        b.join()
        #expect(await eventually { a.party.members.count == 2 && b.phase == .connected })
        a.act(.open(show[0], at: 0))
        #expect(await eventually { a.player.isRunning })
        // To `a` this member looks the same before it has heard of the episode.
        #expect(await eventually { b.state?.media == show[0] })
        #expect(!b.missing && a.party.members.first { !$0.isMe }?.media == .other)
        b.act(.pause)
        #expect(await eventually { a.party.state?.paused == true && !a.player.isRunning })
        a.party.leave()
        b.leave()
    }

    /// For someone who closed the player, and for someone the app had found no copy for and who then picked a file.
    @Test(arguments: [false, true]) func openingTheRoomsEpisodeIsTheWayBackIn(hadNoCopy: Bool) async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let invite = server.invite()
        let a = Guest(invite, name: "a", seed: 1, base: 2), b = Guest(invite, name: "b", seed: 2, base: 2)
        for guest in [a, b] {
            guest.party.join()
            #expect(await eventually { guest.party.phase == .connected })
        }
        func areTogether() -> Bool {
            [a, b].allSatisfy { $0.isSettled && $0.player.isRunning && $0.player.media == show[0] } && abs(a.scene - b.scene) <= 0.2
        }
        func seenByA() -> WatchEngine.MediaStatus? { a.party.members.first { !$0.isMe }?.media }

        if hadNoCopy { b.player.library = [] }
        a.act(.open(show[0], at: 100))
        if hadNoCopy {
            #expect(await eventually { b.party.missing && seenByA() == .missing })
            b.player.library = show
        } else {
            #expect(await eventually(within: 8) { areTogether() })
            b.player.close()
            #expect(await eventually { seenByA() == .other })
        }
        // The room goes on without them, and does not open anything for them by itself.
        #expect(await eventually(within: 8) { a.isSettled && a.player.isRunning && a.scene > 101 })
        #expect(b.player.media == nil)

        // The place asked for is not the room's: that must not move the room.
        let there = a.scene
        b.act(.open(show[0], at: 0))
        #expect(await eventually(within: 8) { areTogether() })
        #expect(a.scene > there - 0.5 && !b.party.missing)
        #expect(await eventually { seenByA() == .same })
        for guest in [a, b] { guest.party.leave() }
    }

    @Test func whatNobodyCanReadDoesNotHideTheRoom() async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let invite = server.invite()
        let a = Guest(invite, name: "a", seed: 1, base: 2)
        a.party.join()
        #expect(await eventually { a.party.phase == .connected })
        a.act(.open(show[0], at: 0))
        #expect(await eventually { a.player.isRunning })

        // The room number is enough for this; the key is not needed.
        let stranger = RawClient(invite)
        _ = await stranger.welcome()
        await stranger.send(WatchUp.send("AAAA", keep: true))
        #expect(await stranger.hears("AAAA"))
        stranger.close()
        let b = Guest(invite, name: "b", seed: 2, base: 2)
        b.party.join()
        #expect(await eventually(within: 3) { b.party.state?.media == show[0] })
        for guest in [a, b] { guest.party.leave() }
    }
}

/// A client that keeps to no rules.
private final class RawClient: Sendable {
    private let socket: any WatchSocket

    init(_ invite: WatchInvite) { socket = WatchURLTransport().open(invite.socketURL(member: randomToken())) }

    /// True when the server passed this on, so that it is the message it keeps now.
    func hears(_ body: String) async -> Bool {
        while let text = try? await socket.receive() {
            if case .message(let envelope) = WatchDown(text), envelope.body == body { return true }
        }
        return false
    }

    func welcome() async -> (seat: Int, last: WatchEnvelope?)? {
        while let text = try? await socket.receive() {
            if case .welcome(let seat, _, _, let last) = WatchDown(text) { return (seat, last) }
        }
        return nil
    }

    func send(_ text: String) async { try? await socket.send(text) }
    func close() { socket.close() }

    func closeCode() async -> Int? {
        while true {
            do { _ = try await socket.receive() } catch { return (error as? WatchSocketClosed)?.code }
        }
    }
}
