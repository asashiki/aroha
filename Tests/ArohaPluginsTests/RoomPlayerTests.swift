import Foundation
import Testing
@testable import ArohaCore
@testable import ArohaPlayer
@testable import ArohaPlugins
@testable import ArohaTogether

/// Files "Show - 01.mkv" and so on: a minute of silence that mpv really plays, without a window and without sound.
@MainActor enum TestFilms {
    static let folder: URL = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-together-films", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    static func file(_ episode: Int) -> URL {
        let url = folder.appendingPathComponent("Show - 0\(episode).mkv")
        guard !FileManager.default.fileExists(atPath: url.path) else { return url }
        let seconds = 60, rate = 8000, bytes = UInt32(seconds * rate)
        func number<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var data = Data("RIFF".utf8)
        data += number(36 + bytes)
        data += Data("WAVEfmt ".utf8)
        data += number(UInt32(16))
        for value in [UInt16(1), 1] { data += number(value) }
        for value in [UInt32(rate), UInt32(rate)] { data += number(value) }
        for value in [UInt16(1), 8] { data += number(value) }
        data += Data("data".utf8)
        data += number(bytes)
        data += Data(repeating: 128, count: Int(bytes))
        try? data.write(to: url)
        return url
    }

    static func rehearse() {
        PlayerModel.isRehearsal = true
        PlayerModel.engineOptionOverrides = ["vo": "null", "ao": "null"]
    }
}

func episode(_ number: Int) -> WatchMedia { WatchMedia(title: "Show", episode: number) }

/// This Mac in a room, with the app's own player.
@MainActor private final class Stage {
    let server = TestRoom()
    let clock = TestClock()
    let model = PlayerModel.shared
    let player = RoomPlayer()
    let party: WatchParty
    var searched: [WatchMedia] = []
    var speeds: [Double] = []
    private var observer: UUID?

    init() {
        TestFilms.rehearse()
        model.stop()
        party = server.party("me", player, clock: clock)
        player.party = party
        player.describeFile = { TogetherMatch.media(forFile: $0) }
        player.find = { [unowned self] in searched.append($0) }
        observer = model.addObserver { [weak self] in if case .speedChanged(let speed) = $0 { self?.speeds.append(speed) } }
    }

    /// The room is at episode 1, paused at 100 s, and the player only pretends: whatever it is told changes nothing.
    /// `length`: what whoever opened it knows of its length.
    static func pretending(length: Double? = nil, at position: Double = 100) async -> Stage {
        let stage = Stage(), model = stage.model
        stage.player.describeFile = { _ in WatchMedia(title: "Show", episode: 1, duration: length) }
        model.request = PlaybackRequest(url: URL(fileURLWithPath: "/nowhere/Show - 01.mkv"), title: "Show")
        model.session.started = true
        model.session.pendingProperties = []
        model.phase = .paused
        model.isPaused = true
        model.duration = 1400
        model.position = position
        await stage.enter()
        return stage
    }

    /// The same with a film that really plays.
    static func playing() async -> Stage {
        let stage = Stage()
        PlaybackLauncher.shared.playFile(TestFilms.file(1))
        #expect(await TestRoom.until(20) { stage.model.session.started })
        await stage.enter()
        return stage
    }

    /// The same from a server with three episodes.
    static func serving() async throws -> (stage: Stage, server: TestServer) {
        let stage = Stage(), server = TestServer(episodes: 3), launcher = PlaybackLauncher.shared
        launcher.standIn = .init(client: server, works: WorkStore(fileURL: nil))
        try await launcher.play(server.shelf[0])
        #expect(await TestRoom.until(20) { stage.model.session.started && launcher.queue.count == 3 })
        await stage.enter()
        return (stage, server)
    }

    /// A film that has played out, without a room.
    static func over() async -> Stage {
        let stage = Stage(), model = stage.model
        PlaybackLauncher.shared.playFile(TestFilms.file(1))
        #expect(await TestRoom.until(20) { model.session.started })
        model.seek(to: 59)
        #expect(await TestRoom.until(10) { model.phase == .ended && model.isPaused })
        return stage
    }

    /// The room plays the last moment of this copy, which then ends.
    func end() async {
        party.act(.play)
        #expect(await TestRoom.until { (self.party.position ?? 0) > 1399.65 })
        model.position = 1400
        model.phase = .ended
    }

    /// A second member with the room's episode, as far as this Mac has heard.
    func company() async -> TestFriend {
        let friend = TestFriend("friend", in: server)
        #expect(await TestRoom.until {
            friend.party.state?.wait == [] && self.party.members.contains { !$0.isMe && $0.media == .same }
        })
        return friend
    }

    /// For a test that sets up its player itself.
    func enterAfterSetup() async { await enter() }

    private func enter() async {
        player.attach()
        party.join()
        player.share()
        #expect(await TestRoom.until { self.party.state?.wait == [] && self.server.operations.count == 1 })
    }

    /// For the message of an expectation that fails.
    var now: String {
        let session = model.session, state = party.state
        return "phase \(model.phase), paused \(model.isPaused), ended \(session.eof), at \(model.livePosition) of \(model.duration), "
            + "seeking \(session.seekTarget.map { "\($0)" } ?? "no"), next \(model.episodeAction != nil) \(model.episodeActionProgress); "
            + "room at \(party.position.map { "\($0)" } ?? "?"), paused \(state?.paused == true), waits for \(state?.wait ?? [])"
    }

    func close() {
        party.leave()
        player.detach()
        // Its last report still goes to the stand-in, not to the user's records.
        model.stop()
        PlaybackLauncher.shared.standIn = nil
        if let observer { model.removeObserver(observer) }
    }
}

extension SharedPlayerTests {
    @MainActor @Suite struct RoomPlayerTests {
        // MARK: What the viewer does

