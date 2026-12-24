import Foundation
import Testing
@testable import ArohaCore

/// Thousands of random evenings in virtual time: wrong clocks, slow, broken and wilful players, stalls, lost connections
/// and people operating at the same moment. `WATCH_SEEDS=20000` runs more, `WATCH_SEED=17` replays one with a trace.
@Suite struct WatchSimulationTests {
    @Test func roomsAlwaysComeTogether() {
        let environment = ProcessInfo.processInfo.environment
        if let seed = environment["WATCH_SEED"].flatMap(UInt64.init) {
            let world = World(seed: seed, trace: true)
            world.run()
            #expect(world.problems.isEmpty, "\(world.problems.joined(separator: "\n"))")
            return
        }
        let count = environment["WATCH_SEEDS"].flatMap(Int.init) ?? 200
        let results = Results()
        DispatchQueue.concurrentPerform(iterations: count) { index in
            let world = World(seed: UInt64(index + 1), trace: false)
            world.run()
            results.add(world)
        }
        print("simulation: \(results.summary)")
        let failed = results.failures.count
        #expect(failed == 0, "\(failed) of \(count) failed:\n\(results.kinds)")
        // The checks mean nothing if the interesting cases never came up.
        #expect(results.operations > count * 5 && results.conflicts > count / 4 && results.unheard > count / 40)
        // Small jumps the whole room makes together are known and harmless, as long as they are this rare.
        #expect(results.jumps <= max(1, count / 1000), "\(results.jumps) rooms jumped")
        // Two ways to lose a change without a word are known. Every other one is a problem of its own. The default rooms
        // are always the same and have none.
        #expect(results.losses.count <= (count <= 200 ? 0 : max(1, count / 5000)), "\(results.losses.count) rooms lost a change")
        #expect(results.uninformed <= max(1, count / 5000), "\(results.uninformed) rooms went on from what a newcomer knew")
        #expect(results.stuckAtTheEnd <= max(1, results.playedThrough / 1000), "\(results.stuckAtTheEnd) files stopped just before their end")
    }
}

private final class Results: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var failures: [UInt64: String] = [:]
    private(set) var operations = 0, conflicts = 0, unheard = 0, messages = 0, whims = 0
    private var excuses: [String: Int] = [:]
    private(set) var jumps = 0
    private(set) var losses: [UInt64] = []
    var uninformed: Int { excuses[World.uninformed] ?? 0 }
    var stuckAtTheEnd: Int { excuses[World.stuckAtTheEnd] ?? 0 }
    var playedThrough: Int { excuses[World.playedThrough] ?? 0 }
    private var settle: [Double] = []

    func add(_ world: World) {
        lock.withLock {
            if let first = world.problems.first { failures[world.seed] = first }
            operations += world.operations
            conflicts += world.conflicts
            unheard += world.unheard
            messages += world.messages
            whims += world.whims
            excuses.merge(world.excuses, uniquingKeysWith: +)
            if world.excuses.keys.contains(where: { $0.hasPrefix(World.jump) }) { jumps += 1 }
            if world.excuses[World.loss] != nil { losses.append(world.seed) }
            settle.append(world.settledAfter)
        }
    }

    /// Failures by kind, with a few seeds to replay.
    var kinds: String {
        Dictionary(grouping: failures) { failure in
            let text = failure.value.split(separator: ": ", maxSplits: 1).last ?? ""
            return String(text.filter { !$0.isNumber }.prefix(45))
        }
        .sorted { $0.value.count > $1.value.count }
        .map { kind, all in
            let first = all.sorted { $0.key < $1.key }
            return "\(all.count) x [\(kind)] seeds \(first.prefix(6).map { String($0.key) }.joined(separator: " ")); e.g. \(first[0].value.prefix(400))"
        }
        .joined(separator: "\n")
    }

    var summary: String {
        let sorted = settle.sorted()
        let p = { (q: Double) in Int(sorted[min(sorted.count - 1, Int(Double(sorted.count) * q))]) }
        return "\(sorted.count) rooms, \(operations) operations, \(whims) times a player did something by itself, "
            + "\(messages) messages, \(conflicts) conflicts, \(unheard) lost with a connection; "
            + "in line after ms: median \(p(0.5)), 99% \(p(0.99)), worst \(Int(sorted.last ?? 0)). Not held against the rules:"
            + excuses.sorted { $0.key < $1.key }.map { "\n  \($0.value) x \($0.key)" }.joined()
            + (losses.isEmpty ? "" : "\n  rooms that lost a change: seeds \(losses.sorted().map { String($0) }.joined(separator: " "))")
    }
}

private struct Dice {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func in_(_ low: Double, _ high: Double) -> Double { low + unit() * (high - low) }
    mutating func chance(_ p: Double) -> Bool { unit() < p }
    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    mutating func wait(mean: Double) -> Double { -log(1 - unit()) * mean }
}

/// One thing a person did, as the test knows it.
private struct Operation {
    enum Kind { case media(WatchMedia, paused: Bool, position: Double), position(Double, of: WatchMedia), paused(Bool), speed(Double), skip }
    var kind: Kind
    var time: Double
    /// The server time as this person's device knew it then.
    var at: Double?
    var id = 0
    /// Done while the server's time was unknown: it only concerns the own player.
    var alone = false
    /// Opened while the server's time was unknown: goes in later, from wherever the player is by then.
    var unplaced = false
    /// A seek waiting to be sent when the room went to another episode: may be sent if the room comes back at once.
    var void = false

    var change: WatchRoomState.Change {
        switch kind {
        case .media: .media
        case .position: .position
        case .paused: .paused
        case .speed: .speed
        case .skip: .skip
        }
    }

    /// Only a seek belongs to one episode.
    func isAbout(_ media: WatchMedia) -> Bool {
        if case .position(_, let of) = kind { of == media } else { true }
    }
}

private final class Player {
    let rate: Double, startLag: Double, seekBase: Double, slow: Bool, showsTarget: Bool, seekIsBuffering: Bool
    /// How much longer than the room's this copy is, and whether its player ignores every seek.
    let shift: Double, deaf: Bool
    var media: WatchMedia?
    var duration = 1420.0
    var loaded = false
    var paused = true
    var speed = 1.0
    var position = 0.0
    var seeking: Double?
    var movesAfter = 0.0, stalledUntil = 0.0, updated = 0.0, applied = 0.0
    var seekToken = 0, openToken = 0, loadToken = 0
    var loadedAt = -10_000.0
    /// How many times a file has played out.
    var ends = 0
    /// A seek that took too long to be made up for by the next one, which has to wait 2 s.
    var troubledUntil = 0.0

    init(_ dice: inout Dice) {
        rate = 1 + dice.in_(-1e-4, 1e-4)
        startLag = dice.in_(20, 150)
        slow = dice.chance(0.06)
        seekBase = dice.in_(50, 900)
        showsTarget = dice.chance(0.6)
        seekIsBuffering = dice.chance(0.5)
        shift = dice.chance(0.15) ? dice.in_(-900, -100) : dice.in_(-2, 2)
        deaf = dice.chance(0.03)
    }

    func advance(to now: Double) {
        let from = max(updated, movesAfter, stalledUntil)
        if loaded, !paused, seeking == nil, now > from {
            position += (now - from) / 1000 * speed * rate
            if position >= duration {
                position = duration
                ends += 1
                paused = true
            }
        }
        updated = now
    }

