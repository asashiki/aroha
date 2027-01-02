import Foundation
import Testing
@testable import ArohaCore
@testable import ArohaPlayer
@testable import ArohaPlugins
@testable import ArohaPluginSDK
@testable import ArohaTogether

extension SharedPlayerTests {
    @MainActor @Suite final class TogetherRoomTests {
        private let room = TogetherRoom.shared
        private let server = TestRoom()
        private let before = (TogetherRoom.shared.makeParty, TogetherRoom.shared.copyText)
        private var copied: [String] = []

        init() {
            TestFilms.rehearse()
            PlayerModel.shared.stop()
            room.leave()
            room.makeParty = { [server] in WatchParty(invite: $0, name: $1, player: $2, transport: server, now: WatchClock.local) }
            room.copyText = { [weak self] in self?.copied.append($0) }
            room.patience = .milliseconds(300)
            for key in ["name", "named", "server", "outputs"] { room.settings.set(key, nil) }
            PluginHost.shared.toast = nil
        }

        /// Leaves nothing behind for the next test.
        private func finish() {
            room.leave()
            (room.makeParty, room.copyText) = before
            room.patience = .seconds(10)
            room.invitation = nil
            for key in ["name", "named", "server", "outputs"] { room.settings.set(key, nil) }
            PlayerModel.shared.stop()
        }

        private func enter() async {
            room.join(server.invite)
            #expect(await TestRoom.until { self.room.party?.phase == .connected })
        }

        private func member(_ name: String) async -> TestFriend {
            let friend = TestFriend(name, in: server)
            #expect(await TestRoom.until { friend.party.phase == .connected })
            return friend
        }

        // MARK: Every way out shuts the microphone

        @Test(arguments: ["button", "ended", "another room", "module", "app"])
        func everyWayOutClosesTheVoice(_ way: String) async throws {
            defer { finish() }
            await enter()
            let voice = try #require(room.voice), party = try #require(room.party)
            voice.toggleMicrophone()
            #expect(voice.microphone == .on && !voice.isClosed)
            #expect(await TestRoom.until { !party.muted })
            switch way {
            case "button": room.leave()
            case "ended": server.cut(1, code: 4010)
            case "another room": room.join(WatchInvite())
            case "module": TogetherPlugin().deactivate()
            default: BuiltinPlugins.prepareForTermination()
            }
            #expect(await TestRoom.until { voice.isClosed })
            #expect(voice.microphone == .off)
            #expect(party.onVoice == nil)
            #expect(room.voice !== voice)
            #expect(room.isInRoom == (way == "another room"))
            #expect((PlayerModel.shared.room == nil) == (way != "another room"))
        }

        @Test func aBrokenLineKeepsTheVoice() async throws {
            defer { finish() }
            await enter()
            let voice = try #require(room.voice)
            voice.toggleMicrophone()
            server.cut(1)
            #expect(await TestRoom.until { self.room.party?.phase == .reconnecting })
            #expect(!voice.isClosed && voice.microphone == .on)
            #expect(await TestRoom.until { self.room.party?.phase == .connected })
            #expect(room.voice === voice)
        }

        @Test func aFullRoomIsSaid() async {
            defer { finish() }
            var friends: [TestFriend] = []
            for name in ["a", "b", "c", "d"] { friends.append(await member(name)) }
            room.join(server.invite)
            #expect(await TestRoom.until { !self.room.isInRoom })
            #expect(PluginHost.shared.toast == "房间满了，最多 4 个人")
            for friend in friends { friend.party.leave() }
        }

        // MARK: Links and names

        /// `open -a Aroha --args -plugin.aroha.watch-together.automaticGain NO` stores text, not a Bool.
        @Test func aLaunchArgumentSwitchesASettingOff() {
            defer { finish() }
            defer { room.settings.set("automaticGain", nil) }
            for (text, on) in [("NO", false), ("false", false), ("YES", true)] {
                room.settings.set("automaticGain", text)
                #expect(room.settings.bool("automaticGain", default: !on) == on)
            }
        }

        @Test func linksOpenTheJoinWindow() throws {
            defer { finish() }
            let module = try #require(URL(string: "aroha://modules/aroha.danmaku")), broken = try #require(URL(string: "aroha://watch/short"))
            #expect(!room.open(module))
            #expect(room.open(server.invite.appURL))
            #expect(room.invitation == server.invite)
            room.invitation = nil
            #expect(room.open(broken))
            #expect(room.invitation == nil && PluginHost.shared.toast != nil)
        }

        @Test func theNameIsAskedForOnce() async {
            defer { finish() }
            #expect(room.needsName && room.name == NSFullUserName())
            room.name = "  阿青 "
            #expect(room.needsName && room.name == "阿青")
            await enter()
            #expect(!room.needsName)
            let friend = await member("小林")
            #expect(await TestRoom.until { friend.party.members.contains { $0.name == "阿青" } })
            room.name = "青"
            #expect(await TestRoom.until { friend.party.members.contains { $0.name == "青" } })
            friend.party.leave()
        }

