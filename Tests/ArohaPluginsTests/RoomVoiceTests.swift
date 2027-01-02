import Foundation
import os
import Testing
@testable import ArohaCore
@testable import ArohaPlayer
@testable import ArohaPlugins
@testable import ArohaTogether
@_spi(Check) @testable import ArohaVoice

/// The app's room with the real voice component on `VoiceCheckAudio`: no device, no sound, no permission prompt,
/// connections on this Mac only.
extension SharedPlayerTests {
    @MainActor @Suite struct RoomVoiceTests {
        @Test(arguments: ["button", "ended"]) func afterTheRoomAFriendHearsNothing(_ way: String) async throws {
            let call = try await Call()
            defer { call.close() }
            if way == "button" { call.room.leave() } else { call.server.cut(call.seat, code: 4010) }
            #expect(await TestRoom.until { !call.room.isInRoom })
            // What was on its way still arrives.
            try await Task.sleep(for: .milliseconds(500))
            let heard = call.theirs.loud, asked = call.mine.asked
            try await Task.sleep(for: .milliseconds(500))
            #expect(call.theirs.loud == heard)
            #expect(call.mine.asked == asked)
            #expect(await call.chat?.capturing == false)
        }

        @Test func aBrokenLineKeepsTheFriendHearing() async throws {
            let call = try await Call()
            defer { call.close() }
            call.server.cut(call.seat)
            #expect(await TestRoom.until { call.room.party?.phase == .reconnecting })
            let heard = call.theirs.loud
            #expect(await TestRoom.until { call.theirs.loud > heard + 20 })
            #expect(await TestRoom.until { call.room.party?.phase == .connected })
            let later = call.theirs.loud
            #expect(await TestRoom.until { call.theirs.loud > later + 20 })
        }
    }
}

/// This Mac and one friend, talking: the friend hears this Mac's tone.
@MainActor private final class Call {
    let room = TogetherRoom.shared
    let server = TestRoom()
    let friend: TestFriend
    let mine = Ears(), theirs = Ears()
    private(set) var chat: VoiceChat?
    private(set) var seat = 0
    private let friendChat: VoiceChat
    private let makeParty = TogetherRoom.shared.makeParty

    init() async throws {
        TestFilms.rehearse()
        PlayerModel.shared.stop()
        room.leave()
        for key in ["name", "named", "server", "outputs"] { room.settings.set(key, nil) }
        friend = TestFriend("小林", in: server)
        let party: WatchParty = friend.party
        let friendChat = VoiceChat(
            check: theirs.audio,
            send: { [weak party] signal, seat in
                DispatchQueue.main.async { MainActor.assumeIsolated { party?.send(signal: signal, to: seat) } }
            },
            relay: { nil }, duck: { _ in })
        self.friendChat = friendChat
        // Set before the welcome is read, which takes a turn of the main thread.
        party.onVoice = { event in
            switch event {
            case .joined(let others): friendChat.joined(others: others)
            case .personJoined(let seat): friendChat.personJoined(seat)
            case .personLeft(let seat): friendChat.personLeft(seat)
            case .roomLost: friendChat.roomLost()
            case .signal(let signal, let seat): friendChat.receive(signal, from: seat)
            }
        }
        room.makeParty = { [server] in WatchParty(invite: $0, name: $1, player: $2, transport: server, now: WatchClock.local) }
        room.makeVoice = { [unowned self] send, relay, duck in
            let chat = VoiceChat(check: mine.audio, send: send, relay: relay, duck: duck)
            self.chat = chat
            return chat
        }
        #expect(await TestRoom.until { party.phase == .connected })
        room.join(server.invite)
        #expect(await TestRoom.until { self.room.party?.phase == .connected && self.room.party?.members.count == 2 })
        seat = try #require(room.party?.members.first { $0.isMe }?.seat)
        try #require(room.voice).toggleMicrophone()
        #expect(await TestRoom.until(10) { self.theirs.loud > 20 })
    }

    func close() {
        room.leave()
        friend.party.leave()
        friendChat.close()
        room.makeParty = makeParty
        room.makeVoice = { _, _, _ in SilentVoice() }
        for key in ["name", "named", "server", "outputs"] { room.settings.set(key, nil) }
        PlayerModel.shared.stop()
    }
}

/// A tone for a microphone, and a count of what arrives.
private final class Ears: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (phase: 0, asked: 0, loud: 0))

    /// How often samples were asked of the microphone.
    var asked: Int { state.withLock { $0.asked } }
    /// Blocks of sound that arrived from the other side.
    var loud: Int { state.withLock { $0.loud } }

    var audio: VoiceCheckAudio {
        VoiceCheckAudio(
            microphone: { [state] samples, _ in
                state.withLockUnchecked {
                    for i in samples.indices {
                        samples[i] = Float(sin(2 * .pi * 440 * Double($0.phase) / 48000)) * 0.4
                        $0.phase += 1
                    }
                    $0.asked += 1
                }
            },
            received: { [state] _, samples, _, _ in
                if samples.contains(where: { abs($0) > 0.05 }) { state.withLock { $0.loud += 1 } }
            },
            played: { _, _, _ in },
            permission: { true })
    }
}