    func snapshot(at now: Double) -> WatchSnapshot {
        let shown = showsTarget ? seeking ?? position : position
        return WatchSnapshot(media: media, position: (shown * 24).rounded(.down) / 24, duration: loaded ? duration : nil, paused: paused,
                             speed: speed, ready: loaded && now >= stalledUntil && !(seekIsBuffering && seeking != nil),
                             seeking: seeking != nil)
    }
}

private final class Person {
    let token: Int
    var engine: WatchEngine
    let player: Player
    let clockOffset: Double, clockRate: Double, latency: Double
    var clockError: Double?
    var catalog: Set<String> = []
    /// The connection this person believes in, and whether messages still under way on a dead one arrive.
    var link: Int?
    var up = 0.0, down = 0.0
    var everConnected = false, out = false, busy = false
    var ticks = 0
    var unsent: [Operation] = []
    var sent: [String: [Operation]] = [:]
    var awakeAt = 0.0, askedToOpenAt = -10_000.0
    /// Whether the file being opened is the one the engine asked for, and when it last asked without getting an answer,
    /// because this person's player opened something else meanwhile. It asks again after 10 s.
    var isAsked = false, unansweredAt = -20_000.0
    /// The file the app is looking for or loading.
    var opening: WatchMedia?
    /// When the room was last past the end of this copy.
    var pastAt = -10_000.0
    /// The copy, loaded that many times, whose player paused itself in its last second.
    var stoppedItself: Int?
    /// The last message this person has received.
    var heard: String?
    /// Came in while the server had nothing readable, so nobody could tell this person how things stand.
    var isBlank = false
    /// The episode this person follows, and since when.
    var follows: (media: WatchMedia, since: Double)?
    /// When the last state messages were sent.
    var published: [Double] = []
    /// Came in and has not yet sent anything that shows full knowledge; and since when.
    var isNew = true, cameAt = 0.0, linkedAt = 0.0
    /// The room is about to take this copy, loaded that many times, through its end; `left` seconds before it at `at`.
    var passing: (load: Int, ends: Int, left: Double, at: Double)?
    /// The copy, loaded that many times, has played out and the room is past its end.
    var playedOut: Int?

    init(token: Int, dice: inout Dice) {
        self.token = token
        let ids = Counter()
        engine = WatchEngine { "p\(token)-\(ids.next())" }
        player = Player(&dice)
        clockOffset = dice.in_(-1e7, 1e7)
        clockRate = 1 + dice.in_(-1e-4, 1e-4)
        latency = dice.in_(8, 110)
        if dice.chance(0.3) { engine.offset = (dice.in_(-5, 5) * 10).rounded() / 10 }
    }

    func has(_ media: WatchMedia) -> Bool { catalog.contains(media.title + "\(media.episode ?? 0)") }
}

private final class Counter: @unchecked Sendable {
    private var value = 0
    func next() -> Int { value += 1; return value }
}

private struct Queue {
    private var heap: [(time: Double, order: Int, run: () -> Void)] = []
    private var order = 0

    mutating func push(_ time: Double, _ run: @escaping () -> Void) {
        order += 1
        heap.append((time, order, run))
        var i = heap.count - 1
        while i > 0, before(i, (i - 1) / 2) {
            heap.swapAt(i, (i - 1) / 2)
            i = (i - 1) / 2
        }
    }

    mutating func pop(until limit: Double) -> (time: Double, run: () -> Void)? {
        guard let first = heap.first, first.time <= limit else { return nil }
        heap.swapAt(0, heap.count - 1)
        heap.removeLast()
        var i = 0
        while true {
            var least = i
            for child in [2 * i + 1, 2 * i + 2] where child < heap.count && before(child, least) { least = child }
            if least == i { break }
            heap.swapAt(i, least)
            i = least
        }
        return (first.time, first.run)
    }

    private func before(_ a: Int, _ b: Int) -> Bool {
        heap[a].time != heap[b].time ? heap[a].time < heap[b].time : heap[a].order < heap[b].order
    }
}

private final class World {
    static let epoch = 1_798_118_400_000.0
    static let jump = "JUMP of more than 0.3 s by the whole room: "
    static let loss = "LOSS of a change: only people who came in during the conflict were left, and took over the server's copy after 3 s"
    static let playedThrough = "(copies the room played through to the end)"
    static let stuckAtTheEnd = "file stopped by the room within 0.05 s of its end: does not end"
    static let uninformed = "LOSS of a change: everybody who had received it left before the one who came to an unreadable copy could hear of it"

    let seed: UInt64
    private let traces: Bool
    private var dice: Dice
    /// For what was added later, so that the older rooms stay as they were.
    private var extra: Dice
    private var queue = Queue()
    private var now = 0.0
    private var people: [Person] = []
    private var calm = false
    private let hostile: Bool
    private let json: Bool
    private var nextToken = 0

    // The server.
    private struct Seat { var token: Int; var link: Int?; var left: Double? }
    private var seats: [Int: Seat] = [:]
    private var last: (state: WatchRoomState, now: Double)?
    private var closing: [Int: Double] = [:]
    private var links = 0
    private var truth = Truth()
    private var arrived: Set<String> = []
    private var witnesses: Set<Int>?
    private var conflictAt = -1.0
    /// When the last operation arrived, and when the server last listed someone whose connection was dead.
    private var changedAt = -1.0, deadAt = -1.0
    private var log: [(id: String, seat: Int)] = []
    /// When the server's copy arrived, and whether its sender had not yet heard of someone else's message before it.
    private var copy = (at: 0.0, crossed: false)
    /// When there was last a reason to wait, or no waiting.
    private var excusedAt = 0.0
    /// What the checks let pass, and how often: printed, so that it cannot grow unnoticed.
    private(set) var excuses: [String: Int] = [:]

    private(set) var problems: [String] = []
    private(set) var operations = 0, conflicts = 0, unheard = 0, messages = 0, whims = 0
    private(set) var settledAfter = 0.0

    private let episodes = (1...5).map {
        WatchMedia(title: "Show", episode: $0, bangumi: .init(subject: 548_156, episode: $0), duration: 1420)
    }

    init(seed: UInt64, trace: Bool) {
        self.seed = seed
        traces = trace
        dice = Dice(state: seed &* 0x2545_F491_4F6C_DD1D)
        extra = Dice(state: seed &* 0x9E37_79B9_7F4A_7C15 ^ 0xA5A5)
        hostile = dice.chance(0.12)
        json = seed % 20 == 0
    }

    private func trace(_ text: @autoclosure () -> String) {
        if traces { print(String(format: "%9.1f ", now) + text()) }
    }

    private func problem(_ text: String) {
        trace("PROBLEM \(text)")
        problems.append(String(format: "at %.0f: ", now) + text)
    }

    private func excuse(_ what: String, _ count: Int = 1) { if count > 0 { excuses[what, default: 0] += count } }

    private func after(_ delay: Double, _ run: @escaping () -> Void) { queue.push(now + delay, run) }

    private func advance(to time: Double) {
        while let event = queue.pop(until: time) {
            now = event.time
            event.run()
        }
        now = time
    }

    // MARK: Script

