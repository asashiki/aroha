import Foundation
import Testing
@testable import ArohaCore

private let epoch = 1_798_118_400_000.0
private let show = WatchMedia(title: "Show", episode: 1, bangumi: .init(subject: 1, episode: 1), duration: 1420)

/// One engine and a player that obeys at once, except that seeks take `seekTime`. Like Aroha's, it seeks no further than
/// half a second before the end, lands paused there, and stops by itself at the end.
private struct Desk {
    var engine = WatchEngine(makeID: { UUID().uuidString })
    var player = WatchSnapshot(media: show, position: 100, duration: 1420, paused: false, ready: true)
    var local = 1000.0
    var seekTime = 0.0, landsShort = 0.0, reaches = true, obeys = true
    var commands: [WatchCommand] = []
    var published: [WatchRoomState] = []
    private var landing: (at: Double, position: Double)?

    var now: Double { epoch + local }
    var time: WatchTime { WatchTime(local: local, server: now) }

    init(seat: Int = 1, members: [Int] = [1, 2], last: (inout WatchRoomState) -> Void = { _ in }) {
        var state = WatchRoomState(seat: 2, id: "first", media: show, position: 100, at: epoch + local)
        last(&state)
        engine.welcome(seat: seat, members: members, last: state)
    }

    mutating func tick() {
        let step = engine.tick(player, time)
        commands += step.commands
        if let state = step.publish { published.append(state) }
        guard obeys else { return }
        for command in step.commands {
            switch command {
            case .play: player.paused = false
            case .pause: player.paused = true
            case .speed(let speed): player.speed = speed
            case .open(let media):
                player = WatchSnapshot(media: media, duration: 1420, paused: false, ready: true)
                landing = nil
            case .seek(let position):
                player.seeking = true
                landing = (local + seekTime, reaches ? position - landsShort : player.position)
            }
        }
    }

    /// Ticks every 50 ms.
    mutating func run(_ ms: Double) {
        let end = local + ms
        while local < end {
            local += 50
            if let landing, local >= landing.at {
                let last = (player.duration ?? .infinity) - 0.5
                player.position = min(landing.position, last)
                player.paused = player.paused || landing.position >= last
                player.seeking = false
                self.landing = nil
            } else if !player.paused, !player.seeking, player.ready {
                player.position += 0.05 * player.speed
                if let end = player.duration, player.position >= end { (player.position, player.paused) = (end, true) }
            }
            tick()
        }
    }

    /// The other member's next message.
    mutating func hear(_ id: String, base: String?, _ change: Set<WatchRoomState.Change>, _ edit: (inout WatchRoomState) -> Void) {
        var state = engine.state!
        state.position = state.position(at: now)
        state.at = now
        (state.seat, state.id, state.base, state.change) = (2, id, base, change)
        edit(&state)
        engine.receive(state, now: now)
    }

    var seeks: Int { commands.count { if case .seek = $0 { true } else { false } } }
    var opens: [WatchMedia] { commands.compactMap { command in if case .open(let media) = command { return media } else { return nil } } }
    /// Seconds ahead of the room.
    var off: Double { player.position - engine.state!.position(at: now) }
}

@Suite struct WatchEngineTests {
    @Test func everyoneStartsAtTheSameMoment() {
        var desk = Desk { $0.wait = [2] }
        desk.run(500)
        #expect(desk.player.paused)
        let start = desk.now + 300
        desk.hear("ready", base: "first", [.wait]) { $0.wait = []; $0.at = start }
        desk.commands = []
        desk.run(250)
        #expect(desk.commands.isEmpty)
        #expect(desk.engine.tick(desk.player, desk.time).next <= 50)
        desk.run(50)
        #expect(desk.commands == [.play])
    }

    @Test func theLastOneReadyNamesTheMoment() {
        var desk = Desk { $0.wait = [1] }
        desk.tick()
        #expect(desk.published.map(\.wait) == [[]])
        #expect(desk.published.first?.at == desk.now + 300)
        #expect(desk.published.first?.change == [.wait])
    }