        private var invites: [WatchInvite] = []

        @Test func invitingSharesALocalFile() async throws {
            defer { finish() }
            PlaybackLauncher.shared.playFile(TestFilms.file(1))
            #expect(await TestRoom.until(20) { PlayerModel.shared.session.started })
            let make = room.makeParty
            room.makeParty = { [weak self] in
                self?.invites.append($0)
                return make($0, $1, $2)
            }
            room.copyInvitation()
            room.copyInvitation()
            #expect(invites.count == 1)
            let link = try #require(invites.first).webURL.absoluteString
            #expect(copied == [link, link])
            #expect(await TestRoom.until { self.room.party?.state?.media == episode(1) })
        }

        /// Joined, but the room has not answered yet: the link is all there is to give.
        @Test func invitingBeforeTheRoomAnswersOnlyCopies() async {
            defer { finish() }
            PlaybackLauncher.shared.playFile(TestFilms.file(1))
            #expect(await TestRoom.until(20) { PlayerModel.shared.session.started })
            server.setClosed(true)
            room.join(server.invite)
            room.copyInvitation()
            #expect(copied == [server.invite.webURL.absoluteString])
            server.setClosed(false)
            #expect(await TestRoom.until(10) { self.room.party?.phase == .connected })
            try? await Task.sleep(for: .milliseconds(400))
            #expect(server.operations.isEmpty && room.party?.state == nil && room.notice == nil)
            // Now the room is known to be empty.
            room.copyInvitation()
            #expect(await TestRoom.until { self.room.party?.state?.media == episode(1) })
        }

        @Test func aWrongServerIsSaid() {
            defer { finish() }
            room.server = "not a host"
            room.copyInvitation()
            #expect(!room.isInRoom && copied.isEmpty && PluginHost.shared.toast != nil)
        }

        // MARK: Without a server of one's own

        @Test func aFileIsAskedForOnceAndTheNextOneIsFound() async {
            defer { finish() }
            #expect(ServerManager.shared.accounts.isEmpty)
            let friend = await member("小林"), model = PlayerModel.shared
            friend.party.act(.open(episode(1), at: 0))
            #expect(await TestRoom.until { friend.media == episode(1) })
            _ = (TestFilms.file(1), TestFilms.file(2))
            await enter()
            #expect(await TestRoom.until { self.room.lookup == .missing(episode(1)) })
            #expect(room.showsBar)
            // Nobody waits while the file window is open.
            #expect(await TestRoom.until { friend.party.state?.wait == [] })
            room.chooseFile(TestFilms.file(1), for: episode(1))
            #expect(await TestRoom.until(20) { self.room.lookup == nil && model.session.started && !model.isPaused })
            friend.party.act(.open(episode(2), at: 0))
            #expect(await TestRoom.until(20) { model.request?.url == TestFilms.file(2) && model.session.started })
            #expect(room.lookup == nil)
            // The room went on while the file window was open.
            room.chooseFile(TestFilms.file(1), for: episode(1))
            #expect(model.request?.url == TestFilms.file(2))
            friend.party.leave()
        }

        @Test func onlyChatOpensTheConversation() async {
            defer { finish() }
            let friend = await member("小林")
            friend.party.act(.open(episode(1), at: 0))
            await enter()
            #expect(await TestRoom.until { self.room.lookup == .missing(episode(1)) })
            room.onlyChat()
            #expect(room.lookup == nil && room.isChatOpen && room.canReturnToFilm)
            room.returnToFilm()
            #expect(await TestRoom.until { self.room.lookup == .missing(episode(1)) })
            friend.party.leave()
        }

        // MARK: Who is here

        @Test func aShortBreakIsSilent() async {
            defer { finish() }
            await enter()
            room.patience = .seconds(30)
            let friend = await member("小林")
            #expect(await TestRoom.until { self.room.notice?.text == "小林 加入了" })
            let id = room.notice?.id
            server.cut(2)
            #expect(await TestRoom.until { self.room.isAway(2) })
            #expect(room.people.map(\.name).contains("小林"))
            #expect(await TestRoom.until { !self.room.isAway(2) })
            #expect(room.people.count == 2 && room.notice?.id == id)
            friend.party.leave()
        }

        @Test func leavingIsSaidOnceAndLate() async {
            defer { finish() }
            await enter()
            let friend = await member("小林")
            #expect(await TestRoom.until { self.room.notice?.text == "小林 加入了" })
            friend.party.leave()
            #expect(await TestRoom.until { self.room.isAway(2) })
            #expect(room.notice?.text != "小林 离开了")
            #expect(await TestRoom.until { self.room.notice?.text == "小林 离开了" })
            #expect(room.away.isEmpty && room.people.count == 1)
        }