    func run() {
        let count = 2 + dice.below(3)
        for index in 0..<count {
            let person = newPerson()
            if index == 0 {
                let player = person.player
                person.catalog.insert(episodes[0].title + "1")
                player.media = episodes[0]
                player.loaded = true
                player.paused = dice.chance(0.3)
                player.position = dice.in_(0, 900)
                if dice.chance(0.5) { share(person) } else { after(500) { [self] in share(person) } }
                connect(person)
            } else {
                after(dice.in_(0, 5000)) { [self] in connect(person) }
            }
            tick(person)
        }
        watch()
        if hostile { startHostile() }
        scheduleOperation()
        for person in people { scheduleStall(person); scheduleOutage(person); scheduleSleep(person); scheduleWhim(person) }
        if dice.chance(0.4) { after(dice.in_(5000, 30_000)) { [self] in visitor() } }
        if dice.chance(0.2) { after(dice.in_(5000, 30_000)) { [self] in garble() } }
        advance(to: dice.in_(15_000, 45_000))
        if hostile { recoverFromHostile() }
        calm = true
        trace("CALM")
        if !hostile, dice.chance(0.1), let person = present.first(where: { $0.link != nil && $0.clockError != nil && $0.engine.state != nil }) {
            act(.seek(person.player.duration - dice.unit()), person)
            act(.play, person)
        }
        settle()
    }

    private func newPerson() -> Person {
        nextToken += 1
        let person = Person(token: nextToken, dice: &dice)
        for episode in episodes where dice.chance(0.9) { person.catalog.insert("Show\(episode.episode!)") }
        people.append(person)
        return person
    }

    private func visitor() {
        guard !calm, people.count < 7 else { return }
        let person = newPerson()
        trace("p\(person.token) comes")
        connect(person)
        tick(person)
        scheduleStall(person)
        scheduleOutage(person)
        scheduleWhim(person)
    }

    private func share(_ person: Person) {
        guard person.engine.state == nil else { return }
        let player = person.player
        player.advance(to: now)
        act(.open(player.media!, at: player.position), person)
    }

    // MARK: Checks

    private func settle() {
        let start = now
        var unsettled = now, disturbed = now, bad = now, sends = messages, lastSend = now, why = ""
        while now < unsettled + 25_000 {
            advance(to: now + 100)
            if messages != sends {
                sends = messages
                lastSend = now
            }
            if notReady(seeks: false) != nil { disturbed = now }
            if let reason = notReady(seeks: true) {
                unsettled = now
                why = reason
            }
            if let spread = spread(), spread.width > 0.2 {
                bad = now
                if now > unsettled + 5000 {
                    return problem("5 s after everyone was ready still \(String(format: "%.3f", spread.width)) s apart: \(spread.text)")
                }
            }
            if now > start + 150_000 { return problem("never comes to rest: \(why)") }
        }
        settledAfter = max(0, bad - disturbed)
        if lastSend > unsettled + 5000 { problem("a state message without cause, \(Int(lastSend - unsettled)) ms after the last one was ready") }
        if let last { learnt(from: last.state, copy) }
        checkStates()
        if hostile { excuse("room with a hostile member: operations not followed up") } else { checkOperations() }
        for person in people where person.out {
            let unsent = person.unsent.count { !$0.void }, sent = person.sent.filter { !arrived.contains($0.key) }.values.joined().count
            excuse("operation lost with someone who never came back", unsent + sent)
        }
    }

    private var present: [Person] { people.filter { !$0.out && $0.everConnected } }

    private func notReady(seeks: Bool) -> String? {
        for person in people where !person.out {
            let name = "p\(person.token)"
            guard person.link != nil else { return "\(name) is offline" }
            if person.busy { return "\(name) looks for its copy" }
            if !person.sent.isEmpty || person.unsent.contains(where: { !$0.void }) {
                return "\(name) has something to send: \(person.unsent) \(person.sent)"
            }
            if person.player.applied > now + 60 { return "\(name) is slow to obey" }
            if person.engine.state?.wait.isEmpty == false { return "\(name) sees wait \(person.engine.state!.wait)" }
            if person.engine.mediaStatus == .same, !person.player.loaded { return "\(name) loads" }
            if person.player.stalledUntil > now { return "\(name) buffers" }
            if person.player.troubledUntil > now { return "\(name) sought too slowly" }
            if seeks, person.player.seeking != nil { return "\(name) seeks" }
        }
        return nil
    }

    private func spread() -> (width: Double, text: String)? {
        let time = now + Self.epoch
        var places: [(Double, Person)] = []
        for person in present {
            let player = person.player
            player.advance(to: now)
            guard !player.deaf, let state = person.engine.state, player.loaded, player.media == state.media,
                  state.place(at: time) + person.engine.offset < player.duration - 2,
                  // With a negative offset a copy starts later than the room.
                  state.place(at: time) + person.engine.offset > (person.engine.offset < 0 ? 10 : 0) else { continue }
            places.append((player.position - person.engine.offset, person))
        }
        guard let low = places.map(\.0).min(), let high = places.map(\.0).max() else { return nil }
        return (high - low, places.map { place, person in
            String(format: "p%d %.3f (room %.3f, x%.3f%@%@)", person.token, place, person.engine.state!.place(at: time), person.player.speed,
                   person.player.paused ? " paused" : "", person.player.seeking == nil ? "" : " seeking")
        }.joined(separator: ", "))
    }

    private func checkStates() {
        guard let last else {
            if present.contains(where: { $0.engine.state != nil }) { problem("the server was left without the state") }
            return
        }
        let time = now + Self.epoch
        for person in present {
            guard let state = person.engine.state else { problem("p\(person.token) has no state"); continue }
            if state.media != last.state.media || state.paused != last.state.paused || state.speed != last.state.speed
                || state.wait != last.state.wait || state.skip != last.state.skip
                || abs(state.place(at: time) - last.state.place(at: time)) > 0.02 {
                problem("p\(person.token) differs from the server's copy: \(state) / \(last.state)")
            }
            let player = person.player, place = state.place(at: time) + person.engine.offset, status = person.engine.mediaStatus
            excuse("(people there at the end)")
            if (status == .missing) == person.has(state.media) {
                problem("p\(person.token) has \(status == .missing ? "a" : "no") copy of ep\(state.media.episode ?? 0) but counts as \(status)")
            }
            if status == .other, player.media != nil { problem("p\(person.token) counts as closed but shows ep\(player.media?.episode ?? 0)") }
            guard status == .same else {
                excuse("person without a copy or with a closed player: not compared")
                continue
            }
            if player.deaf { excuse("person whose player ignores seeks: not compared") } else if place >= player.duration - 2 {
                excuse("person at the end of the copy: only has to stand there")
            } else if person.engine.offset < 0, place <= 10 {
                excuse("person whose copy begins later than the room's: not compared")
            } else if !hostile, let expected = truth.position(at: time) {
                player.advance(to: now)
                let here = player.position - person.engine.offset
                if abs(here - expected) > 0.3 { problem("p\(person.token) plays \(here), but the room should be at \(expected)") }
            }
            if player.media != state.media { problem("p\(person.token) is left with ep\(player.media?.episode ?? 0)") }
            if !player.deaf, place > player.duration + 1, player.position < player.duration - 1.1 {
                problem("p\(person.token) is at \(player.position), not at the end of its shorter copy")
            }
        }
        for seat in last.state.wait + last.state.skip where seats[seat]?.link == nil { problem("seat \(seat) is gone but still listed") }
    }

    /// What people did, folded by the written rules in the order the server saw it, with a timeline of its own. A field
    /// is nil while nobody can know it any more.
    private struct Truth {
        var media: WatchMedia?, paused: Bool?, speed: Double?, wait: Set<Int>?
        /// Where the room was at a server time.
        var place: (position: Double, at: Double)?
        /// The id of the last message.
        var last: String?
        /// Where the room went by the last message, if not where the rules say, and by how much.
        var moved: (why: String, by: Double)?

        func position(at time: Double) -> Double? {
            guard let place, let paused, let wait else { return nil }
            guard !paused, wait.isEmpty, time > place.at else { return place.position }
            return speed.map { place.position + (time - place.at) / 1000 * $0 }
        }