    @Test func aSeekThatLandsShortIsNotRepeated() {
        var desk = Desk { $0.position = 500; $0.paused = true }
        desk.seekTime = 200
        desk.landsShort = 0.7
        desk.run(6000)
        #expect(desk.seeks == 1)
        desk.hear("elsewhere", base: "first", [.position]) { $0.position = 700 }
        desk.run(3000)
        #expect(desk.seeks == 2)
        #expect(desk.published.isEmpty)
    }

    @Test func aChaseStartsAfterThreeMeasurementsAndKeepsItsSpeed() {
        var desk = Desk { $0.position = 100.5 }
        desk.tick()
        desk.run(150)
        #expect(desk.commands.isEmpty)
        desk.run(3500)
        #expect(desk.commands.count == 1)
        guard case .speed(let speed)? = desk.commands.first else { Issue.record("no chase"); return }
        #expect(abs(speed - 1.125) < 0.01)
        desk.run(2000)
        #expect(desk.commands.last == .speed(1) && desk.commands.count == 2)
    }

    @Test func afterTwoMissesTheRoomWaits() {
        var desk = Desk { $0.position = 200; $0.speed = 4 }
        desk.player.speed = 4
        desk.seekTime = 1900
        desk.run(12_000)
        #expect(desk.published.contains { $0.wait == [1] && $0.change == [.wait] })
        #expect(desk.seeks <= 3, "two misses, then one while everybody waits")
        #expect(desk.published.last?.wait == [])
    }

    @Test func aCopyThatStartsLaterStandsAtZero() {
        var desk = Desk { $0.position = 0 }
        desk.player.position = 0
        desk.engine.offset = -3
        desk.tick()
        #expect(desk.commands == [.pause])
        desk.run(2900)
        #expect(desk.commands == [.pause] && desk.player.position == 0)
        desk.run(150)
        #expect(desk.commands == [.pause, .play])
    }

    @Test func whatThePlayerDoesByItselfIsTakenBack() {
        var desk = Desk()
        desk.run(1000)
        desk.player.paused = true
        desk.tick()
        #expect(desk.commands == [.play])
        desk.player.speed = 2
        desk.tick()
        #expect(desk.commands == [.play, .speed(1)])
        desk.player.position = 700
        desk.run(2000)
        #expect(desk.seeks == 1 && abs(desk.off) < 0.1)
        desk.player.media = WatchMedia(title: "Show", episode: 2)
        desk.run(100)
        #expect(desk.opens == [show] && desk.player.media == show)
        desk.run(5000)
        #expect(desk.published.isEmpty)
    }

    @Test func aCommandWithoutEffectIsGivenAgain() {
        var desk = Desk()
        desk.run(1000)
        desk.obeys = false
        desk.player.paused = true
        desk.run(900)
        #expect(desk.commands == [.play])
        desk.run(200)
        #expect(desk.commands.filter { $0 == .play }.count == 2)
    }

    @Test func aClosedPlayerIsLeftAlone() {
        var desk = Desk()
        desk.run(1000)
        desk.player = WatchSnapshot()
        desk.run(5000)
        #expect(desk.engine.mediaStatus == .other)
        #expect(desk.commands.isEmpty && desk.published.isEmpty)
    }

    @Test(arguments: [true, false]) func openingTheRoomsEpisodeIsTheWayBackIn(_ closed: Bool) {
        let second = WatchMedia(title: "Show", episode: 2)
        var desk = Desk { if !closed { $0.media = second } }
        if closed {
            desk.run(1000)
            desk.player = WatchSnapshot()
        } else {
            desk.obeys = false
            desk.run(100)
            desk.engine.missing = true
        }
        desk.run(3000)
        #expect(desk.engine.mediaStatus == (closed ? .other : .missing))
        let before = desk.opens.count
        desk.obeys = true
        desk.engine.act(.open(closed ? show : second, at: 0), desk.player, desk.time)
        desk.run(3000)
        #expect(desk.opens.count == before + 1 && desk.opens.last == (closed ? show : second))
        #expect(desk.engine.mediaStatus == .same && abs(desk.off) < 0.1)
        #expect(desk.published.isEmpty, "the room stays where it is")
    }

    /// The file has to end, once: then the app goes on to the next episode.
    private func expectOneEnd(_ desk: inout Desk, messages: Int = 0) {
        desk.run(5000)
        #expect(desk.commands.last == .play && desk.player.paused && desk.player.position == 1420)
        desk.commands = []
        desk.run(10_000)
        #expect(desk.commands.isEmpty && desk.published.count == messages)
    }