        @Test func everythingTheViewerDoesIsOneOperation() async {
            let stage = await Stage.pretending(), model = stage.model
            defer { stage.close() }
            // Paused at 100 s, speed 1; each step starts from what the one before has left.
            let steps: [(String, () -> Void, (WatchRoomState) -> Bool)] = [
                ("play", { model.play() }, { !$0.paused }),
                ("pause", { model.pause() }, { $0.paused }),
                ("togglePause", { model.togglePause() }, { !$0.paused }),
                ("set pause", { model.setProperty("pause", "yes") }, { $0.paused }),
                ("cycle pause", { model.command(["cycle", "pause"]) }, { !$0.paused }),
                ("CYCLE pause", { model.command(["CYCLE", "pause", "up"]) }, { $0.paused }),
                ("seek(to:)", { model.seek(to: 200) }, { abs($0.position - 200) < 0.01 }),
                ("seek(by:)", { model.seek(by: -10) }, { abs($0.position - 190) < 0.01 }),
                ("seek 5", { model.command(["seek", "5"]) }, { abs($0.position - 195) < 0.01 }),
                ("no-osd seek", { model.command(["no-osd", "seek", "5", "relative+exact"]) }, { abs($0.position - 200) < 0.01 }),
                ("seek absolute", { model.command(["seek", "300", "absolute", "exact"]) }, { abs($0.position - 300) < 0.01 }),
                ("seek percent", { model.command(["seek", "50", "absolute-percent"]) }, { abs($0.position - 700) < 0.01 }),
                ("setSpeed", { model.setSpeed(1.5) }, { $0.speed == 1.5 }),
                ("set speed", { model.setProperty("speed", "2") }, { $0.speed == 2 }),
                ("add speed", { model.command(["add", "speed", "-0.5"]) }, { $0.speed == 1.5 }),
            ]
            for (name, act, isRight) in steps {
                // From here, so that a step which fails does not take the next ones with it.
                let before = stage.server.operations.count
                act()
                #expect(await TestRoom.until { stage.server.operations.count > before }, "\(name): nothing arrived")
                // Long enough for a second one.
                try? await Task.sleep(for: .milliseconds(60))
                let new = stage.server.operations.dropFirst(before)
                #expect(new.count == 1 && new.allSatisfy(isRight), "\(name): \(new.map { "\($0.change) \($0.position) \($0.speed) \($0.paused)" })")
            }
            // Nothing comes late, and nothing went past the room.
            let all = stage.server.operations.count
            try? await Task.sleep(for: .milliseconds(600))
            #expect(stage.server.operations.count == all)
            #expect(model.session.pendingProperties.isEmpty)
        }

        @Test func pressesInARowAddUp() async {
            let stage = await Stage.pretending()
            defer { stage.close() }
            for _ in 0..<5 { stage.model.seek(by: 10) }
            #expect(stage.model.position == 150)
            #expect(await TestRoom.until { abs((stage.server.operations.last?.position ?? 0) - 150) < 0.01 })
            stage.model.seek(by: 100_000)
            #expect(stage.model.position == 1399.5)
        }

        @Test func pressingBackAfterTheEndGoesBackFromTheEnd() async {
            let stage = await Stage.pretending()
            defer { stage.close() }
            stage.party.act(.seek(5000))
            stage.model.seek(by: -10)
            #expect(stage.model.position == 1390)
        }

        @Test func afterSleepTheButtonsBelongToThisPlayer() async {
            let stage = await Stage.pretending(), model = stage.model
            defer { stage.close() }
            model.play()
            #expect(!model.showsPlay)
            // Awake again, and no network yet.
            stage.server.setClosed(true)
            stage.server.cut(1)
            stage.clock.ahead = 6000
            #expect(await TestRoom.until { stage.party.position == nil })
            #expect(stage.party.state?.paused == false && model.showsPlay)
            model.isPaused = false
            #expect(!model.showsPlay)
        }

        @Test func whoSeesOnlyAnErrorPausesNobody() async {
            let stage = await Stage.pretending(), model = stage.model
            defer { stage.close() }
            model.phase = .failed("")
            model.togglePause()
            model.setSpeed(2)
            try? await Task.sleep(for: .milliseconds(400))
            #expect(stage.server.operations.count == 1)
        }

        @Test func whatOnlyConcernsThisPlayerStaysHere() async {
            let stage = await Stage.pretending(), model = stage.model
            defer { stage.close() }
            model.setProperty("sub-delay", "0.5")
            model.setProperty("volume", "50")
            #expect(model.session.pendingProperties.map(\.0) == ["sub-delay", "volume"])
            // Drawing the picture again is no seek, and nobody may loop alone.
            model.command(["seek", "0", "relative+exact"])
            model.setProperty("ab-loop-a", "5")
            model.setProperty("loop-file", "inf")
            try? await Task.sleep(for: .milliseconds(400))
            #expect(stage.server.operations.count == 1)
            #expect(model.session.pendingProperties.count == 2)
        }

        @Test func aloneNothingChanges() {
            let model = PlayerModel.shared
            TestFilms.rehearse()
            model.stop()
            #expect(model.room == nil)
            model.session.pendingProperties = []
            model.setProperty("speed", "2")
            model.setProperty("loop-file", "inf")
            #expect(model.session.pendingProperties.map(\.0) == ["speed", "loop-file"])
            model.session.pendingProperties = []
        }

        @Test func commandsAreUnderstood() {
            func parse(_ words: String...) -> ViewerCommand? { ViewerCommand(words, speed: 1, position: 100, duration: 1000) }
            #expect(parse("seek", "-10") == .seekBy(-10))
            #expect(parse("seek", "-10", "absolute") == .seek(990))
            #expect(parse("seek", "10", "relative-percent") == .seekBy(100))
            #expect(parse("osd-msg", "async", "seek", "10") == .seekBy(10))
            #expect(parse("set", "pause", "no") == .pause(false))
            #expect(parse("add", "time-pos", "5") == .seekBy(5))
            #expect(parse("multiply", "speed", "1.5") == .speed(1.5))
            #expect(parse("ab-loop") == .refused)
            #expect(parse("show-text", "pause") == nil)
            #expect(parse("cycle", "sid") == nil)
            #expect(parse("seek") == nil)
        }

        // MARK: Speed