        private mutating func run(to time: Double) {
            place = position(at: time).map { ($0, max(place?.at ?? time, time)) }
        }

        /// Takes in a message and what its sender had done. Returns what is wrong with the place it names. `held` is when
        /// the sender's message before this one went out, if this one may have had to wait for that. `isNew`: the sender
        /// came in while there was a conflict, and this is the first message that shows full knowledge.
        mutating func take(_ state: WatchRoomState, _ done: [Operation], held: Double?, isNew: Bool, now: Double) -> String? {
            // Whoever names the last message as its base knew everything, and the others take over all of it.
            let whole = last == nil || state.base == last, time = whole ? state.at : min(state.at, now)
            let waited = wait?.isEmpty == false, earliest = held.flatMap { position(at: $0) }
            last = state.id
            moved = nil
            var goal: (position: Double, operation: Operation)?, opened = false
            for operation in done {
                // Then it counts from the moment it was done, else with the message.
                run(to: whole ? min(operation.at ?? time, time) : time)
                switch operation.kind {
                case .media(let new, let isPaused, let position):
                    media = new
                    paused = isPaused
                    opened = true
                    goal = (position, operation)
                // One about an episode the room has left meanwhile is void, whichever the room is at now.
                case .position(let position, let of): if of == media, of == state.media { goal = (position, operation) }
                case .paused(let value): paused = value
                case .speed(let value): speed = value
                case .skip: break
                }
            }
            run(to: time)
            if whole || opened {
                wait = Set(state.wait)
            } else {
                if state.change.contains(.wait) {
                    wait?.remove(state.seat)
                    if state.wait.contains(state.seat) { wait?.insert(state.seat) }
                }
                if state.change.contains(.skip) { wait?.subtract(state.skip) }
            }
            var wrong: String?
            if let goal {
                // An episode may have waited to be sent while the room ran on, at double speed at most; a seek for
                // 250 ms, and in a running room it starts later than that.
                let late = (now - World.epoch - goal.operation.time) / 1000
                let isFresh = !opened && goal.operation.at.map { state.at - $0 <= 1300 } == true
                if !goal.operation.unplaced, state.position < goal.position - 0.1
                    || state.position > goal.position + (isFresh ? 0.25 : late) * 2 + 0.1 {
                    wrong = "\(state.id) goes to \(state.position), not \(goal.position)"
                }
                place = (state.position, state.at)
            }
            if whole {
                media = media ?? state.media
                paused = paused ?? state.paused
                speed = speed ?? state.speed
                place = place ?? (state.position, state.at)
                if goal == nil, state.change.contains(.wait), let earliest, let latest = place?.position {
                    // Held back for up to 500 ms. The room stopped when the sender noticed the reason, and started
                    // 300 ms after the sender was ready: only the message says when that was.
                    let ahead = waited && state.wait.isEmpty ? 0.2 * state.speed : 0
                    place?.position = min(max(state.position, min(earliest, latest)), latest + ahead)
                }
                // Two known small jumps, which everybody makes together. Who came in during a conflict puts the messages
                // together in another order, and a pause and play sent as one message may count as no change.
                let toggled = done.count { $0.change == .paused } > 1
                if goal == nil, isNew || toggled, let at = place?.at, let expected = position(at: max(at, state.at)) {
                    let off = abs(state.place(at: max(at, state.at)) - expected)
                    if off > 0.02, off < 1.2 {
                        place = (state.position, state.at)
                        moved = (isNew ? "someone came in during a conflict" : "pause and play in one message", off)
                    }
                }
            } else if waited, !opened, wait?.isEmpty == true, let at = place?.at {
                place?.at = max(at, now + 300)
            }
            return wrong
        }

        /// What a state lacks.
        func vanished(from state: WatchRoomState, now: Double, within seconds: Double = 0.3) -> String? {
            if let media, state.media != media { return "an episode change vanished: \(state.media.episode ?? 0), not \(media.episode ?? 0)" }
            if let paused, state.paused != paused { return "a pause or play vanished: paused is \(state.paused)" }
            if let speed, state.speed != speed { return "a speed change vanished: \(state.speed), not \(speed)" }
            if let wait, Set(state.wait) != wait { return "the room waits for \(state.wait), not \(wait.sorted())" }
            let time = now + World.epoch
            if let place = position(at: time), abs(state.place(at: time) - place) > seconds {
                return "the whole room is wrong: at \(state.place(at: time)), not \(place)"
            }
            return nil
        }
    }

    private func checkOperations() {
        if let last, let lost = truth.vanished(from: last.state, now: now) { problem(lost) }
        if truth.position(at: now + Self.epoch) == nil { excuse("room whose place nobody can know: not compared") }
        for person in present where person.unsent.contains(where: { !$0.void }) || !person.sent.isEmpty {
            problem("p\(person.token) never sent an operation: \(person.unsent) \(person.sent)")
        }
    }

    private func forget() {
        excuse(people.contains { $0.link != nil && isUninformed($0) } ? Self.uninformed
            : "time that nobody who saw a conflict stayed: what was done before is unknown")
        witnesses = nil
        let last = truth.last
        truth = Truth()
        truth.last = last
    }

    /// Came while the server had nothing readable, and after the last change, so nobody ever told this person of it.
    private func isUninformed(_ person: Person) -> Bool { person.isNew && person.isBlank && changedAt < person.linkedAt }

    /// All who are there came in during a conflict, the server still lists someone whose connection is dead and who might
    /// know better, and then nobody sends anything for 3 s: they take over the server's copy as it is. Returns whether that
    /// explains why a state is not as it should be; then things go on from there. It explains two things only.
    /// The place alone may be off a little, because a sender who was held back counted from the moment of pressing or of
    /// being ready, not from the message. And a change is lost when two of them made one without knowing of each other.
    @discardableResult
    private func learnt(from state: WatchRoomState, _ copy: (at: Double, crossed: Bool)) -> Bool {
        let there = people.filter { $0.link != nil && $0.everConnected }
        guard !hostile, witnesses != nil, now - copy.at > 2900, deadAt > copy.at + 2600, !there.isEmpty, there.allSatisfy(\.isNew),
              let lost = truth.vanished(from: state, now: now) else { return false }
        if truth.vanished(from: state, now: now, within: 1.2) == nil {
            trace("JUMP \(lost)")
            excuse(Self.jump + "only people who came in during a conflict were left, and took over the server's copy")
        } else if copy.crossed, there.count > 1 {
            trace("LOSS \(lost)")
            excuse(Self.loss)
        } else {
            return false
        }
        truth = Truth(media: state.media, paused: state.paused, speed: state.speed, wait: Set(state.wait), place: (state.position, state.at),
                      last: state.id)
        witnesses = nil
        return true
    }

    /// Notes who was there when the server's copy began to lack something.
    private func saw() {
        let links = Set(people.filter { !isUninformed($0) }.compactMap(\.link))
        if links.isEmpty { forget() } else { witnesses = witnesses ?? links }
    }

    // MARK: Server

    private func connect(_ person: Person) {
        guard !person.out, person.link == nil else { return }
        links += 1
        let link = links
        after(delay(person)) { [self] in accept(person, link) }
    }