    @Test(arguments: [0.0, 2000]) func aSeekToTheEndPlaysItOut(_ seekTime: Double) {
        var desk = Desk()
        desk.run(1000)
        desk.seekTime = seekTime
        desk.engine.act(.seek(1419.5), desk.player, desk.time)
        expectOneEnd(&desk, messages: 1)
    }

    @Test func aPauseInTheLastSecondDoesNotKeepTheFileFromEnding() {
        var desk = Desk { $0.position = 1418 }
        desk.player.position = 1418
        desk.run(1300)
        desk.engine.act(.pause, desk.player, desk.time)
        desk.run(1000)
        #expect(desk.player.paused && desk.player.position < 1419.6)
        desk.engine.act(.play, desk.player, desk.time)
        expectOneEnd(&desk, messages: 2)
    }

    @Test func aWaitThatEndsInTheLastSecondLetsTheFileEnd() {
        var desk = Desk { $0.position = 1419.2; $0.wait = [2] }
        desk.player.position = 1419.2
        desk.run(500)
        let start = desk.now + 300
        desk.hear("ready", base: "first", [.wait]) { $0.wait = []; $0.at = start }
        expectOneEnd(&desk)
    }

    /// The end of their file would open the next episode for everybody.
    @Test func whoComesAfterTheEndIsNotMadeToPlay() {
        var desk = Desk { $0.position = 1475 }
        desk.player.position = 0
        desk.run(15_000)
        #expect(desk.player.paused && desk.player.position == 1419.5)
        #expect(!desk.commands.contains(.play) && desk.published.isEmpty)
    }

    @Test func theEndOfAShorterCopyIsNoBuffering() {
        var desk = Desk { $0.position = 1355 }
        (desk.player.position, desk.player.duration, desk.player.paused) = (1300, 1300, true)
        desk.run(100)
        desk.player.ready = false
        desk.run(10_000)
        #expect(desk.published.isEmpty && desk.engine.isReady)
        desk.hear("wait", base: "first", [.wait]) { $0.wait = [1] }
        desk.run(500)
        #expect(desk.published.map(\.wait) == [[]])
    }

    /// A player that goes on in spite of the pause would be off again at once.
    @Test func aStandingRoomIsSoughtOnlyOnceThePlayerIsPaused() {
        var desk = Desk { $0.position = 500; $0.paused = true }
        desk.obeys = false
        desk.run(5000)
        #expect(desk.seeks == 0 && desk.commands.count >= 4)
        desk.player.paused = true
        desk.tick()
        #expect(desk.seeks == 1)
    }

    @Test func anEpisodeStartsAtItsBeginningWhateverTheOffset() {
        var desk = Desk()
        desk.engine.offset = -5
        desk.engine.act(.open(WatchMedia(title: "Show", episode: 2), at: 0), desk.player, desk.time)
        desk.tick()
        #expect(desk.published.map(\.position) == [0])
    }

    @Test func aSeekIsScheduledAhead() {
        var desk = Desk()
        desk.run(1000)
        desk.engine.act(.seek(700), desk.player, desk.time)
        desk.tick()
        #expect(desk.published.count == 1 && (300...1000).contains((desk.published.first?.at ?? 0) - desk.now))
    }

    @Test func aLandingIsGivenTwoSecondsBeforeTheNextSeek() {
        var desk = Desk { $0.position = 200; $0.speed = 4 }
        desk.player.speed = 4
        desk.seekTime = 1900
        desk.run(2000)
        #expect(desk.seeks == 1 && !desk.player.seeking)
        desk.run(1900)
        #expect(desk.seeks == 1)
        desk.run(200)
        #expect(desk.seeks == 2)
    }

    /// Whoever has only just come in cannot clear out others yet, but "continue" has to get through.
    @Test func aLatecomerCanContinueWithoutSomeoneWhoLeft() {
        var desk = Desk(members: [1, 3]) { $0.wait = [2] }
        desk.run(500)
        desk.engine.act(.skipWaiting, desk.player, desk.time)
        desk.tick()
        #expect(desk.published.map(\.skip) == [[2]] && desk.published.first?.wait == [])
        guard let sent = desk.published.first else { return }
        desk.engine.receive(sent, now: desk.now)
        desk.run(1000)
        #expect(desk.published.count == 1 && !desk.player.paused)
    }

