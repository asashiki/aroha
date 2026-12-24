import Foundation
import Testing
@testable import ArohaCore

private let episode = WatchMedia(title: "a", episode: 1, bangumi: .init(subject: 1, episode: 1), duration: 1000)
private let another = WatchMedia(title: "a", episode: 2, bangumi: .init(subject: 1, episode: 2), duration: 1000)

@MainActor private final class StillPlayer: WatchPlayer {
    var watchSnapshot = WatchSnapshot()
    var commands: [WatchCommand] = []
    /// Called while a command is being performed.
    var onCommand: ((WatchCommand) -> Void)?
    func perform(_ command: WatchCommand) {
        commands.append(command)
        onCommand?(command)
    }
}

/// One member, at seat 1, and a server that says exactly what the test wants.
@MainActor private struct Stage {
    static let start = 1_798_118_400_000 - WatchClock.local()
    static var now: Double { start + WatchClock.local() }

    let invite: WatchInvite
    let player = StillPlayer()
    let transport: ScriptedTransport
    let party: WatchParty

    /// `greets`: false while the server cannot be reached; `comeBack` ends that.
    init(seats: [Int], last: WatchRoomState? = nil, greets: Bool = true, clock: PushedClock = PushedClock()) async {
        let invite = WatchInvite()
        self.invite = invite
        let kept = last.map { Self.line(.state($0), from: $0.seat, in: WatchCipher(invite)) } ?? "null"
        transport = ScriptedTransport(greets ? [Self.welcome(seat: 1, seats: seats, kept: kept)] : nil)
        party = WatchParty(invite: invite, name: "me", player: player, transport: transport, now: { clock.now() }, slept: { clock.slept() })
        party.join()
        if greets { #expect(await eventually { party.phase == .connected }) }
    }

    private static func welcome(seat: Int, seats: [Int], kept: String = "null") -> String {
        #"{"t":"welcome","seat":\#(seat),"now":\#(now),"seats":\#(seats),"last":\#(kept)}"#
    }

    /// The connection breaks, if there is one, and the next one gets this seat.
    func comeBack(seat: Int, seats: [Int]) async {
        // In this order: the next try is at least 0.3 seconds away, so it is not the one that is hung up.
        transport.hangUp()
        transport.greeting = [Self.welcome(seat: seat, seats: seats)]
        #expect(await eventually { party.phase == .connected && party.members.first { $0.isMe }?.seat == seat })
    }

    private static func line(_ message: WatchMessage, from seat: Int, seq: Bool = true, in cipher: WatchCipher) -> String {
        #"{"t":"msg","from":\#(seat),\#(seq ? #""seq":1,"# : "")"now":\#(now),"body":"\#(cipher.seal(message.encoded(seat: seat)!))"}"#
    }

    func say(_ message: WatchMessage, from seat: Int, toEveryone: Bool = true) {
        transport.say(Self.line(message, from: seat, seq: toEveryone, in: WatchCipher(invite)))
    }

    /// Returns when everything said before has been taken in.
    func settle() async {
        let seat = 4
        transport.say(#"{"t":"join","seat":\#(seat)}"#)
        #expect(await eventually { party.members.contains { $0.seat == seat } })
        transport.say(#"{"t":"leave","seat":\#(seat)}"#)
        #expect(await eventually { !party.members.contains { $0.seat == seat } })
    }

    /// How often this member has told everybody that its copy ends here.
    func told(end: Double) -> Int { heard.count { if case .status(let status) = $0 { status.end == end } else { false } } }

    var heard: [WatchMessage] {
        struct Sent: Decodable { let body: String? }
        return transport.heard.compactMap { line in
            guard let body = try? JSONDecoder().decode(Sent.self, from: Data(line.utf8)).body, let plain = WatchCipher(invite).open(body) else { return nil }
            return (1...4).compactMap { WatchMessage(plain, in: WatchEnvelope(from: $0, seq: 1, now: Self.now, body: body)) }.first
        }
    }
}

@MainActor private func state(_ seat: Int, _ change: Set<WatchRoomState.Change>, base: WatchRoomState? = nil, media: WatchMedia = episode, position: Double = 10,
                              speed: Double = 1, paused: Bool = false, wait: [Int] = []) -> WatchRoomState {
    WatchRoomState(seat: seat, id: UUID().uuidString, base: base?.id, change: change, media: media, position: position, at: Stage.now, speed: speed,
                   paused: paused, wait: wait)
}

@Suite @MainActor struct WatchPartyTests {
    @Test func withoutARoomOperationsGoStraightToThePlayer() {
        let player = StillPlayer()
        let party = WatchParty(invite: WatchInvite(), name: "me", player: player)
        for action in [WatchAction.open(episode, at: 5), .play, .pause, .seek(3), .speed(2), .skipWaiting] { party.act(action) }
        #expect(player.commands == [.open(episode), .seek(5), .play, .pause, .seek(3), .speed(2)])
    }

    @Test func everyoneSaysWhereTheirCopyEnds() async throws {
        // Paused, and the player stands where the room does, so that nothing but the ends is said.
        let first = state(2, [.media], paused: true)
        let clock = PushedClock(), stage = await Stage(seats: [1, 2], last: first, clock: clock)
        let party = stage.party
        func ends() -> [Double?] { party.members.map(\.end) }
        func open(_ media: WatchMedia, duration: Double?) {
            stage.player.watchSnapshot = WatchSnapshot(media: media, position: min(10 + party.offset, (duration ?? 1000) - 0.5), duration: duration,
                                                       paused: true, ready: true)
            party.playerChanged()
        }

        #expect(await eventually { party.state != nil })
        // Counted as open already, but the player still has the length of the one before.
        open(another, duration: 900)
        #expect(party.members[0].media == .same && ends() == [nil, nil])
        open(episode, duration: nil)
        #expect(ends() == [nil, nil])
        let copies: [(duration: Double, offset: Double, end: Double)] = [(1000, 0, 1000), (998.26, 0, 998.3), (1003, 2.5, 1000.5), (1000, -3, 1003), (2, 5, 0)]
        for copy in copies {
            // Closed meanwhile, or it would be sought to the place the new offset gives.
            stage.player.watchSnapshot = WatchSnapshot()
            party.offset = copy.offset
            open(episode, duration: copy.duration)
            #expect(ends() == [copy.end, nil])
        }
        stage.player.watchSnapshot = WatchSnapshot()
        party.offset = 0

        // An older version does not say it.
        for end in [1200.0, nil, 1200] {
            stage.say(.status(WatchStatus(ready: true, media: .same, muted: true, end: end)), from: 2)
            #expect(await eventually { ends()[1] == end })
        }
        // Late enough for the next status and the next `open` to go out at once.
        clock.push(2000)
        open(episode, duration: 1001)
        #expect(await eventually { stage.told(end: 1001) == 1 })

        // Another episode makes all of it void. This one opens at once and is exactly as long, and has to be told again.
        var meanwhile: [Double?] = [0]
        stage.player.onCommand = { command in
            guard case .open(let media) = command else { return }
            meanwhile = ends()
            open(media, duration: 1001)
        }
        stage.say(.state(state(2, [.media], base: first, media: another, paused: true)), from: 2)
        #expect(await eventually { party.state?.media == another && ends() == [1001, nil] })
        #expect(meanwhile == [nil, nil])
        #expect(await eventually { stage.told(end: 1001) == 2 })
        party.leave()
    }

    /// The others forget the end when they hear of the new episode, and the status can be quicker than the episode.
    @Test func anEndToldBeforeTheEpisodeIsToldAgain() async throws {
        let clock = PushedClock()
        let stage = await Stage(seats: [1, 2], last: state(2, [.media], paused: true), clock: clock)
        let party = stage.party
        func open(_ media: WatchMedia, duration: Double) {
            stage.player.watchSnapshot = WatchSnapshot(media: media, position: 10, duration: duration, paused: true, ready: true)
        }
        /// Looks at the player after so much time.
        func pass(_ time: Double) {
            clock.push(time)
            party.playerChanged()
        }
        stage.player.onCommand = { if case .open(let media) = $0 { open(media, duration: 1002) } }
        open(episode, duration: 1001)
        pass(1000)
        #expect(await eventually { stage.told(end: 1001) > 0 })

        // A status now, and an operation just before the next one may go: so the new episode has to wait longer than its status.
        pass(1000)
        party.muted = false
        clock.push(400)
        party.act(.play)
        party.act(.open(another, at: 10))
        pass(100)
        #expect(await eventually { stage.told(end: 1002) == 1 })
        pass(150)
        pass(500)
        #expect(await eventually {
            let heard = stage.heard
            let news = heard.firstIndex { if case .state(let sent) = $0 { sent.media == another } else { false } }
            return heard[(news ?? heard.endIndex)...].contains { if case .status(let status) = $0 { status.end == 1002 } else { false } }
        })
        party.leave()
    }

    @Test func onlySleepMakesTheClockDoubtful() async throws {
        let clock = PushedClock()
        let stage = await Stage(seats: [1, 2], last: state(2, [.media]), clock: clock)
        let party = stage.party
        stage.player.onCommand = { command in
            if command == .pause { stage.player.watchSnapshot.paused = true }
            if command == .play { stage.player.watchSnapshot.paused = false }
        }
        func playAlong(_ place: Double) {
            stage.player.watchSnapshot = WatchSnapshot(media: episode, position: place, duration: 1000, paused: false, ready: true)
        }
        #expect(await eventually { party.position != nil })
        playAlong(try #require(party.position))
        party.playerChanged()
        #expect(party.members[0].ready)

        // The app hangs for eight seconds, the film does not. Then the viewer pauses, before anything else has happened.
        clock.push(8000)
        let room = try #require(party.state)
        playAlong(party.position ?? room.position(at: Stage.now + 8000))
        stage.player.commands = []
        party.act(.pause)
        #expect(await eventually {
            stage.heard.contains { if case .state(let sent) = $0 { sent.paused && sent.change == [.paused] } else { false } }
        })
        try await Task.sleep(for: .milliseconds(600))
        #expect(stage.player.commands == [.pause] && party.state?.paused == true)
        #expect(party.phase == .connected && stage.transport.times.count == 1)

        clock.sleep(8000)
        party.playerChanged()
        #expect(party.position == nil)
        #expect(await eventually { stage.transport.times.count == 2 && party.position != nil })
        party.leave()
    }