    private func accept(_ person: Person, _ link: Int) {
        for (number, seat) in seats { if let left = seat.left, now - left > 60_000 { seats[number] = nil } }
        var number = seats.first { $0.value.token == person.token }?.key
        number = number ?? (1...4).first { seats[$0] == nil }
        number = number ?? seats.filter { $0.value.left != nil }.min { $0.value.left! < $1.value.left! }?.key
        guard let number else {
            trace("p\(person.token) finds the room full")
            person.out = true
            return
        }
        seats[number] = Seat(token: person.token, link: link, left: nil)
        person.link = link
        (person.isNew, person.cameAt, person.linkedAt) = (true, witnesses == nil ? now : 0, now)
        person.isBlank = last == nil && truth.last != nil
        person.up = 0
        person.down = 0
        trace("p\(person.token) takes seat \(number)")
        let members = seats.filter { $0.value.link != nil }.map(\.key), last = last
        deliver(link) { [self] person in
            person.everConnected = true
            person.heard = last?.state.id
            person.clockError = dice.in_(-60, 60)
            after(1200) { [self] in if person.link == link { person.clockError = dice.in_(-20, 20) } }
            // With others there, what was sent without an echo is reported and not sent again.
            let others = last == nil && members.count > 1
            let sent = others ? [] : person.sent.values.flatMap { $0 }
            let unheard = person.sent.filter { !arrived.contains($0.key) }.values.flatMap { $0 }, unsent = person.unsent.filter { !$0.void }
            let late = unheard + unsent
            let early = person.engine.state == nil
            let reported = person.engine.welcome(seat: number, members: members, last: last.flatMap { decode($0.state, $0.now) })
            trace("p\(person.token) welcome \(number) \(members) last \(last?.state.id ?? "-") \(reported ? "LOST" : "")")
            if early, last == nil { return }
            self.unheard += late.count
            // A server without a state gets everything else again.
            let gone = last == nil ? (others ? unheard : []) + unsent.filter(\.alone) : late
            if !gone.isEmpty, !reported { problem("p\(person.token) lost \(gone) without a word") }
            if late.isEmpty, reported, !early { excuse("welcome that reported a loss although everything had arrived") }
            person.unsent = last == nil ? (sent + person.unsent).filter { !$0.void && !$0.alone }.sorted { $0.id < $1.id } : []
            person.sent = [:]
        }
        broadcast(except: link) { $0.engine.memberJoined(number) }
    }

    private func deliver(_ link: Int, _ run: @escaping (Person) -> Void) {
        guard let person = people.first(where: { $0.link == link }) else { return }
        person.down = max(person.down, now + delay(person))
        queue.push(person.down) { [self] in
            guard person.link == link else { return }
            run(person)
            tick(person)
        }
    }

    private func broadcast(except: Int? = nil, _ run: @escaping (Person) -> Void) {
        for number in seats.keys.sorted() { if let link = seats[number]!.link, link != except { deliver(link, run) } }
    }

    private func serverLeave(_ link: Int) {
        closing[link] = nil
        guard let number = seats.first(where: { $0.value.link == link })?.key else { return }
        seats[number]!.link = nil
        seats[number]!.left = now
        trace("seat \(number) leaves")
        broadcast { $0.engine.memberLeft(number) }
    }

    /// Something nobody can read replaces what the server keeps.
    private func garble() {
        guard !calm else { return }
        trace("server keeps something unreadable")
        last = nil
        // Whoever was here can put it back; nobody else knows everything.
        saw()
        broadcast { $0.engine.keptWasReplaced() }
    }

    private func serverReceive(_ state: WatchRoomState, _ link: Int, _ done: [Operation], held: Double? = nil, heard: String? = nil,
                               from person: Person?) {
        guard let number = seats.first(where: { $0.value.link == link })?.key else { return }
        let time = now + Self.epoch
        let conflict = last != nil && state.base != last!.state.id
        trace("server \(state.id) base \(state.base ?? "-") \(state.change.map(\.rawValue).sorted()) ep\(state.media.episode ?? 0) "
            + String(format: "%.2f@%.0f x%.2f", state.position, state.at - Self.epoch, state.speed)
            + "\(state.paused ? " paused" : "") wait \(state.wait) skip \(state.skip)\(conflict ? " CONFLICT" : "")")
        let before = copy
        let unheard = log[(log.lastIndex { $0.id == heard }.map { $0 + 1 } ?? 0)...]
        copy = (now, unheard.contains { $0.seat != state.seat })
        log.append((state.id, state.seat))
        if !done.isEmpty { changedAt = now }
        if let state = decode(state, time) { last = (state, time) }
        if done.contains(where: { $0.change == .media || $0.change == .position }) { excusedAt = now }
        let knewAll = !hostile && truth.last != nil && state.base == truth.last && truth.position(at: time) != nil
        if conflict { conflictAt = now }
        let isNew = knewAll && person?.isNew == true && conflictAt >= person!.cameAt
        if let wrong = truth.take(state, done, held: held, isNew: isNew, now: time), !hostile { problem(wrong) }
        if !hostile, let moved = truth.moved { excuse((moved.by > 0.3 ? Self.jump : "jump of up to 0.3 s by the whole room: ") + moved.why) }
        if knewAll, let wrong = truth.vanished(from: state, now: now), !learnt(from: state, before) {
            problem("sent by someone who knew everything, \(wrong) (\(state.id))")
        }
        if knewAll { person?.isNew = false }
        // Between a conflict and its repair only those who saw both messages know the whole truth.
        let incomplete = !hostile && truth.vanished(from: state, now: now, within: 0.05) != nil
        // Content alone does not spread: a message without the last one as its base only tells the others its changes.
        if incomplete { saw() } else if knewAll { witnesses = nil }
        arrived.insert(state.id)
        broadcast { [self] person in
            person.sent[state.id] = nil
            person.heard = state.id
            if let state = decode(state, time), state.seat == number { person.engine.receive(state, now: time) }
        }
        if conflict { conflicts += 1 }
        guard incomplete, !calm else { return }
        // Newcomers and vanishing authors matter most between a conflict and its repair.
        if dice.chance(0.15) { after(dice.in_(0, 60)) { [self] in visitor() } }
        if let person, dice.chance(0.15) { after(dice.in_(0, 60)) { [self] in cut(person) } }
    }

    private func decode(_ state: WatchRoomState, _ time: Double) -> WatchRoomState? {
        guard json || hostile else { return state.arrived(from: state.seat, now: time) }
        return try? JSONDecoder().decode(WatchRoomState.self, from: JSONEncoder().encode(state)).arrived(from: state.seat, now: time)
    }

    private func delay(_ person: Person) -> Double { person.latency + min(dice.wait(mean: 12), 150) }

    // MARK: Network trouble

    private func scheduleOutage(_ person: Person) {
        after(dice.wait(mean: 25_000)) { [self] in
            guard !calm, !person.out else { return }
            cut(person)
            scheduleOutage(person)
        }
    }

    /// The machine sleeps: nothing runs, the clock goes on, and commands on their way take effect afterwards.
    private func scheduleSleep(_ person: Person) {
        after(dice.wait(mean: 90_000)) { [self] in
            guard !calm, !person.out else { return }
            if person.link != nil, person.everConnected {
                let length = dice.in_(5500, 20_000)
                trace("p\(person.token) sleeps for \(Int(length))")
                cut(person, back: length + dice.in_(100, 3000))
                person.awakeAt = now + length
                person.clockError = nil
                person.player.advance(to: now)
                person.player.stalledUntil = max(person.player.stalledUntil, person.awakeAt)
                after(length) { [self] in tick(person) }
            }
            scheduleSleep(person)
        }
    }