    @Test func aLatecomerClearsOutWhoLeftOnceSure() {
        var desk = Desk(members: [1, 3]) { $0.wait = [2] }
        desk.run(2900)
        #expect(desk.published.isEmpty && desk.engine.state?.wait == [2])
        desk.run(500)
        #expect(desk.published.map(\.wait) == [[]] && desk.published.first?.base == "first")
        guard let sent = desk.published.first else { return }
        desk.engine.receive(sent, now: desk.now)
        desk.run(3000)
        #expect(desk.published.count == 1 && !desk.player.paused)
    }

    /// The room may go to another episode and back before the next open is allowed.
    @Test(arguments: [true, false]) func whoHasNoCopyIsNotWaitedForWhenTheRoomComesBack(_ answeredBefore: Bool) {
        let fifth = WatchMedia(title: "Show", episode: 5)
        var desk = Desk { $0.media = fifth; $0.wait = [1, 2] }
        desk.player = WatchSnapshot()
        desk.obeys = false
        /// The app finds nothing to open. Returns the id of the message that takes this member out of `wait`.
        func answer(_ desk: inout Desk) -> String? {
            desk.engine.missing = true
            desk.run(600)
            guard let sent = desk.published.last else { return nil }
            desk.engine.receive(sent, now: desk.now)
            return sent.id
        }
        desk.run(100)
        let before = answeredBefore ? answer(&desk) : "first"
        desk.hear("four", base: before, [.media]) { $0.media = WatchMedia(title: "Show", episode: 4); $0.wait = [1, 2] }
        desk.run(50)
        desk.hear("five", base: "four", [.media]) { $0.media = fifth; $0.wait = [1, 2] }
        desk.run(answeredBefore ? 1500 : 50)
        #expect(desk.opens == (answeredBefore ? [fifth, fifth] : [fifth]))
        let after = answer(&desk)
        #expect(desk.engine.mediaStatus == .missing && desk.engine.state?.wait == [2])
        desk.hear("on", base: after, [.wait]) { $0.wait = [] }
        desk.run(5000)
        #expect(desk.engine.waitingSince == nil && desk.engine.state?.runs(at: desk.now) == true)
        #expect(desk.opens.count == (answeredBefore ? 2 : 1) && desk.published.count == (answeredBefore ? 2 : 1))
    }

    /// The app gives up loading as soon as the room is at another episode, and the open for that one was held back.
    @Test(arguments: [true, false]) func aLoadDroppedOnTheWayIsAskedForAgain(_ showsAnotherFile: Bool) {
        let second = WatchMedia(title: "Show", episode: 2)
        var desk = Desk { $0.media = second; $0.wait = [1] }
        if !showsAnotherFile { desk.player = WatchSnapshot() }
        desk.obeys = false
        desk.run(300)
        desk.hear("three", base: "first", [.media]) { $0.media = WatchMedia(title: "Show", episode: 3); $0.wait = [1] }
        desk.run(200)
        desk.hear("two", base: "three", [.media]) { $0.media = second; $0.wait = [1] }
        #expect(desk.opens == [second])
        desk.obeys = true
        desk.run(3000)
        #expect(desk.opens == [second, second] && desk.player.media == second)
        #expect(desk.engine.state?.wait == [] && !desk.player.paused && abs(desk.off) < 0.1)
    }

    @Test func anEpisodeStillShownIsNotOpenedAgainOnTheWayBack() {
        let second = WatchMedia(title: "Show", episode: 2)
        var desk = Desk { $0.media = second }
        desk.player = WatchSnapshot()
        desk.run(200)
        desk.hear("three", base: "first", [.media]) { $0.media = WatchMedia(title: "Show", episode: 3) }
        desk.run(200)
        desk.hear("two", base: "three", [.media]) { $0.media = second }
        desk.run(5000)
        #expect(desk.opens == [second] && desk.player.media == second)
    }