    @Test func operationsOfOthersAreReportedOneByOne() async throws {
        let first = state(2, [.media], paused: true)
        let stage = await Stage(seats: [1, 2, 3], last: first)
        var reports: [(seat: Int, change: Set<WatchRoomState.Change>, state: WatchRoomState)] = []
        stage.party.onOperation = { reports.append(($0, $1, $2)) }
        #expect(await eventually { stage.party.state != nil })

        let play = state(2, [.paused], base: first)
        let faster = state(3, [.speed, .wait], base: play, speed: 1.5)
        let seek = state(2, [.position], base: faster, position: 300, speed: 1.5)
        for state in [play, faster, seek] { stage.say(.state(state), from: state.seat) }
        // Waiting, a repair, an own echo, a seek in another episode, and what only this member got.
        let waiting = state(3, [.wait], base: seek, position: 300, speed: 1.5, wait: [3])
        let repair = state(2, [], base: waiting, position: 300, speed: 1.5, wait: [3])
        for state in [waiting, repair, state(1, [.speed], base: repair, position: 300, speed: 2, wait: [3]), state(2, [.position], media: another, position: 7)] {
            stage.say(.state(state), from: state.seat)
        }
        stage.say(.state(state(2, [.paused], paused: true)), from: 2, toEveryone: false)
        stage.say(.state(state(3, [.media], media: another, position: 0)), from: 3)
        #expect(await eventually { stage.party.state?.media == another })

        try #require(reports.map(\.seat) == [2, 3, 2, 3])
        #expect(reports.map(\.change) == [[.paused], [.speed], [.position], [.media]])
        #expect(reports[0].state.paused == false)
        #expect(reports[1].state.speed == 1.5)
        // The room plays on from 300 until this member, whose player never gets ready, asks the others to wait.
        #expect((300..<400).contains(reports[2].state.position))
        #expect(reports[3].state.media == another)
        stage.party.leave()
    }