    private func cut(_ person: Person, back: Double? = nil) {
        guard let link = person.link, person.everConnected, !calm else { return }
        person.link = nil
        witnesses?.remove(link)
        if witnesses?.isEmpty == true { forget() }
        // What is under way may still arrive; the server may notice at once, late, or only when the seat is taken over.
        let arrives = dice.chance(0.5)
        let notice = dice.chance(0.6) ? person.latency : dice.in_(1000, 9000)
        if !arrives { closing[link] = now }
        trace("p\(person.token) loses its connection\(arrives ? "" : ", messages under way too")")
        after(notice) { [self] in serverLeave(link) }
        person.engine.disconnected()
        if people.filter({ !$0.out && $0 !== person }).count > 1, dice.chance(0.12) {
            trace("p\(person.token) does not come back")
            person.out = true
            return
        }
        after(back ?? (dice.chance(0.03) ? 61_000 : dice.in_(200, 6000))) { [self] in connect(person) }
        tick(person)
    }

    private func scheduleStall(_ person: Person) {
        after(dice.wait(mean: 14_000)) { [self] in
            guard !calm, !person.out else { return }
            let player = person.player
            if player.loaded {
                player.advance(to: now)
                let length = dice.chance(0.6) ? dice.in_(200, 2000) : dice.in_(2000, 6000)
                player.stalledUntil = max(player.stalledUntil, now + length)
                trace("p\(person.token) buffers for \(Int(length))")
                expectWaiting(person, length)
            }
            scheduleStall(person)
        }
    }

    private func expectWaiting(_ person: Person, _ length: Double) {
        let player = person.player, link = person.link, token = player.loadToken, start = now
        guard length > 2700 else { return }
        excuse("(stalls of more than 2.7 s)")
        after(2600) { [self] in
            guard link != nil, person.link == link, person.clockError != nil, player.loadToken == token, player.loaded, now >= person.awakeAt,
                  let state = person.engine.state, let seat = person.engine.seat, player.media == state.media,
                  let follows = person.follows, follows.since <= start, person.pastAt < start else {
                return excuse("long stall that something else cut short, or past the end of the copy: not followed up")
            }
            if !state.wait.contains(seat), !state.skip.contains(seat) { problem("p\(person.token) buffers and nobody waits") }
        }
    }

    /// Looks at the room four times a second: nobody is waited for without a reason, and whoever the room takes through
    /// the end of a copy gets there too, because only then does the app open the next episode.
    private func watch() {
        if !hostile, let wait = truth.wait, !wait.isEmpty, !wait.contains(where: isExcused) {
            if now - excusedAt > 4000 {
                problem("the room waits for \(wait.sorted()) without a reason")
                excusedAt = now
            }
        } else {
            excusedAt = now
        }
        if seats.values.contains(where: { seat in seat.link != nil && !people.contains { $0.link == seat.link } }) { deadAt = now }
        if calm { people.forEach(watchEnd) }
        after(250) { [self] in watch() }
    }

    /// Whether there is a reason to wait for this seat.
    private func isExcused(_ number: Int) -> Bool {
        func guest(_ link: Int?) -> Person? {
            people.first { $0.link != nil && $0.link == link && $0.everConnected && now >= $0.awakeAt && $0.clockError != nil }
        }
        guard let link = seats[number]?.link else {
            // Gone. The smallest seat has to say so.
            return guest(seats.filter { $0.value.link != nil }.min { $0.key < $1.key }?.value.link) == nil
        }
        guard let person = guest(link) else { return true }
        let player = person.player
        if !person.sent.isEmpty || person.unsent.contains(where: { !$0.void }) || person.busy || player.applied > now + 60
            || player.seeking != nil || player.stalledUntil > now || player.troubledUntil > now || now - person.unansweredAt < 10_500 { return true }
        // The engine tries a seek twice, a second each, before it goes on without this player.
        if player.deaf, now - max(person.linkedAt, person.follows?.since ?? 0) < 2500 { return true }
        // Without a file on its way the engine has to ask for one.
        return player.media != nil && player.media == truth.media && !player.loaded
    }

    private func watchEnd(_ person: Person) {
        let player = person.player
        player.advance(to: now)
        guard person.link != nil, person.clockError != nil, !player.deaf, player.loaded, let state = person.engine.state,
              player.media == state.media else { return (person.passing, person.playedOut) = (nil, nil) }
        let left = player.duration - state.place(at: now + Self.epoch) - person.engine.offset
        if let last = person.passing, last.load != player.loadToken || last.left - left > (now - last.at) / 1000 * state.speed + 0.3 {
            // Taken past the end by a seek, not played through.
            person.passing = nil
        }
        if left >= 4 { person.stoppedItself = nil }
        if left > 0 {
            person.playedOut = nil
            let isFree = player.applied <= now + 60 && player.stalledUntil <= now && now - player.loadedAt > 1000
            person.passing = left < 4 && isFree ? (player.loadToken, person.passing?.ends ?? player.ends, left, now) : nil
        } else if let passing = person.passing {
            person.passing = (passing.load, passing.ends, left, now)
            if player.ends > passing.ends, player.position >= player.duration - 0.05 { person.playedOut = player.loadToken }
            if state.goes(at: now + Self.epoch), left < -5 * state.speed {
                person.passing = nil
                excuse(Self.playedThrough)
                let rest = player.duration - player.position
                if player.ends == passing.ends {
                    if rest <= 0.05 { excuse(Self.stuckAtTheEnd) } else if person.stoppedItself == player.loadToken {
                        excuse("file whose player paused itself in its last second: stays there")
                    } else {
                        problem("the room played through the end of p\(person.token)'s copy, which stands \(rest) s before it")
                    }
                }
            }
        }
        if person.playedOut == player.loadToken, player.position < player.duration - 0.05 {
            person.playedOut = nil
            problem("p\(person.token)'s file had played out and was pulled back by \(player.duration - player.position) s")
        }
    }

    /// The player does something nobody told it to. It has to be brought back, and nobody else may hear of it.
    private func scheduleWhim(_ person: Person) {
        after(dice.wait(mean: 9000)) { [self] in
            guard !calm, !person.out else { return }
            let player = person.player
            if player.loaded, now >= person.awakeAt, let media = person.engine.state?.media {
                whims += 1
                let whim = dice.below(100), elsewhere = episodes[dice.below(5)]
                trace("p\(person.token) has a player with a will of its own (\(whim))")
                switch whim {
                case 0..<35:
                    player.advance(to: now)
                    player.paused.toggle()
                    person.stoppedItself = player.paused && player.position >= player.duration - 1 ? player.loadToken : nil
                case 35..<65: seek(dice.in_(0, 1400), person, now)
                case 65..<85: player.advance(to: now); player.speed = [0.5, 1, 1.25, 2][dice.below(4)]
                case 85..<95: if person.catalog.contains("Show\(elsewhere.episode!)") { open(elsewhere, person) }
                default:
                    player.loadToken += 1
                    player.seekToken += 1
                    (player.media, player.loaded, player.seeking) = (nil, false, nil)
                    after(dice.in_(500, 8000)) { [self] in if player.media == nil, !person.busy { open(media, person) } }
                }
            }
            scheduleWhim(person)
        }
    }

    // MARK: Client

    private func time(_ person: Person) -> WatchTime {
        WatchTime(local: now * person.clockRate + person.clockOffset, server: person.clockError.map { now + Self.epoch + $0 })
    }