    /// It is still loading when the room takes it over.
    @Test func whatWasOpenedBeforeTheRoomAnsweredIsNotOpenedTwice() {
        let second = WatchMedia(title: "Show", episode: 2)
        var desk = Desk()
        desk.engine = WatchEngine(makeID: { UUID().uuidString })
        desk.player = WatchSnapshot()
        desk.obeys = false
        desk.engine.act(.open(second, at: 0), desk.player, WatchTime(local: desk.local, server: nil))
        desk.engine.welcome(seat: 1, members: [1], last: nil)
        desk.run(3000)
        #expect(desk.opens == [second] && desk.published.map(\.media) == [second])
    }

    /// Any command would take the player out of its end, and the app waits for everybody's.
    @Test func whoHasPlayedOutIsLeftAloneUntilTheRoomComesBack() {
        var desk = Desk { $0.position = 1418 }
        desk.player.position = 1418
        desk.run(3000)
        #expect(desk.player.paused && desk.player.position == 1420)
        desk.commands = []
        desk.hear("wait", base: "first", [.wait]) { $0.wait = [2] }
        desk.run(3000)
        desk.hear("ready", base: "wait", [.wait]) { $0.wait = [] }
        desk.run(5000)
        #expect(desk.commands.isEmpty && desk.published.isEmpty && desk.player.position == 1420)
        desk.hear("back", base: "ready", [.position]) { $0.position = 600 }
        desk.run(3000)
        #expect(desk.seeks == 1 && !desk.player.paused && abs(desk.off) < 0.1)
    }

    @Test func aPauseJustBeforeTheEndIsAPause() {
        var desk = Desk { $0.position = 1418 }
        desk.player.position = 1418
        desk.run(1700)
        desk.engine.act(.pause, desk.player, desk.time)
        desk.run(5000)
        #expect(desk.commands.contains(.pause) && !desk.commands.contains(.play))
        #expect(desk.player.paused && desk.player.position < 1419.8)
    }

    /// Aroha's player would start again from 0:00.
    @Test func playIsNeverGivenAtTheEnd() {
        var desk = Desk { $0.position = 1418 }
        desk.player.position = 1418
        desk.run(1200)
        desk.player.paused = true
        desk.run(5000)
        desk.player.position = 1420
        desk.run(5000)
        #expect(desk.commands.isEmpty)
        desk.seekTime = 400
        desk.hear("back", base: "first", [.position]) { $0.position = 600 }
        desk.run(400)
        #expect(desk.commands.count == 1 && desk.seeks == 1)
        desk.run(2000)
        #expect(desk.commands.last == .play && desk.commands.count == 2 && abs(desk.off) < 0.1)
    }

    @Test func aShorterCopyStandsAtItsEnd() {
        var desk = Desk { $0.position = 1355 }
        desk.player.duration = 1300
        desk.run(1000)
        #expect(desk.player.paused && desk.player.position == 1299.5)
        desk.run(5000)
        #expect(desk.seeks == 1)
        desk.hear("back", base: "first", [.position]) { $0.position = 600 }
        desk.run(3000)
        #expect(!desk.player.paused && abs(desk.off) < 0.1)
        #expect(desk.published.isEmpty)
    }

    @Test(arguments: [true, false]) func aPlayerThatNeverGetsThereStopsTheRoomOnce(_ lands: Bool) {
        var desk = Desk { $0.position = 500 }
        desk.reaches = lands
        desk.landsShort = 5
        desk.run(60_000)
        #expect(desk.published.filter { $0.wait == [1] }.count == 1)
        #expect(desk.engine.state?.wait == [])
    }

    @Test func whoLandsAheadStandsStill() {
        var desk = Desk { $0.position = 500 }
        desk.seekTime = 500
        desk.landsShort = -0.5
        desk.run(700)
        #expect(desk.player.paused && desk.off > 0.1)
        desk.run(2000)
        #expect(desk.commands.dropFirst() == [.pause, .play] && abs(desk.off) < 0.1)
    }

    @Test func opensAreASecondApart() {
        var desk = Desk()
        desk.run(2000)
        for number in 2...13 {
            desk.hear("\(number)", base: nil, [.media]) { $0.media = WatchMedia(title: "Show", episode: number) }
            desk.run(150)
        }
        desk.run(2000)
        #expect(desk.opens.count == 3 && desk.opens.last?.episode == 13)
    }