        @Test func catchingUpIsNobodysSpeed() async {
            let stage = await Stage.pretending(), model = stage.model
            defer { stage.close() }
            for rate in [1.05, 1.25, 1, 0.95, 1] {
                stage.player.perform(.speed(rate))
                #expect(model.playbackRate == rate && model.speed == 1)
                // mpv answers later.
                model.handle(.properties(["speed": MpvValue(double: rate)]))
                #expect(model.speed == 1)
            }
            #expect(stage.speeds.isEmpty)

            let friend = TestFriend("friend", in: stage.server)
            #expect(await TestRoom.until { friend.party.state?.wait == [] })
            friend.party.act(.speed(1.5))
            #expect(await TestRoom.until { model.speed == 1.5 && model.playbackRate == 1.5 })
            stage.player.perform(.speed(1.6))
            #expect(model.speed == 1.5 && stage.speeds == [1.5])
            friend.party.leave()
        }

        @Test func whatPlaysBesidesTheRoomRunsAtTheViewersSpeed() async {
            let stage = await Stage.pretending(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server)
            #expect(await TestRoom.until { friend.party.state?.wait == [] })
            stage.player.perform(.speed(1.15))
            #expect(model.playbackRate == 1.15)
            friend.party.act(.open(episode(2), at: 0))
            #expect(await TestRoom.until { stage.searched == [episode(2)] })
            model.handle(.properties(["pause": MpvValue(flag: true)]))
            #expect(model.playbackRate == 1 && model.speed == 1)
            friend.party.leave()
        }

        @Test func afterTheRoomTheSpeedIsTheViewers() async {
            let stage = await Stage.pretending(), model = stage.model
            stage.player.perform(.speed(1.1))
            stage.party.leave()
            stage.player.detach()
            // The room's last word may still be on its way back from mpv.
            model.handle(.properties(["speed": MpvValue(double: 1.1)]))
            #expect(model.speed == 1 && stage.speeds.isEmpty)
            model.handle(.properties(["speed": MpvValue(double: 1)]))
            #expect(model.speed == 1 && model.playbackRate == 1)
            stage.close()
        }

        // MARK: What the room is told

        @Test func theEndIsWhereTheFilmEnded() async {
            let stage = await Stage.pretending(), model = stage.model
            defer { stage.close() }
            #expect(stage.player.watchSnapshot.duration == 1400)
            // The container claims two seconds more than there are.
            model.position = 1398
            model.phase = .ended
            #expect(stage.player.watchSnapshot.duration == 1398)
            #expect(stage.player.watchSnapshot.speed == 1)
        }

        // MARK: The next episode

        /// My copy ends at 1400 s, a friend's at 1403. Once the room knows the longer length, once only the shorter one.
        @Test(arguments: [1403.0, 1400])
        func theNextEpisodeCutsNobodyOff(_ known: Double) async {
            let stage = await Stage.pretending(length: known, at: 1399.6), model = stage.model
            defer { stage.close() }
            let friend = await stage.company()
            await stage.end()
            var went: Double?
            stage.player.whenOver { model.scheduleNext(nil) { went = stage.party.position } }
            #expect(await TestRoom.until(12) { went != nil })
            #expect((went ?? 0) >= 1403)
            friend.party.leave()
        }

        @Test func whoeverLeavesIsNotWaitedFor() async {
            let stage = await Stage.pretending(length: 1500, at: 1399.6)
            defer { stage.close() }
            let friend = await stage.company()
            await stage.end()
            var went = false
            stage.player.whenOver { went = true }
            try? await Task.sleep(for: .milliseconds(500))
            #expect(!went)
            friend.party.leave()
            #expect(await TestRoom.until { went })
        }

        @Test func theLatestEndIsWaitedFor() {
            func end(own: Double = 1400, room: Double? = 1400, _ others: Double?...) -> Double {
                RoomPlayer.latestEnd(own: own, room: room, others: others)
            }
            // Alone, the own end is enough.
            #expect(end(room: 1500) == 1400)
            #expect(end(1420) == 1420)
            // A friend without a status yet: the room's duration is waited for.
            #expect(end(room: 1500, nil) == 1500)
            // So it is for a friend whose copy is shorter.
            #expect(end(room: 1500, 1300) == 1500)
            #expect(end(1300) == 1400)
            // Ten minutes more is another cut, but the own end always counts.
            #expect(end(2000) == 1580)
            #expect(end(own: 2000, nil) == 2000)
            // The room knows no length: the own end stands for it.
            #expect(end(room: nil, nil) == 1400)
            #expect(end(room: nil, 2000) == 1580)
        }