    private func tick(_ person: Person) {
        guard !person.out, now >= person.awakeAt else { return }
        person.ticks += 1
        let token = person.ticks
        person.player.advance(to: now)
        let snapshot = person.player.snapshot(at: now)
        let step = person.engine.tick(snapshot, time(person))
        if traces, ProcessInfo.processInfo.environment["WATCH_DUMP"] == "\(person.token)" { trace("DUMP \(person.player.snapshot(at: now)) \(person.engine)") }
        for command in step.commands { apply(command, person) }
        // A seek waiting to be sent is void once the room is at another episode.
        if let media = person.engine.state?.media {
            if person.follows?.media != media {
                person.follows = (media, now)
                dropLoad(person, unless: media)
            }
            if person.engine.state!.place(at: now + Self.epoch) + person.engine.offset >= person.player.duration - 1 { person.pastAt = now }
            for index in person.unsent.indices where !person.unsent[index].void && !person.unsent[index].isAbout(media) {
                person.unsent[index].void = true
                excuse("unsent seek void because the room went to another episode")
            }
        }
        if let state = step.publish { publish(state, person) }
        after(step.next + dice.in_(0, 8)) { [self] in if person.ticks == token { tick(person) } }
    }

    private func publish(_ state: WatchRoomState, _ person: Person) {
        messages += 1
        guard let link = person.link else { return problem("p\(person.token) publishes while offline") }
        // Two messages are up to 500 ms apart, and a device looks four times a second.
        let held = person.published.last.flatMap { now - $0 < 800 ? $0 + Self.epoch : nil }, heard = person.heard
        // The server ends a connection at 60.
        person.published = person.published.filter { now - $0 < 10_000 } + [now]
        if person.published.count > 45 { problem("p\(person.token) sends \(person.published.count) messages in 10 s") }
        // Opening another episode settles what the same person did to the old one before.
        if state.change.contains(.media), let opening = person.unsent.lastIndex(where: { $0.change == .media }) {
            let kept = person.unsent.enumerated().filter { $0.offset >= opening || $0.element.change == .speed }.map(\.element)
            excuse("unsent operation settled by opening another episode", person.unsent.count - kept.count)
            person.unsent = kept
        }
        let done = person.unsent.filter { state.change.isEmpty ? !$0.void : state.change.contains($0.change) }
        for change in state.change.subtracting([.wait]) where !done.contains(where: { $0.change == change }) {
            problem("p\(person.token) made up a change of \(change), did \(person.unsent)")
        }
        for operation in person.unsent where !state.change.isEmpty && !state.change.contains(operation.change) && !operation.void {
            problem("p\(person.token) left out \(operation)")
        }
        if case .media(let value, _, _)? = done.last(where: { $0.change == .media })?.kind, state.media != value {
            problem("p\(person.token) sends ep\(state.media.episode ?? 0) after opening \(value.episode ?? 0)")
        }
        if case .paused(let value)? = done.last(where: { $0.change == .paused || $0.change == .media })?.kind, state.paused != value {
            problem("p\(person.token) sends paused \(state.paused) after setting \(value)")
        }
        if case .speed(let value)? = done.last(where: { $0.change == .speed })?.kind, state.speed != value {
            problem("p\(person.token) sends speed \(state.speed) after setting \(value)")
        }
        person.unsent.removeAll { operation in done.contains { $0.id == operation.id } }
        person.sent[state.id] = done
        person.up = max(person.up, now + delay(person))
        queue.push(person.up) { [self] in
            if closing[link] == nil { serverReceive(state, link, done, held: held, heard: heard, from: person) }
        }
    }

    private func apply(_ command: WatchCommand, _ person: Person) {
        let player = person.player
        trace("p\(person.token) told to \(command.short) (at \(String(format: "%.2f", player.position)), "
            + "room \(String(format: "%.2f", (person.engine.state?.place(at: now + Self.epoch) ?? 0) + person.engine.offset)))")
        if case .open = command {
            // What the viewer opens without the room, or before the room answers, is not held back.
            if person.link != nil, person.clockError != nil, now - person.askedToOpenAt < 990 {
                problem("p\(person.token) is told to open twice within a second")
            }
            person.askedToOpenAt = now
        }
        // At the end only to play the file out together with the room, and never again once it has ended. Without the
        // room the viewer may do as they like.
        if case .play = command, person.clockError != nil, player.loaded, player.position >= player.duration - 0.9, let state = person.engine.state {
            let over = state.place(at: now + Self.epoch) + person.engine.offset - player.duration
            if player.position >= player.duration || over < -1.2 || over > 4.2 * state.speed {
                problem("p\(person.token) is told to play at the end, \(over) s after it")
            }
        }
        let slow = !calm && player.applied < now && dice.chance(0.02)
        player.applied = max(player.applied, now + (slow ? dice.in_(1000, 3000) : dice.in_(5, 60)))
        let issued = now
        queue.push(player.applied) { [self] in
            // Still under way when the machine fell asleep: takes effect right after it wakes.
            if now < person.awakeAt { queue.push(person.awakeAt + 20) { [self] in execute(command, person, issued) } } else {
                execute(command, person, issued)
            }
        }
    }

    private func execute(_ command: WatchCommand, _ person: Person, _ issued: Double) {
        guard !person.out else { return }
        let player = person.player
        player.advance(to: now)
        switch command {
        case .play:
            if player.paused { player.movesAfter = now + player.startLag }
            if player.position >= player.duration { player.position = 0 }
            player.paused = false
        case .pause: player.paused = true
        case .speed(let speed): player.speed = speed
        case .seek(let target): seek(target, person, issued)
        case .open(let media): open(media, person, asked: true)
        }
    }

    private func seek(_ target: Double, _ person: Person, _ issued: Double) {
        let player = person.player
        guard player.loaded, !player.deaf else { return }
        player.seekToken += 1
        let token = player.seekToken
        // Aroha's player goes no further, and lands paused there.
        let last = player.duration - 0.5, place = min(max(0, target), last)
        player.seeking = place
        var length = player.slow ? dice.in_(1000, 2000) : player.seekBase * dice.in_(0.7, 1.3)
        if !calm, dice.chance(0.04) { length = dice.in_(2000, 4000) }
        after(length) { [self] in
            guard player.seekToken == token, player.loaded else { return }
            player.advance(to: now)
            player.seeking = nil
            player.position = place
            if place >= last { player.paused = true }
            player.movesAfter = now + dice.in_(0, 40)
            if now - issued > 1500 { player.troubledUntil = now + 2000 }
        }
    }

    /// The app gives up on a file as soon as it sees the room at another episode, whether or not it was told to open that.
    private func dropLoad(_ person: Person, unless media: WatchMedia) {
        person.unansweredAt = -20_000
        guard let opening = person.opening, opening != media else { return }
        let player = person.player
        trace("p\(person.token) gives up on ep\(opening.episode ?? 0)")
        excuse("(files given up because the room had moved on)")
        person.opening = nil
        person.busy = false
        player.openToken += 1
        guard player.media == opening, !player.loaded else { return }
        player.loadToken += 1
        player.seekToken += 1
        (player.media, player.seeking) = (nil, nil)
    }

    private func open(_ media: WatchMedia, _ person: Person, asked: Bool = false) {
        let player = person.player
        if person.busy, person.isAsked, !asked { person.unansweredAt = person.askedToOpenAt }
        person.isAsked = asked
        player.openToken += 1
        let token = player.openToken
        person.busy = true
        person.opening = media
        let usual = dice.in_(50, 500)
        after(extra.chance(0.15) ? extra.in_(500, 3000) : usual) { [self] in
            guard player.openToken == token, !person.out else { return }
            person.busy = false
            player.advance(to: now)
            guard person.has(media) else {
                trace("p\(person.token) has no copy")
                person.engine.missing = true
                person.opening = nil
                return
            }
            player.media = media
            player.loaded = false
            player.loadToken += 1
            let load = player.loadToken
            player.seeking = nil
            player.seekToken += 1
            player.paused = false
            player.position = 0
            player.duration = 1420 + player.shift
            after(dice.chance(0.8) ? dice.in_(200, 2500) : dice.in_(2500, 7000)) { [self] in
                guard player.loadToken == load else { return }
                player.advance(to: now)
                player.loaded = true
                person.opening = nil
                player.loadedAt = now
                player.movesAfter = now + player.startLag
                trace("p\(person.token) loaded ep\(media.episode ?? 0)")
            }
        }
    }