    @Test func aLengthKnownLaterIsTheSameEpisode() {
        var desk = Desk { $0.media = WatchMedia(title: "Show", episode: 1) }
        desk.player.media = WatchMedia(title: "Show", episode: 1, duration: 1420)
        desk.engine.act(.open(desk.player.media!, at: 0), desk.player, desk.time)
        desk.run(1000)
        #expect(desk.commands.isEmpty && desk.published.isEmpty)
    }

    @Test func anEpisodeChangeWaitsForEveryone() {
        var desk = Desk()
        desk.engine.act(.open(WatchMedia(title: "Show", episode: 2), at: 0), desk.player, desk.time)
        desk.tick()
        #expect(desk.published.map(\.wait) == [[1, 2]])
    }

    @Test func bufferingForTwoSecondsStopsTheRoom() {
        var desk = Desk()
        desk.run(1000)
        desk.player.ready = false
        desk.run(1900)
        #expect(desk.published.isEmpty)
        desk.run(300)
        #expect(desk.published.map(\.wait) == [[1]])
    }

    @Test func anUnreadableMessageIsFollowedByOneRepair() {
        var desk = Desk()
        desk.run(4000)
        desk.engine.keptWasReplaced()
        desk.run(1200)
        #expect(desk.published.isEmpty, "its author goes first")
        desk.run(200)
        #expect(desk.published.map(\.change) == [[]])
        guard !desk.published.isEmpty else { return }
        desk.engine.receive(desk.published[0], now: desk.now)
        desk.run(5000)
        #expect(desk.published.count == 1)
        for _ in 0..<40 {
            desk.engine.keptWasReplaced()
            desk.run(50)
            desk.engine.receive(desk.published.last!, now: desk.now)
        }
        #expect(desk.published.count <= 6)
    }

    @Test func anUnansweredOpenIsRepeated() {
        var desk = Desk { $0.media = WatchMedia(title: "Show", episode: 2) }
        desk.obeys = false
        desk.run(9000)
        #expect(desk.opens.count == 1)
        desk.run(2000)
        #expect(desk.opens.count == 2)
    }

    /// The answer about one episode may come when the room is already at the next, also by way of the one still shown.
    @Test(arguments: [true, false]) func aLateMissingSaysNothingAboutTheNextEpisode(_ byWayOfTheShownOne: Bool) {
        var desk = Desk()
        desk.obeys = false
        desk.run(100)
        desk.hear("two", base: "first", [.media]) { $0.media = WatchMedia(title: "Show", episode: 2) }
        desk.run(50)
        if byWayOfTheShownOne {
            desk.hear("back", base: "two", [.media]) { $0.media = show }
            desk.run(50)
        }
        desk.hear("three", base: byWayOfTheShownOne ? "back" : "two", [.media]) { $0.media = WatchMedia(title: "Show", episode: 3) }
        desk.run(50)
        desk.engine.missing = true
        desk.run(1500)
        #expect(!desk.engine.missing && desk.opens.last?.episode == 3)
    }

    @Test func newMessagesDoNotPutOffARepair() {
        var desk = Desk()
        desk.run(4000)
        for number in 0..<4 {
            desk.hear("\(number)", base: nil, [.position]) { $0.speed = 2 }
            desk.run(500)
        }
        #expect(desk.published.first?.change == [] && desk.published.first?.speed == 1)
    }

    @Test func aChaseIsPlannedAgainWhenTheRoomMoves() {
        var desk = Desk { $0.position = 100.5 }
        desk.run(1000)
        desk.hear("nudge", base: "first", [.position]) { $0.position += 0.4 }
        desk.run(600)
        guard case .speed(let speed)? = desk.commands.last else { Issue.record("no chase"); return }
        #expect(speed > 1.16)
    }

    @Test func theOwnChangeStaysUntilItsEcho() {
        var desk = Desk()
        desk.run(4000)
        desk.engine.act(.pause, desk.player, desk.time)
        desk.tick()
        desk.hear("other", base: "first", [.speed]) { $0.speed = 2; $0.paused = false }
        #expect(desk.engine.state?.paused == true && desk.engine.state?.speed == 2)
    }