        @Test func aStrangerOnTheSeatIsSomebodyElse() async {
            defer { finish() }
            await enter()
            room.patience = .seconds(30)
            let first = await member("小林")
            #expect(await TestRoom.until { self.room.notice?.text == "小林 加入了" })
            first.party.leave()
            #expect(await TestRoom.until { self.room.isAway(2) })
            let second = await member("阿青")
            #expect(await TestRoom.until { self.room.notice?.text == "小林 离开了，阿青 加入了" })
            #expect(room.away.isEmpty && room.people.map(\.name).contains("阿青"))
            second.party.leave()
        }

        @Test func myOwnBreakSaysNothing() async {
            defer { finish() }
            let friend = await member("小林")
            await enter()
            #expect(await TestRoom.until { self.room.people.contains { $0.name == "小林" } })
            server.cut(2)
            #expect(await TestRoom.until { self.room.party?.phase == .reconnecting })
            #expect(await TestRoom.until { self.room.party?.phase == .connected })
            try? await Task.sleep(for: .milliseconds(500))
            #expect(room.notice == nil && room.away.isEmpty && room.people.count == 2)
            friend.party.leave()
        }

        // MARK: What is said

        @Test func operationsAreSaidInOneLine() {
            func state(_ media: WatchMedia, position: Double = 0, speed: Double = 1, paused: Bool = false) -> WatchRoomState {
                WatchRoomState(seat: 2, id: "a", media: media, position: position, at: 0, speed: speed, paused: paused)
            }
            func say(_ change: Set<WatchRoomState.Change>, _ new: WatchRoomState) -> String? {
                TogetherRoom.sentence(change, new, before: episode(3))
            }
            #expect(say([.paused], state(episode(3), paused: true)) == "暂停了")
            #expect(say([.paused], state(episode(3))) == "继续播放")
            #expect(say([.position], state(episode(3), position: 750.4)) == "跳到 12:30")
            #expect(say([.position], state(episode(3), position: 3723)) == "跳到 1:02:03")
            #expect(say([.speed], state(episode(3), speed: 1.5)) == "换成 1.5 倍速")
            #expect(say([.media], state(episode(4))) == "换到第 4 集")
            #expect(say([.media], state(WatchMedia(title: "Film"))) == "换到《Film》")
            #expect(say([.media], state(WatchMedia(title: "Other", episode: 1))) == "换到《Other》第 1 集")
            // Two at the same moment: the second changes nothing.
            #expect(say([.media], state(episode(3))) == nil)
            #expect(say([.skip], state(episode(3))) == nil)
        }

        @Test func shiftingGoesInTenthsAndEndsWithTheShow() async {
            defer { finish() }
            await enter()
            let friend = await member("小林")
            friend.party.act(.open(episode(1), at: 0))
            #expect(await TestRoom.until { self.room.party?.state != nil })
            for _ in 0..<3 { room.shift(by: 0.1) }
            #expect(room.party?.offset == 0.3)
            friend.party.act(.open(episode(2), at: 0))
            #expect(await TestRoom.until { self.room.party?.state?.media == episode(2) })
            try? await Task.sleep(for: .milliseconds(100))
            #expect(room.party?.offset == 0.3)
            friend.party.act(.open(WatchMedia(title: "Other", episode: 1), at: 0))
            #expect(await TestRoom.until { self.room.party?.offset == 0 })
            friend.party.leave()
        }

        // MARK: Voice

        @Test func aVolumeStaysWhereItWasPut() async throws {
            defer { finish() }
            await enter()
            let friend = await member("小林"), voice = try #require(room.voice)
            #expect(await TestRoom.until { voice.people[2] != nil })
            voice.setVolume(1.7, for: 2)
            #expect(voice.people[2]?.volume == 1.7)
            voice.setVolume(5, for: 2)
            #expect(voice.people[2]?.volume == 2)
            friend.party.leave()
        }

        /// The guard behind `TestRoom`: without the app's own Info.plist the real component is never built.
        @Test func aTestProcessMayNotRecord() {
            #expect(!TogetherVoice.mayRecord)
        }

        @Test func answersAboutHeadphonesStayOnThisMac() throws {
            defer { finish() }
            let key = "plugin.\(TogetherRoom.pluginID).outputs"
            room.settings.set("outputs", #"[{"id":"AA-BB","name":"AirPods","isHeadphones":true}]"#)
            #expect(TogetherVoice.outputs.map(\.isHeadphones) == [true])
            TogetherVoice.setOutput("AA-BB", isHeadphones: false)
            #expect(TogetherVoice.outputs == [.init(id: "AA-BB", name: "AirPods", isHeadphones: false)])
            #expect(SettingKey(rawValue: key) == nil)
        }
    }
}