    // MARK: Viewers

    private func scheduleOperation() {
        after(dice.wait(mean: 1500)) { [self] in
            guard !calm else { return }
            operate()
            if dice.chance(0.3) { after(dice.in_(0, 120)) { [self] in operate() } }
            scheduleOperation()
        }
    }

    private func operate() {
        guard !calm else { return }
        let able = people.filter {
            !$0.out && $0.everConnected && now >= $0.awakeAt && $0.engine.state != nil && ($0.link != nil || dice.chance(0.3))
        }
        guard !able.isEmpty else { return }
        let person = able[dice.below(able.count)]
        let state = person.engine.state!
        let player = person.player
        player.advance(to: now)
        let here = player.position
        switch dice.below(100) {
        case 0..<30:
            act(state.paused ? .play : .pause, person)
        case 30..<58:
            let target = dice.chance(0.04) ? player.duration - dice.unit()
                : dice.chance(0.5) ? dice.in_(0, 1250) : min(1250, max(0, here + (dice.chance(0.5) ? 1 : -1) * dice.in_(3, 90)))
            act(.seek(target), person)
        case 58..<66:
            var target = dice.in_(100, 1100)
            for step in 0..<(4 + dice.below(12)) {
                target += dice.in_(-8, 8)
                let place = target
                after(Double(step) * 35) { [self] in if !calm, person.engine.state != nil { act(.seek(place), person) } }
            }
        case 66..<78:
            act(.speed([0.5, 1, 1.25, 1.5, 2][dice.below(5)]), person)
        case 78..<88:
            let mine = episodes.filter { person.catalog.contains("Show\($0.episode!)") }
            guard !mine.isEmpty else { return }
            let first = mine[dice.below(mine.count)]
            act(.open(first, at: 0), person)
            guard extra.chance(0.3), let other = mine.first(where: { $0 != first }) else { return }
            // Away and back within a second.
            let away = extra.in_(100, 500)
            for (delay, media) in [(away, other), (away + extra.in_(100, 500), first)] {
                after(delay) { [self] in
                    if !calm, now >= person.awakeAt, person.engine.state != nil { act(.open(media, at: 0), person) }
                }
            }
        default:
            act(.skipWaiting, person)
        }
    }

    /// The viewer uses Aroha's own controls.
    private func act(_ action: WatchAction, _ person: Person) {
        guard !person.out else { return }
        let state = person.engine.state, player = person.player
        player.advance(to: now)
        let snapshot = player.snapshot(at: now)
        let kind: Operation.Kind? = switch action {
        case .open(let media, let position):
            state?.media == media ? nil : .media(media, paused: state == nil && player.media == media && player.paused,
                                                 position: position <= 0 ? 0 : max(0, position - person.engine.offset))
        case .play: state?.paused == true ? .paused(false) : nil
        case .pause: state?.paused == false ? .paused(true) : nil
        case .seek(let position): .position(max(0, position - person.engine.offset), of: state!.media)
        case .speed(let speed): state?.speed == speed ? nil : .speed(speed)
        case .skipWaiting: state?.wait.isEmpty == false ? .skip : nil
        }
        trace("p\(person.token) ACTS \(action) \(kind == nil ? "(no change)" : "")")
        if let kind {
            operations += 1
            // Something opened is kept until the room can be asked.
            let isOpening = if case .open = action { true } else { false }, blind = state != nil && person.clockError == nil
            person.unsent.append(Operation(kind: kind, time: now, at: person.clockError.map { now + Self.epoch + $0 }, id: operations,
                                           alone: blind && !isOpening, unplaced: blind && isOpening))
        }
        person.engine.act(action, snapshot, time(person))
        tick(person)
    }

    // MARK: A member who means harm

    private func startHostile() {
        links += 1
        let link = links
        after(3000) { [self] in
            guard let number = (1...4).first(where: { seats[$0] == nil }) else { return }
            seats[number] = Seat(token: -1, link: link, left: nil)
            broadcast { $0.engine.memberJoined(number) }
            dice.chance(0.3) ? switchEpisodes(number, link, 0) : attack(number, link, 0)
        }
    }

    private func attack(_ number: Int, _ link: Int, _ count: Int) {
        guard !calm else { return serverLeave(link) }
        let time = now + Self.epoch
        let extremes = [0, -1, 1e9, 360_000, 1419.9, 1e300]
        // Someone else's id, to be taken for an echo or a base.
        let forge = dice.chance(0.1)
        var state = WatchRoomState(seat: number, id: forge ? last?.state.id ?? "x" : "h\(count)", base: dice.chance(0.6) ? last?.state.id : "nothing",
                                   change: Set([.media, .position, .paused, .speed, .wait, .skip].filter { _ in dice.chance(0.3) }),
                                   media: dice.chance(0.8) ? last?.state.media ?? episodes[1] : WatchMedia(title: "nothing", episode: dice.below(9)),
                                   position: extremes[dice.below(6)], at: time + [0, -4999, 4999, -1e12, 1e14][dice.below(5)],
                                   speed: [0, 1, 1e9, -3, 0.25][dice.below(5)], paused: dice.chance(0.5))
        state.wait = [[], [1, 2, 3, 4], [9, -1], [4]][dice.below(4)]
        state.skip = [[], [1, 2, 3, 4], [2]][dice.below(3)]
        serverReceive(state, link, [], from: nil)
        after(dice.in_(20, 900)) { [self] in attack(number, link, count + 1) }
    }

    /// Nothing wrong with these messages, except that there are six of them a second.
    private func switchEpisodes(_ number: Int, _ link: Int, _ count: Int) {
        guard !calm else { return serverLeave(link) }
        serverReceive(WatchRoomState(seat: number, id: "s\(count)", base: last?.state.id, change: [.media], media: episodes[count % 5],
                                     position: 0, at: now + Self.epoch, wait: [1, 2, 3, 4]), link, [], from: nil)
        after(160) { [self] in switchEpisodes(number, link, count + 1) }
    }

    private func recoverFromHostile() {
        calm = true
        advance(to: now + 1000)
        guard let person = present.first(where: { $0.link != nil && $0.engine.state != nil && !$0.catalog.isEmpty }) else { return }
        let media = episodes.first { person.catalog.contains("Show\($0.episode!)") }!
        act(.open(media, at: 0), person)
        act(.seek(300), person)
        act(.speed(1), person)
        act(.play, person)
    }
}

/// The test's own reading of a state, so that it does not rest on what it checks.
private extension WatchRoomState {
    func goes(at time: Double) -> Bool { !paused && wait.isEmpty && time >= at }
    func place(at time: Double) -> Double { goes(at: time) ? position + (time - at) / 1000 * speed : position }
}

private extension WatchCommand {
    var short: String {
        switch self {
        case .open(let media): "open ep\(media.episode ?? 0)"
        case .play: "play"
        case .pause: "pause"
        case .seek(let position): String(format: "seek %.2f", position)
        case .speed(let speed): String(format: "speed %.3f", speed)
        }
    }
}