    @Test func aNewNameReachesTheOthers() async throws {
        let stage = await Stage(seats: [1, 2])
        #expect(await eventually { stage.heard.contains(.hello(name: "me")) })
        stage.party.name = " 新\n名\u{202E}字 "
        #expect(stage.party.name == "新 名字" && stage.party.members.first?.name == "新 名字")
        #expect(await eventually { stage.heard.contains(.hello(name: "新 名字")) })
        stage.party.name = "新 名字"
        stage.party.send(chat: "x")
        #expect(await eventually { stage.heard.contains { if case .chat = $0 { true } else { false } } })
        try await Task.sleep(for: .milliseconds(100))
        #expect(stage.heard.count { if case .hello = $0 { true } else { false } } == 2)
        stage.party.leave()
        stage.party.name = "later"
        #expect(stage.party.name == "later")
    }

    @Test func wordsAreCreditedToWhoSaidThem() async throws {
        let stage = await Stage(seats: [1, 2, 3])
        stage.transport.say(#"{"t":"leave","seat":3}"#)
        stage.say(.chat(id: "gone", text: "from nobody here"), from: 3)
        stage.say(.chat(id: "early", text: "hi"), from: 2)
        try #require(await eventually { stage.party.chat.count == 1 })
        #expect(stage.party.chat[0].id == "early" && !stage.party.chat[0].isMine && stage.party.chat[0].name.isEmpty)
        stage.say(.hello(name: "Ming"), from: 2)
        #expect(await eventually { stage.party.chat[0].name == "Ming" })

        // The next one on a seat does not inherit the words of the last.
        stage.transport.say(#"{"t":"join","seat":3}"#)
        stage.say(.chat(id: "nameless", text: "bye"), from: 3)
        stage.transport.say(#"{"t":"leave","seat":3}"#)
        stage.transport.say(#"{"t":"join","seat":3}"#)
        stage.say(.hello(name: "Hong"), from: 3)
        #expect(await eventually { stage.party.members.last?.name == "Hong" })
        #expect(stage.party.chat.map(\.name) == ["Ming", ""])
        stage.party.leave()
    }

    @Test func wordsKeepTheSeatTheyWereWrittenOn() async throws {
        let stage = await Stage(seats: [1, 2, 3])
        let party = stage.party
        // Two of the same name. One of them leaves, and somebody else takes the seat.
        for seat in [2, 3] {
            stage.say(.hello(name: "Ming"), from: seat)
            stage.say(.chat(id: "from \(seat)", text: "hi"), from: seat)
        }
        for kind in ["leave", "join"] { stage.transport.say(#"{"t":"\#(kind)","seat":3}"#) }
        stage.say(.hello(name: "Hong"), from: 3)
        stage.say(.chat(id: "next", text: "hello"), from: 3)
        // Sent again by an author who has come back on another seat.
        stage.say(.chat(id: "from 2", text: "hi"), from: 3)
        await stage.settle()
        #expect(party.chat.map(\.id) == ["from 2", "from 3", "next"])
        #expect(party.chat.map(\.seat) == [2, 3, 3])
        #expect(party.chat.map(\.name) == ["Ming", "Ming", "Hong"])

        // This member's own: written with a connection, without one, and on another seat after that.
        party.send(chat: "before")
        stage.transport.greeting = nil
        stage.transport.hangUp()
        #expect(await eventually { party.phase == .reconnecting })
        party.send(chat: "meanwhile")
        await stage.comeBack(seat: 4, seats: [2, 4])
        party.send(chat: "after")
        for line in party.chat where line.isMine { stage.say(.chat(id: line.id, text: line.text), from: 4) }
        #expect(await eventually { party.chat.allSatisfy(\.isSent) })
        #expect(party.chat.map(\.text) == ["hi", "hi", "hello", "before", "meanwhile", "after"])
        #expect(party.chat.map(\.seat) == [2, 3, 3, 1, 1, 4])
        party.leave()
    }

    @Test func wordsFromBeforeTheFirstSeatHaveNone() async throws {
        let stage = await Stage(seats: [], greets: false)
        stage.party.send(chat: "early")
        let line = try #require(stage.party.chat.first)
        #expect(line.isMine && line.seat == nil)
        await stage.comeBack(seat: 2, seats: [1, 2])
        #expect(await eventually { stage.heard.contains(.chat(id: line.id, text: "early")) })
        stage.say(.chat(id: line.id, text: "early"), from: 2)
        #expect(await eventually { stage.party.chat.first?.isSent == true })
        #expect(stage.party.chat.count == 1 && stage.party.chat[0].seat == nil)
        stage.party.leave()
    }

    @Test func leavingLetsThePlayerGoOnButNotStartOver() async throws {
        func commands(position: Double, paused: Bool = false, wait: [Int] = []) async -> [WatchCommand] {
            let stage = await Stage(seats: [1, 2], last: state(2, [.media], position: position, paused: paused, wait: wait))
            stage.player.watchSnapshot = WatchSnapshot(media: episode, position: position, duration: 1000, paused: true, ready: true)
            stage.party.playerChanged()
            try? await Task.sleep(for: .milliseconds(100))
            stage.player.commands = []
            stage.party.leave()
            return stage.player.commands
        }
        #expect(await commands(position: 100, wait: [2]) == [.speed(1), .play])
        #expect(await commands(position: 100, paused: true) == [.speed(1)])
        // At the end of a file, a player would start it from the beginning.
        #expect(await commands(position: 999.5) == [.speed(1)])
        #expect(await commands(position: 1000, wait: [2]) == [.speed(1)])
    }

    /// Any server named in a link can try this, without knowing the key.
    @Test func absurdTimesDoNotEndTheApp() async throws {
        let first = state(2, [.media], base: nil)
        let stage = await Stage(seats: [1, 2], last: first)
        #expect(await eventually { stage.party.state != nil })
        let body = WatchCipher(stage.invite).seal(try #require(WatchMessage.state(state(2, [.position], base: first)).encoded(seat: 2)))
        for now in ["-1.7e308", "1.7e308", "1e15"] {
            stage.transport.say(#"{"t":"msg","from":2,"seq":9,"now":\#(now),"body":"\#(body)"}"#)
            stage.transport.say(#"{"t":"clock","c":1,"now":\#(now)}"#)
            await stage.settle()
            for action in [WatchAction.pause, .play, .seek(5)] { stage.party.act(action) }
        }
        for case .seek(let position) in stage.player.commands { #expect(position.isFinite) }
        #expect(stage.party.phase == .connected)
        stage.party.leave()
    }

    @Test func missingEndsWithTheRoom() async throws {
        let stage = await Stage(seats: [1, 2], last: state(2, [.media]))
        #expect(await eventually { stage.player.commands.contains(.open(episode)) })
        stage.party.reportMissing()
        #expect(stage.party.missing)
        stage.party.leave()
        #expect(!stage.party.missing)
    }

    @Test func whoPerformsACommandAlreadySeesWhatItIsFor() async throws {
        let first = state(2, [.media])
        let stage = await Stage(seats: [1, 2], last: first)
        let party = stage.party
        var seen: [(command: WatchCommand, state: WatchRoomState?, position: Double?, missing: Bool)] = []
        stage.player.onCommand = { seen.append(($0, party.state, party.position, party.missing)) }
        /// The player runs, 0.4 seconds behind the room.
        func behind(speed: Double) {
            stage.player.watchSnapshot = WatchSnapshot(media: episode, position: max(0, (party.position ?? 0) - 0.4), duration: 1000, paused: false, speed: speed, ready: true)
            party.playerChanged()
        }

        // Catching up is not a change of the room's speed.
        #expect(await eventually {
            behind(speed: 1)
            return seen.contains { if case .speed(let speed) = $0.command { speed > 1 } else { false } }
        })
        for case (.speed, let state, _, _) in seen { #expect(state?.speed == 1) }

        // Somebody changing it is.
        seen = []
        let faster = state(2, [.speed], base: first, position: try #require(party.position), speed: 2)
        stage.say(.state(faster), from: 2)
        #expect(await eventually {
            behind(speed: 1)
            return seen.contains { if case .speed(let speed) = $0.command { speed >= 2 } else { false } }
        })
        for case (.speed(let speed), let state, _, _) in seen where speed >= 2 { #expect(state?.speed == 2) }

        // Another episode: its state, its position, and nothing left of what was said about the one before.
        seen = []
        stage.player.watchSnapshot = WatchSnapshot()
        party.reportMissing()
        #expect(party.missing)
        stage.say(.state(state(2, [.media], base: faster, media: another, position: 300, speed: 2, wait: [1, 2])), from: 2)
        #expect(await eventually { seen.contains { $0.command == .open(another) } })
        let open = try #require(seen.first { $0.command == .open(another) })
        #expect(open.state?.media == another && open.position == 300 && !open.missing)
        party.leave()
    }

    @Test func thePositionIsTheRoomsInThisCopy() async throws {
        func party(_ state: WatchRoomState, offset: Double = 0) async -> WatchParty {
            let party = await Stage(seats: [1, 2], last: state).party
            party.offset = offset
            return party
        }
        let paused = state(2, [.media], paused: true)
        #expect(await party(paused).position == 10)
        #expect(await party(paused, offset: 3).position == 13)
        #expect(await party(paused, offset: -3).position == 7)
        #expect(await party(state(2, [.media], position: 1, paused: true), offset: -3).position == 0)
        #expect(await party(state(2, [.media], wait: [2])).position == 10)
        // Longer than any copy: that is for the app to handle.
        #expect(await party(state(2, [.media], position: 5000, paused: true)).position == 5000)

        let running = state(2, [.media], speed: 2)
        let playing = await party(running, offset: 3)
        for _ in 0..<2 {
            #expect(abs(try #require(playing.position) - 3 - running.position(at: Stage.now)) < 0.3)
            try await Task.sleep(for: .milliseconds(500))
        }
    }

    @Test func thereIsNoPositionWithoutTheServersTime() async throws {
        let alone = WatchParty(invite: WatchInvite(), name: "me", player: StillPlayer(), transport: ScriptedTransport(nil), now: WatchClock.local)
        #expect(alone.position == nil)
        alone.join()
        alone.act(.open(episode, at: 5))
        #expect(alone.position == nil)
        alone.leave()

        let clock = PushedClock()
        let party = await Stage(seats: [1, 2], last: state(2, [.media]), clock: clock).party
        #expect(await eventually { party.position != nil })
        clock.sleep(60_000)
        // Also before anything has noticed.
        #expect(party.position == nil)
        party.playerChanged()
        #expect(party.state != nil && party.position == nil)
        #expect(await eventually { party.position != nil })
        party.leave()
        #expect(party.position == nil)
    }

    @Test func anOperationLostToSleepIsReportedOnce() async throws {
        let clock = PushedClock()
        let stage = await Stage(seats: [1, 2], last: state(2, [.media]), clock: clock)
        #expect(await eventually { stage.party.state != nil })
        clock.sleep(60_000)
        stage.party.playerChanged()
        stage.party.act(.pause)
        #expect(await eventually { stage.transport.times.count == 2 && stage.party.lostOperations > 0 })
        await stage.settle()
        #expect(stage.party.lostOperations == 1)
        stage.party.leave()
    }

    @Test func aDumpDoesNotShowTheToken() async throws {
        let party = WatchParty(invite: WatchInvite(), name: "me", player: StillPlayer())
        var dumped = ""
        dump(party, to: &dumped)
        #expect(!dumped.contains("token") && !dumped.contains(party.invite.room) && !dumped.contains("member="))
    }
}
