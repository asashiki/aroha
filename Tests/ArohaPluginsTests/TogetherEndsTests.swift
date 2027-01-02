import Testing
@testable import ArohaCore
@testable import ArohaPlayer
@testable import ArohaPlugins
@testable import ArohaPluginSDK
@testable import ArohaTogether

extension SharedPlayerTests {
    @MainActor @Suite struct TogetherEndsTests {
        @Test func unsentTextStaysBehind() async {
            let room = TogetherRoom.shared, server = TestRoom()
            let makeParty = room.makeParty
            TestFilms.rehearse()
            PlayerModel.shared.stop()
            room.leave()
            room.makeParty = { WatchParty(invite: $0, name: $1, player: $2, transport: server, now: WatchClock.local) }
            defer {
                room.leave()
                room.makeParty = makeParty
                for key in ["name", "named"] { room.settings.set(key, nil) }
            }

            room.join(server.invite)
            #expect(await TestRoom.until { room.party?.phase == .connected })
            ChatDraft.shared.text = "还没发出去"
            room.leave()
            #expect(ChatDraft.shared.text.isEmpty)

            room.join(server.invite)
            #expect(await TestRoom.until { room.party?.phase == .connected })
            #expect(ChatDraft.shared.text.isEmpty)
        }
    }
}