        @Test func aLongerCopyIsWaitedFor() async {
            // The room knows only my length; the friend's copy is 3 s longer.
            let stage = await Stage.pretending(length: 1400, at: 1399.6)
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 1403)
            #expect(await TestRoom.until {
                friend.party.state?.wait == [] && stage.party.members.contains { !$0.isMe && $0.end == 1403 }
            })
            await stage.end()
            var went: Double?
            // Without the countdown, whose 4 s would cover the difference.
            stage.player.whenOver { went = stage.party.position }
            #expect(await TestRoom.until(12) { went != nil })
            #expect((went ?? 0) >= 1402.8)
            friend.party.leave()
        }

        @Test func whoeverClosedThePlayerIsNotWaitedFor() async {
            let stage = await Stage.pretending(length: 1500, at: 1399.6)
            defer { stage.close() }
            let friend = await stage.company()
            await stage.end()
            var went = false
            stage.player.whenOver { went = true }
            try? await Task.sleep(for: .milliseconds(500))
            #expect(!went)
            friend.close()
            #expect(await TestRoom.until { went })
        }

        @Test func spaceAfterMyEndPausesAFriendsLongerEnding() async {
            let stage = await Stage.pretending(length: 1400, at: 1399.6), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 1500)
            #expect(await TestRoom.until { stage.party.members.contains { !$0.isMe && $0.end == 1500 } })
            await stage.end()
            var went = false
            stage.player.whenOver { went = true }
            #expect(!model.showsPlay)
            model.togglePause()
            #expect(await TestRoom.until { stage.party.state?.paused == true })
            #expect(model.showsPlay)
            model.togglePause()
            #expect(await TestRoom.until { stage.party.state?.paused == false })
            #expect((stage.party.position ?? 0) > 1399 && !went)
            friend.party.leave()
        }

        @Test func goingBackDuringTheCountdownCallsItOff() async {
            let stage = await Stage.pretending(length: 1400, at: 1399.6), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 1403)
            #expect(await TestRoom.until { stage.party.members.contains { !$0.isMe && $0.end == 1403 } })
            await stage.end()
            var went: Double?
            stage.player.whenOver { model.scheduleNext(nil) { went = stage.party.position } }
            #expect(await TestRoom.until(8) { model.episodeAction != nil })
            // Still behind my own end, not yet behind the friend's.
            friend.party.act(.seek(1401))
            #expect(await TestRoom.until { model.episodeAction == nil })
            #expect(went == nil)
            #expect(await TestRoom.until(12) { went != nil })
            #expect((went ?? 0) >= 1402.8)
            friend.party.leave()
        }

        @Test func aLateAnswerOpensNothingAfterGoingBack() async throws {
            let (stage, server) = try await Stage.serving(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 60)
            #expect(await TestRoom.until(10) { friend.media == episode(1) && !friend.isPaused })
            model.seek(to: 59)
            #expect(await TestRoom.until(10) { model.episodeAction != nil })
            server.isSlow = true
            #expect(await TestRoom.until(10) { PlaybackLauncher.shared.isResolving })
            friend.party.act(.seek(30))
            #expect(await TestRoom.until(10) { model.phase != .ended })
            server.isSlow = false
            #expect(await TestRoom.until { !PlaybackLauncher.shared.isResolving })
            try? await Task.sleep(for: .milliseconds(500))
            #expect(model.request?.item == server.shelf[0])
            #expect(stage.server.operations.filter { $0.change.contains(.media) }.map(\.media) == [episode(1)])
            friend.party.leave()
        }

        @Test func cancellingTheNextEpisodePausesEveryone() async throws {
            let (stage, server) = try await Stage.serving(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 60)
            #expect(await TestRoom.until(10) { friend.media == episode(1) && !friend.isPaused })
            model.seek(to: 59)
            #expect(await TestRoom.until(10) { model.episodeAction != nil })
            model.cancelEpisodeAction()
            #expect(await TestRoom.until { friend.party.state?.paused == true })
            try? await Task.sleep(for: .seconds(5))
            #expect(model.request?.item == server.shelf[0])
            friend.party.leave()
        }

        @Test func stoppingMusicKeepsTheRoomsEpisodeComing() async throws {
            let (stage, server) = try await Stage.serving(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 60)
            #expect(await TestRoom.until(10) { friend.media == episode(1) })
            model.request = PlaybackRequest(url: URL(fileURLWithPath: "/nowhere/song.mp3"), title: "song")
            server.isSlow = true
            friend.party.act(.open(episode(2), at: 0))
            #expect(await TestRoom.until { PlaybackLauncher.shared.isResolving })
            model.stop()
            server.isSlow = false
            #expect(await TestRoom.until(20) { model.request?.item == server.shelf[1] && model.session.started })
            friend.party.leave()
        }

        @Test func anotherCopyOfTheEpisodeOnScreenLoads() async throws {
            let stage = await Stage.playing(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server)
            #expect(await TestRoom.until(10) { friend.media == episode(1) })
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let other = folder.appendingPathComponent("Show - 01.mkv")
            try FileManager.default.copyItem(at: TestFilms.file(1), to: other)
            PlaybackLauncher.shared.playFile(other)
            #expect(await TestRoom.until(10) { model.request?.url == other && model.session.started })
            let token = model.session.loadToken
            PlaybackLauncher.shared.playFile(other)
            try? await Task.sleep(for: .milliseconds(500))
            #expect(model.session.loadToken == token)
            friend.party.leave()
        }

        // MARK: The end of the film

        /// mpv pauses at its end by itself, but only once the last sound has been heard. `paused`: after that.
        @Test(arguments: [false, true]) func aPulledBackEndIsFollowedOnce(paused: Bool) async throws {
            let (stage, server) = try await Stage.serving(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 60)
            #expect(await TestRoom.until(10) { friend.media == episode(1) && !friend.isPaused })
            model.seek(to: 59)
            #expect(await TestRoom.until(10) { model.episodeActionProgress > 0 && (model.isPaused || !paused) })
            // Not to before the last second: no way back.
            stage.player.perform(.seek(model.duration - 0.8))
            #expect(model.phase == .ended)
            // Pulled back all the same, the end comes a second time.
            model._seek(to: 59.5, relative: false)
            model._setPaused(false)
            #expect(await TestRoom.until(20) { model.request?.item == server.shelf[1] && model.session.started }, "\(stage.now)")
            try? await Task.sleep(for: .seconds(5))
            #expect(PlaybackLauncher.shared.queueIndex == 1)
            #expect(stage.server.operations.filter { $0.change.contains(.media) }.map(\.media) == [episode(1), episode(2)])
            friend.party.leave()
        }

        /// Resuming at the end is no use, mpv pauses there again at once: it has to hear of the way back first.
        @Test func playStartsAFinishedFilmOver() async {
            let stage = await Stage.over(), model = stage.model
            defer { stage.close() }
            model.play()
            #expect(await TestRoom.until { model.phase == .playing && model.position > 0.2 && model.position < 30 }, "\(stage.now)")
        }

        /// mpv leaves its end and is back there before anyone reads its reports, which then say nothing but that it has ended.
        @Test func anEndReachedAgainUnseenIsAnEnd() async throws {
            let stage = await Stage.over(), model = stage.model
            defer { stage.close() }
            var ends = 0
            let observer = model.addObserver { if case .ended(_, _, true) = $0 { ends += 1 } }
            defer { model.removeObserver(observer) }
            // A command mpv does not know is answered on the queue that reads the reports, so these two hold it up.
            let engine = try #require(model.engine), hold = DispatchSemaphore(value: 0)
            engine.command(["hold"]) { _ in hold.wait() }
            model._seek(to: 59.5, relative: false)
            model._setPaused(false)
            engine.command(["hold"]) { _ in Thread.sleep(forTimeInterval: 1.5) }
            hold.signal()
            #expect(await TestRoom.until(10) { ends == 1 }, "\(stage.now)")
            #expect(model.phase == .ended)
        }

        @Test func aCopyLeftStandingJustBeforeItsEndPlaysOut() async throws {
            let (stage, server) = try await Stage.serving(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 60)
            #expect(await TestRoom.until(10) { friend.media == episode(1) && !friend.isPaused })
            model.seek(to: 58)
            #expect(await TestRoom.until(10) { model.livePosition >= 59.1 && model.session.seekTarget == nil })
            model._setPaused(true)
            model.engine?.seek(to: model.duration - 0.03, token: model.session.seekToken)
            try? await Task.sleep(for: .milliseconds(200))
            let stood = stage.now
            #expect(await TestRoom.until(20) { model.request?.item == server.shelf[1] && model.session.started },
                    "stood: \(stood); now: \(stage.now)")
            #expect(stage.server.operations.filter { $0.change.contains(.media) }.map(\.media) == [episode(1), episode(2)])
            friend.party.leave()
        }

        @Test func theEndComesAgainAfterGoingBack() async throws {
            let (stage, server) = try await Stage.serving(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 60)
            #expect(await TestRoom.until(10) { friend.media == episode(1) && !friend.isPaused })
            model.seek(to: 59)
            #expect(await TestRoom.until(10) { model.episodeActionProgress > 0 })
            friend.party.act(.seek(56))
            #expect(await TestRoom.until(10) { model.phase != .ended && model.episodeAction == nil })
            #expect(await TestRoom.until(20) { model.request?.item == server.shelf[1] && model.session.started }, "\(stage.now)")
            friend.party.leave()
        }

        @Test func draggedIntoTheLastSecondTheNextEpisodeFollows() async throws {
            let (stage, server) = try await Stage.serving(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 60)
            #expect(await TestRoom.until(10) { friend.media == episode(1) && !friend.isPaused })
            model.seek(to: model.duration - 0.7)
            #expect(await TestRoom.until(20) { model.request?.item == server.shelf[1] && model.session.started }, "\(stage.now)")
            friend.party.leave()
        }

        @Test func pausedInTheLastSecondAndPlayedOnTheNextEpisodeFollows() async throws {
            let (stage, server) = try await Stage.serving(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 60)
            #expect(await TestRoom.until(10) { friend.media == episode(1) && !friend.isPaused })
            model.seek(to: 57)
            #expect(await TestRoom.until(10) { model.session.seekTarget == nil && model.livePosition >= 57 })
            model.pause()
            #expect(await TestRoom.until { stage.party.state?.paused == true })
            model.seek(to: model.duration - 0.96)
            try? await Task.sleep(for: .seconds(3))
            #expect(model.request?.item == server.shelf[0])
            model.play()
            #expect(await TestRoom.until(20) { model.request?.item == server.shelf[1] && model.session.started }, "\(stage.now)")
            friend.party.leave()
        }

        @Test func pausedInTheLastSecondNothingFollows() async throws {
            let (stage, server) = try await Stage.serving(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 60)
            #expect(await TestRoom.until(10) { friend.media == episode(1) && !friend.isPaused })
            model.seek(to: 58)
            #expect(await TestRoom.until(10) { model.livePosition >= 59.1 && model.session.seekTarget == nil })
            friend.party.act(.pause)
            try? await Task.sleep(for: .seconds(6))
            #expect(model.request?.item == server.shelf[0] && model.phase != .ended)
            friend.party.leave()
        }

        /// The room is far past the end of this copy when its viewer comes back to it.
        @Test func comingBackLongAfterTheEndCountsNothing() async {
            let stage = await Stage.playing(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server)
            #expect(await TestRoom.until(10) { friend.media == episode(1) && !friend.isPaused })
            model.stop()
            friend.party.act(.seek(600))
            #expect(await TestRoom.until { (stage.party.position ?? 0) >= 600 })
            var ends = 0
            let observer = model.addObserver { if case .ended(_, _, true) = $0 { ends += 1 } }
            defer { model.removeObserver(observer) }
            stage.player.returnToFilm()
            try? await Task.sleep(for: .seconds(6))
            #expect(ends == 0, "phase \(model.phase), at \(model.livePosition) of \(model.duration)")
            #expect(model.episodeAction == nil)
            friend.party.leave()
        }

        // MARK: The controls hiding at the end

        /// The controls are up while the film plays out and hide during the countdown, which redraws the paused picture.
        private func endUnderTheControls(_ model: PlayerModel, then next: () -> Bool) async {
            model.setControlsOverlayVisible(true, windowHeight: 800)
            model.seek(to: 59)
            #expect(await TestRoom.until(10) { model.phase == .ended })
            try? await Task.sleep(for: .milliseconds(500))
            model.setControlsOverlayVisible(false)
            try? await Task.sleep(for: .milliseconds(500))
            #expect(model.phase == .ended)
            #expect(await TestRoom.until(20, next), "phase \(model.phase), at \(model.livePosition) of \(model.duration)")
        }

        @Test func theControlsHidingAtTheEndKeepTheNextEpisodeInARoom() async throws {
            let (stage, server) = try await Stage.serving(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 60)
            #expect(await TestRoom.until(10) { friend.media == episode(1) && !friend.isPaused })
            await endUnderTheControls(model) { model.request?.item == server.shelf[1] && model.session.started }
            friend.party.leave()
        }

        @Test func theControlsHidingAtTheEndKeepTheNextEpisodeAlone() async throws {
            let stage = Stage(), server = TestServer(episodes: 3), launcher = PlaybackLauncher.shared, model = stage.model
            defer { stage.close() }
            launcher.standIn = .init(client: server, works: WorkStore(fileURL: nil))
            try await launcher.play(server.shelf[0])
            #expect(await TestRoom.until(20) { model.session.started && launcher.queue.count == 3 })
            #expect(model.room == nil)
            await endUnderTheControls(model) { model.request?.item == server.shelf[1] && model.session.started }
        }

        /// A server copy is opened a second before its end when the room is past it, so local files do not show this.
        @Test func aServerCopyOpenedBehindItsEndStaysThere() async throws {
            let stage = Stage(), server = TestServer(episodes: 3, runtime: 60), launcher = PlaybackLauncher.shared, model = stage.model
            defer { stage.close() }
            launcher.standIn = .init(client: server, works: WorkStore(fileURL: nil))
            try await launcher.play(server.shelf[0])
            #expect(await TestRoom.until(20) { model.session.started && launcher.queue.count == 3 })
            await stage.enterAfterSetup()
            let friend = TestFriend("friend", in: stage.server, duration: 700)
            #expect(await TestRoom.until(10) { friend.media?.isSame(as: episode(1)) == true && !friend.isPaused })
            model.stop()
            friend.party.act(.seek(600))
            #expect(await TestRoom.until { (stage.party.position ?? 0) >= 600 })
            var counted = 0
            let observer = model.addObserver {
                switch $0 {
                case .ended(_, _, true), .nearlyFinished: counted += 1
                default: break
                }
            }
            defer { model.removeObserver(observer) }
            stage.player.returnToFilm()
            #expect(await TestRoom.until(20) { model.session.started })
            try? await Task.sleep(for: .seconds(6))
            #expect(counted == 0 && model.episodeAction == nil && model.phase == .paused, "phase \(model.phase), at \(model.livePosition)")
            #expect(model.request?.item == server.shelf[0])
            friend.party.leave()
        }

        @Test func theRoomMovingOnEndsTheWait() async {
            let stage = await Stage.pretending(length: 1402, at: 1399.6)
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server)
            #expect(await TestRoom.until { friend.media != nil && friend.party.state?.wait == [] })
            await stage.end()
            var went = false
            stage.player.whenOver { went = true }
            friend.party.act(.open(episode(2), at: 0))
            #expect(await TestRoom.until { stage.searched == [episode(2)] })
            try? await Task.sleep(for: .seconds(3))
            #expect(!went)
            friend.party.leave()
        }

        @Test func theNextEpisodeFollowsForEveryone() async throws {
            let (stage, server) = try await Stage.serving(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 60)
            #expect(await TestRoom.until(10) { friend.media == episode(1) && !friend.isPaused })
            model.seek(to: 59)
            #expect(await TestRoom.until(20) { friend.media == episode(2) && model.request?.item == server.shelf[1] && model.session.started })
            #expect(PlaybackLauncher.shared.queueIndex == 1)
            #expect(stage.server.operations.filter { $0.change.contains(.media) }.map(\.media) == [episode(1), episode(2)])
            friend.party.leave()
        }

        @Test func aCountdownFromBeforeOpensNothing() async throws {
            let (stage, server) = try await Stage.serving(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 60)
            #expect(await TestRoom.until(10) { friend.media == episode(1) && !friend.isPaused })
            model.seek(to: 59)
            #expect(await TestRoom.until(10) { model.episodeAction != nil })
            // The friend is faster, and the copy here takes longer than the rest of the countdown.
            server.isSlow = true
            friend.party.act(.open(episode(2), at: 0))
            try? await Task.sleep(for: .seconds(5))
            server.isSlow = false
            #expect(await TestRoom.until(20) { model.request?.item == server.shelf[1] && model.session.started })
            #expect(stage.server.operations.filter { $0.change.contains(.media) }.map(\.media) == [episode(1), episode(2)])
            friend.party.leave()
        }

        @Test func aPauseAfterTheEndHoldsTheNextEpisode() async throws {
            let (stage, server) = try await Stage.serving(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 60)
            #expect(await TestRoom.until(10) { friend.media == episode(1) && !friend.isPaused })
            model.seek(to: 59)
            #expect(await TestRoom.until(10) { model.episodeActionProgress > 0 })
            friend.party.act(.pause)
            #expect(await TestRoom.until { stage.party.state?.paused == true })
            // One more turn of the countdown may be under way.
            try? await Task.sleep(for: .milliseconds(150))
            let progress = model.episodeActionProgress
            try? await Task.sleep(for: .milliseconds(300))
            #expect(model.phase == .ended && progress > 0 && model.episodeActionProgress == progress)
            friend.party.act(.play)
            #expect(await TestRoom.until(20) { model.request?.item == server.shelf[1] && model.session.started })
            #expect(friend.media == episode(2))
            friend.party.leave()
        }

        @Test func theQueueMovesWithTheFilm() async throws {
            let (stage, server) = try await Stage.serving(), model = stage.model, launcher = PlaybackLauncher.shared
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server, duration: 60)
            #expect(await TestRoom.until(10) { friend.media == episode(1) })
            server.isSlow = true
            friend.party.act(.open(episode(2), at: 0))
            #expect(await TestRoom.until { launcher.isResolving })
            #expect(launcher.queueIndex == 0)
            // Back again before it was there.
            friend.party.act(.open(episode(1), at: 0))
            #expect(await TestRoom.until { stage.party.state?.media == episode(1) })
            server.isSlow = false
            #expect(await TestRoom.until { !launcher.isResolving })
            try? await Task.sleep(for: .milliseconds(300))
            #expect(launcher.queueIndex == 0 && launcher.queue.count == 3 && model.request?.item == server.shelf[0])
            friend.party.leave()
        }

        // MARK: What the room orders

        @Test func theRoomMovesThePlayerAndNothingComesBack() async {
            let stage = await Stage.playing(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server)
            #expect(await TestRoom.until(10) { friend.media == episode(1) && friend.party.state?.wait == [] })
            var expected = stage.server.operations.count
            func check(_ action: WatchAction, _ isDone: () -> Bool) async {
                friend.party.act(action)
                expected += 1
                #expect(await TestRoom.until(10, isDone), "\(action)")
            }
            await check(.pause) { model.isPaused }
            await check(.seek(30)) { abs(model.livePosition - 30) < 0.05 && !stage.player.watchSnapshot.seeking }
            await check(.play) { !model.isPaused }
            await check(.speed(1.5)) { model.speed == 1.5 && model.playbackRate == 1.5 }
            #expect(await TestRoom.until(10) { abs(model.livePosition - friend.position) < 0.2 })
            // Whatever it took to get there was nobody's operation.
            try? await Task.sleep(for: .milliseconds(700))
            #expect(stage.server.operations.count == expected)
            friend.party.leave()
        }

        // MARK: Opening

        @Test func aChoiceIsToldToEveryoneAndThenLoads() async {
            let stage = await Stage.playing(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server)
            #expect(await TestRoom.until(10) { friend.media == episode(1) })
            PlaybackLauncher.shared.playFile(TestFilms.file(2))
            #expect(model.request?.url == TestFilms.file(2))
            #expect(await TestRoom.until(10) { friend.media == episode(2) && model.session.started && !model.isPaused })
            #expect(stage.searched.isEmpty)
            #expect(stage.server.operations.map { $0.change.subtracting([.wait]) } == [[.media], [.media]])
            friend.party.leave()
        }

        @Test func theRoomsEpisodeOpensWhereTheRoomIs() async {
            let stage = await Stage.playing(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server)
            #expect(await TestRoom.until(10) { friend.media == episode(1) })
            // Other words for it, but an id both know.
            let next = WatchMedia(title: "番组", episode: 2, bangumi: .init(subject: 7, episode: 2))
            friend.party.act(.open(next, at: 25))
            #expect(await TestRoom.until { stage.searched == [next] })
            #expect(model.request?.url == TestFilms.file(1))
            stage.player.show(next, file: TestFilms.file(2))
            #expect(model.request?.url == TestFilms.file(2))
            #expect(abs((model.request?.startPosition ?? 0) - 25) < 1)
            #expect(stage.player.watchSnapshot.media == next)
            #expect(await TestRoom.until(20) { model.session.started && stage.party.state?.wait == [] && !model.isPaused })
            #expect(stage.searched.count == 1)
            // One more load of the same film keeps the room's words for it.
            model.retry()
            #expect(stage.player.watchSnapshot.media == next)
            friend.party.leave()
        }

        @Test func askingAgainChangesNothing() async {
            let stage = await Stage.pretending()
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server)
            #expect(await TestRoom.until { friend.party.state?.wait == [] })
            friend.party.act(.open(episode(2), at: 0))
            #expect(await TestRoom.until { stage.searched == [episode(2)] })
            stage.player.perform(.open(episode(2)))
            stage.player.perform(.open(episode(2)))
            #expect(stage.searched.count == 1)
            // Another one is looked for at once, and what was asked before is over.
            friend.party.act(.open(episode(3), at: 0))
            #expect(await TestRoom.until { stage.searched == [episode(2), episode(3)] })
            friend.party.leave()
        }

        @Test func nobodyWaitsForAFileThatDoesNotOpen() async {
            let stage = await Stage.playing(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server)
            #expect(await TestRoom.until(10) { friend.media == episode(1) })
            friend.party.act(.open(episode(2), at: 0))
            #expect(await TestRoom.until { stage.searched.count == 1 })
            stage.player.show(episode(2), file: TestFilms.folder.appendingPathComponent("gone.mkv"))
            #expect(await TestRoom.until(20) { model.isFailed })
            #expect(await TestRoom.until { friend.party.state?.wait == [] && !friend.isPaused })
            friend.party.leave()
        }

        /// Needs the engine that answers `act(.open)` for the room's own episode with `.open`.
        @Test func closingAndComingBack() async {
            let stage = await Stage.playing(), model = stage.model
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server)
            #expect(await TestRoom.until(10) { !friend.isPaused })
            let count = stage.server.operations.count
            model.stop()
            #expect(await TestRoom.until { stage.party.members.first(where: \.isMe)?.media == .other })
            try? await Task.sleep(for: .milliseconds(500))
            #expect(!model.isActive && !friend.isPaused)
            #expect(stage.server.operations.count == count)
            stage.player.returnToFilm()
            #expect(await TestRoom.until(20) { model.session.started && !model.isPaused })
            #expect(await TestRoom.until(10) { abs(model.livePosition - friend.position) < 0.2 })
            #expect(stage.player.watchSnapshot.media == episode(1))
            friend.party.leave()
        }

        @Test func actionsByNameGoToTheRoomToo() async throws {
            let stage = await Stage.pretending(), actions = PlayerActions.shared
            defer { stage.close() }
            let steps: [(String, [String: ActionValue], (WatchRoomState) -> Bool)] = [
                ("play", [:], { !$0.paused }),
                ("pause", [:], { $0.paused }),
                ("toggle", [:], { !$0.paused }),
                ("pause", [:], { $0.paused }),
                ("seek", ["position": .number(200)], { abs($0.position - 200) < 0.01 }),
                ("skip", ["seconds": .number(-10)], { abs($0.position - 190) < 0.01 }),
                ("speed", ["value": .number(1.5)], { $0.speed == 1.5 }),
            ]
            for (name, arguments, isRight) in steps {
                let before = stage.server.operations.count
                #expect(try await actions.perform(name, arguments) == .object(["sentToRoom": .bool(true)]), "\(name)")
                #expect(await TestRoom.until { stage.server.operations.count > before }, "\(name): nothing arrived")
                #expect(stage.server.operations.dropFirst(before).allSatisfy(isRight), "\(name)")
            }
            // Nothing went past the room.
            #expect(stage.model.session.pendingProperties.isEmpty)
        }

        @Test func openingByNameAsksTheRoom() async throws {
            let (stage, server) = try await Stage.serving()
            defer { stage.close() }
            let friend = await stage.company()
            #expect(try await PlaybackLauncher.shared.playAndWait(server.shelf[2], at: 10, until: .now + .seconds(20)))
            #expect(await TestRoom.until { friend.party.state?.media.episode == 3 })
            #expect(try await PlayerActions.shared.perform("previous")["sentToRoom"] == .bool(true))
            friend.party.leave()
        }

        @Test func aPositionMovesTheRoomWithinItsEpisode() async throws {
            let (stage, server) = try await Stage.serving(), launcher = PlaybackLauncher.shared
            defer { stage.close() }
            let friend = await stage.company()
            let before = stage.server.operations.count, load = stage.model.session.loadToken
            // Without a position there is nothing to tell a room that is there already.
            #expect(try await launcher.playAndWait(server.shelf[0], at: nil, until: .now + .seconds(20)))
            try await Task.sleep(for: .milliseconds(300))
            #expect(stage.server.operations.count == before)
            #expect(try await launcher.playAndWait(server.shelf[0], at: 30, until: .now + .seconds(20)))
            #expect(await TestRoom.until { stage.server.operations.count > before })
            #expect(stage.server.operations.dropFirst(before).allSatisfy { $0.media.episode == 1 && abs($0.position - 30) < 0.01 })
            #expect(await TestRoom.until(10) { friend.position >= 30 && stage.model.livePosition >= 29.5 })
            #expect(stage.model.session.loadToken == load)
            friend.party.leave()
        }

        @Test func aPositionReachesTheRoomBeforeTheEpisodeIsThere() async throws {
            let (stage, server) = try await Stage.serving(), launcher = PlaybackLauncher.shared, model = stage.model
            defer { stage.close() }
            let friend = await stage.company()
            var hangs = true
            let second = server.shelf[1].ref
            let rewriter = model.addRequestRewriter { request in
                while hangs, request.item?.ref == second, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
                return nil
            }
            defer { model.removeRequestRewriter(rewriter) }
            friend.party.act(.open(episode(2), at: 0))
            #expect(await TestRoom.until { model.request?.item?.ref == second })
            var before = stage.server.operations.count
            #expect(try await launcher.playAndWait(server.shelf[1], at: 30, until: .now + .seconds(20)))
            #expect(!model.session.started)
            #expect(await TestRoom.until { stage.server.operations.count > before })
            #expect(abs((stage.server.operations.last?.position ?? 0) - 30) < 0.01)
            hangs = false
            #expect(await TestRoom.until(20) { model.session.started && model.livePosition >= 29.5 })
            // The same when it is not open here at all.
            model.stop()
            before = stage.server.operations.count
            #expect(try await launcher.playAndWait(server.shelf[1], at: 45, until: .now + .seconds(20)))
            #expect(await TestRoom.until { stage.server.operations.count > before })
            #expect(abs((stage.server.operations.last?.position ?? 0) - 45) < 0.01)
            #expect(await TestRoom.until(20) { model.session.started && model.livePosition >= 44.5 })
            friend.party.leave()
        }

        @Test func aPositionNeedsTheRoomsTime() async {
            let stage = await Stage.pretending(), server = TestServer(episodes: 3), launcher = PlaybackLauncher.shared
            defer { stage.close() }
            launcher.standIn = .init(client: server, works: WorkStore(fileURL: nil))
            stage.server.setClosed(true)
            stage.server.cut(1)
            stage.clock.ahead = 6000
            #expect(await TestRoom.until { stage.party.position == nil })
            #expect(await code { .bool(try await launcher.playAndWait(server.shelf[0], at: 30, until: .now + .seconds(5))) } == "not_ready")
        }

        @Test func nextLeavesTheRoomWhereItIs() async throws {
            let (stage, server) = try await Stage.serving(), launcher = PlaybackLauncher.shared, model = stage.model
            defer { stage.close() }
            let friend = await stage.company()
            server.isSlow = true
            async let answer = code { try await PlayerActions.shared.perform("next") }
            #expect(await TestRoom.until { launcher.isResolving })
            // Somebody is faster, and further in.
            let before = stage.server.operations.count
            friend.party.act(.open(episode(2), at: 25))
            #expect(await TestRoom.until { stage.party.state?.media == episode(2) })
            server.isSlow = false
            #expect(await answer == nil)
            #expect(await TestRoom.until(20) { model.session.started && model.request?.item?.ref == server.shelf[1].ref && model.livePosition >= 24.5 })
            // Long enough for a seek to arrive.
            try await Task.sleep(for: .milliseconds(300))
            let new = stage.server.operations.dropFirst(before)
            #expect(new.map { $0.change.subtracting([.wait]) } == [[.media]] && new.first?.position == 25)
            #expect((stage.party.position ?? 0) >= 25)
            // Their player follows a moment later.
            #expect(await TestRoom.until(10) { friend.position >= 25 })
            friend.party.leave()
        }

        @Test func theRoomsEpisodeOutlivesACommandThatHangs() async throws {
            let stage = Stage(), server = TestServer(episodes: 3), launcher = PlaybackLauncher.shared, model = stage.model
            launcher.standIn = .init(client: server, works: WorkStore(fileURL: nil))
            defer { stage.close() }
            let friend = TestFriend("friend", in: stage.server), hanging = server.shelf[0].ref
            friend.party.act(.open(episode(2), at: 0))
            #expect(await TestRoom.until { stage.server.operations.count == 1 })
            let rewriter = model.addRequestRewriter { request in
                if request.item?.ref == hanging { try? await Task.sleep(for: .seconds(20)) }
                return nil
            }
            defer { model.removeRequestRewriter(rewriter) }
            async let answer = code { .bool(try await launcher.playAndWait(server.shelf[0], at: nil, until: .now + .seconds(2))) }
            #expect(await TestRoom.until { model.request?.item?.ref == hanging && launcher.queue.count == 3 })
            // The viewer joins, and the room's episode is still being resolved when the command's time is up.
            server.isSlow = true
            stage.player.attach()
            stage.party.join()
            #expect(await TestRoom.until(1) { launcher.isResolving })
            #expect(await answer == "timeout")
            #expect(!model.isActive && launcher.isResolving)
            server.isSlow = false
            #expect(await TestRoom.until(20) { model.session.started && model.request?.item?.ref == server.shelf[1].ref })
            friend.party.leave()
        }

        @Test func theAnswerIsWhatReallyHappened() async throws {
            let (stage, server) = try await Stage.serving(), launcher = PlaybackLauncher.shared
            defer { stage.close() }
            let friend = await stage.company()
            // The viewer picks something else while the command's server takes its time: the room never hears of the first.
            server.isSlow = true
            async let first = code { .bool(try await launcher.playAndWait(server.shelf[2], at: nil, until: .now + .seconds(20))) }
            try await Task.sleep(for: .milliseconds(100))
            let picked = Task { try await launcher.play(server.shelf[1]) }
            try await Task.sleep(for: .milliseconds(100))
            server.isSlow = false
            try await picked.value
            #expect(await first == "interrupted")
            #expect(await TestRoom.until { friend.party.state?.media.episode == 2 })
            #expect(await TestRoom.until(20) { stage.model.session.started && launcher.current?.ref == server.shelf[1].ref })
            // The room is left meanwhile: the film plays here alone, and that is what is said.
            server.isSlow = true
            async let alone = launcher.playAndWait(server.shelf[2], at: nil, until: .now + .seconds(20))
            try await Task.sleep(for: .milliseconds(100))
            stage.party.leave()
            stage.player.detach()
            server.isSlow = false
            #expect(try await alone == false)
            #expect(launcher.current?.ref == server.shelf[2].ref)
            friend.party.leave()
        }
    }
}