    @Test func whatTheOthersSeeOfABufferingMember() {
        var desk = Desk()
        desk.run(1000)
        #expect(desk.engine.isReady && desk.engine.waitingSince == nil)
        desk.player.ready = false
        desk.run(1500)
        #expect(!desk.engine.isReady && desk.engine.waitingSince == nil)
        desk.run(1000)
        #expect(desk.engine.waitingSince.map { (0..<1000).contains(desk.local - $0) } == true)
        desk.player.ready = true
        desk.run(1000)
        #expect(desk.engine.isReady && desk.engine.waitingSince == nil)
    }

    @Test func skippedMembersAreNotWaitedForAgain() {
        var desk = Desk { $0.wait = [1] }
        desk.player.ready = false
        desk.run(3000)
        desk.engine.act(.skipWaiting, desk.player, desk.time)
        desk.run(5000)
        #expect(desk.published.last?.wait == [] && desk.published.last?.skip == [1])
        desk.player.ready = true
        desk.run(2500)
        #expect(desk.published.last?.skip == [])
        desk.player.ready = false
        desk.run(2500)
        #expect(desk.published.last?.wait == [1])
    }

    @Test func aClearedServerGetsTheStateBack() {
        var desk = Desk()
        desk.run(500)
        desk.engine.disconnected()
        desk.engine.act(.pause, desk.player, desk.time)
        #expect(desk.engine.welcome(seat: 3, members: [3], last: nil) == false)
        desk.tick()
        #expect(desk.published.first?.change == [.paused] && desk.published.first?.paused == true)
    }

    @Test func anEmptiedServerGetsTheStateBackWithoutAnyOperation() {
        var desk = Desk()
        desk.run(500)
        desk.engine.disconnected()
        #expect(desk.engine.welcome(seat: 1, members: [1], last: nil) == false)
        desk.tick()
        #expect(desk.published.map(\.change) == [[]] && desk.published.first?.media == show)
    }

    /// It may have arrived, and the others may have gone on since.
    @Test func withOthersThereASentSeekIsReportedAndNotSentAgain() {
        var desk = Desk()
        desk.run(4000)
        desk.engine.act(.seek(500), desk.player, desk.time)
        desk.tick()
        desk.engine.disconnected()
        #expect(desk.engine.welcome(seat: 1, members: [1, 2], last: nil) == true)
        desk.run(1000)
        #expect(desk.published.count > 1 && desk.published.dropFirst().allSatisfy { !$0.change.contains(.position) })
    }

    @Test func whatDidNotArriveIsReported() {
        var desk = Desk()
        desk.run(500)
        desk.engine.act(.pause, desk.player, desk.time)
        desk.tick()
        let sent = desk.published[0]
        var copy = desk.engine
        desk.engine.disconnected()
        #expect(desk.engine.welcome(seat: 1, members: [1, 2], last: sent) == false)
        copy.disconnected()
        let other = WatchRoomState(seat: 2, id: "other", media: show, position: 1, at: desk.now)
        #expect(copy.welcome(seat: 1, members: [1, 2], last: other) == true)
        copy.disconnected()
        copy.act(.pause, desk.player, WatchTime(local: desk.local, server: nil))
        #expect(copy.welcome(seat: 1, members: [1], last: nil) == true, "without the server's time it only concerned the player")
    }

    /// The server's copy may lack something until it is repaired, so who has nothing else claims no base.
    @Test func latecomersDoNotClaimToKnowEverything() {
        var desk = Desk()
        desk.engine.act(.speed(1.5), desk.player, desk.time)
        desk.tick()
        #expect(desk.published.last?.base == nil)
        desk.engine.receive(desk.published[0], now: desk.now)
        desk.hear("based", base: desk.published[0].id, [.paused]) { $0.paused = true }
        desk.run(300)
        desk.engine.act(.play, desk.player, desk.time)
        desk.tick()
        #expect(desk.published.last?.base == "based")
    }

    @Test func numbersFromTheAppCannotPoisonTheRoom() {
        var desk = Desk()
        for action in [WatchAction.seek(.nan), .seek(.infinity), .speed(.infinity), .open(WatchMedia(title: "x"), at: .infinity)] {
            desk.engine.act(action, desk.player, desk.time)
        }
        desk.engine.offset = .nan
        desk.run(1000)
        #expect(desk.published.isEmpty && desk.engine.offset == 0)
    }
}
