import Foundation
import Observation
import Testing
@testable import ArohaCore
@testable import ArohaPlayer
@testable import ArohaPlugins
@testable import ArohaTogether
@testable import ArohaVoice

/// Everything that uses the one player or the one session runs here, one test after the other.
@MainActor @Suite(.serialized) struct SharedPlayerTests {}

/// A room server in memory: seats, broadcasts, the kept state and the clock, as in docs/WATCH_PROTOCOL.md.
/// `party(_:_:)` makes as many members as a test wants.
final class TestRoom: WatchTransport, @unchecked Sendable {
    let invite: WatchInvite
    private let cipher: WatchCipher
    private let lock = NSLock()
    private var sockets: [Int: Socket] = [:]
    private var count = 0
    private var kept: String?
    private var heard: [WatchRoomState] = []
    private var closed = false

    /// A test with a server may bring the app's room into it, so the room gets a silent voice here: never a microphone.
    @MainActor init(_ invite: WatchInvite = WatchInvite()) {
        self.invite = invite
        cipher = WatchCipher(invite)
        TogetherRoom.shared.makeVoice = { _, _, _ in SilentVoice() }
    }

    @MainActor func party(_ name: String, _ player: any WatchPlayer, clock: TestClock = TestClock()) -> WatchParty {
        WatchParty(invite: invite, name: name, player: player, transport: self, now: { WatchClock.local() + clock.ahead },
                   slept: { WatchClock.slept() + clock.ahead })
    }

    /// What members did, oldest first: no repairs, and nobody's waiting.
    var operations: [WatchRoomState] {
        lock.withLock { heard }.filter { !$0.change.subtracting([.wait]).isEmpty }
    }

    /// Breaks one member's connection; `code` ends it for good.
    func cut(_ seat: Int, code: Int? = nil) {
        let socket = lock.withLock { sockets[seat] }
        socket?.code = code
        socket?.close()
    }

    /// While closed nobody gets in, as without a network.
    func setClosed(_ value: Bool) { lock.withLock { closed = value } }

    // MARK: The server

    final class Socket: WatchSocket, @unchecked Sendable {
        let room: TestRoom
        let token: String
        var seat = 0
        var code: Int?
        private let lines: AsyncStream<String>
        private let end: AsyncStream<String>.Continuation

        init(_ room: TestRoom, _ token: String) {
            self.room = room
            self.token = token
            (lines, end) = AsyncStream.makeStream()
        }

        func say(_ line: String) { end.yield(line) }
        func send(_ text: String) async throws { room.hear(text, from: self) }
        func receive() async throws -> String {
            for await line in lines { return line }
            throw WatchSocketClosed(code: code)
        }
        func close() {
            end.finish()
            room.gone(self)
        }
        /// Before it had a seat.
        func refuse(_ code: Int?) {
            self.code = code
            end.finish()
        }
    }

    func open(_ url: URL) -> any WatchSocket {
        let token = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "member" }?.value ?? ""
        let socket = Socket(self, token)
        lock.withLock {
            if closed { return socket.refuse(nil) }
            // A returning member takes over the seat it still holds.
            let own = sockets.first { $0.value.token == token }?.key
            guard let seat = own ?? (1...4).first(where: { sockets[$0] == nil }) else { return socket.refuse(4001) }
            socket.seat = seat
            sockets[seat] = socket
            let last = kept.map { #","last":\#($0)"# } ?? ""
            socket.say(#"{"t":"welcome","seat":\#(seat),"now":\#(Self.now),"seats":\#(sockets.keys.sorted())\#(last)}"#)
            for (other, socket) in sockets where other != seat { socket.say(#"{"t":"join","seat":\#(seat)}"#) }
        }
        return socket
    }

    private struct Up: Decodable { let t: String; let body: String?; let to: Int?; let keep: Bool?; let c: Int? }

    private func hear(_ text: String, from socket: Socket) {
        guard let up = try? JSONDecoder().decode(Up.self, from: Data(text.utf8)) else { return }
        lock.withLock {
            guard sockets[socket.seat] === socket else { return }
            switch up.t {
            case "clock": socket.say(#"{"t":"clock","c":\#(up.c ?? 0),"now":\#(Self.now)}"#)
            case "relay": socket.say(#"{"t":"relay"}"#)
            case "send":
                let body = up.body ?? ""
                if let to = up.to {
                    sockets[to]?.say(#"{"t":"msg","from":\#(socket.seat),"now":\#(Self.now),"body":"\#(body)"}"#)
                    return
                }
                count += 1
                let now = Self.now
                let fields = #""from":\#(socket.seat),"seq":\#(count),"now":\#(now),"body":"\#(body)""#
                if up.keep == true { kept = "{\(fields)}" }
                let envelope = WatchEnvelope(from: socket.seat, seq: count, now: now, body: body)
                if case .state(let state)? = cipher.open(body).flatMap({ WatchMessage($0, in: envelope) }) { heard.append(state) }
                for socket in sockets.values { socket.say(#"{"t":"msg",\#(fields)}"#) }
            default: break
            }
        }
    }

    private func gone(_ socket: Socket) {
        lock.withLock {
            guard sockets[socket.seat] === socket else { return }
            sockets[socket.seat] = nil
            for other in sockets.values { other.say(#"{"t":"leave","seat":\#(socket.seat)}"#) }
        }
    }

    private static var now: Double { (Date().timeIntervalSince1970 * 1000).rounded() }

    // MARK: Waiting

    /// True as soon as `condition` holds, false when it does not within `seconds`. Counts its own turns, so that a test
    /// which keeps the main thread busy meanwhile does not use up the time.
    @MainActor static func until(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<Int(seconds * 100) {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }
}

/// This Mac's clock. Setting it more than five seconds ahead is what a sleep looks like.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0.0
    var ahead: Double {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// The voice component without a device: the switch moves and people come and go.
@MainActor @Observable final class SilentVoice: VoiceComponent {
    private(set) var people: [Int: VoiceChat.Person] = [:]
    private(set) var microphone = VoiceChat.Microphone.off
    let isSpeaking = false
    let unsureOutput: VoiceDevice? = nil
    var ducking = VoiceDucking.light
    var microphoneID: String?
    var automaticGain = true

    private var newcomer: VoiceChat.Person { VoiceChat.Person(link: .connecting, isSpeaking: false, volume: 1) }

    func joined(others: [Int]) { people = Dictionary(uniqueKeysWithValues: others.map { ($0, people[$0] ?? newcomer) }) }
    func personJoined(_ seat: Int) { people[seat] = newcomer }
    func personLeft(_ seat: Int) { people[seat] = nil }
    func roomLost() { people = [:] }
    func receive(_ signal: String, from seat: Int) {}
    func setMicrophone(_ on: Bool) { microphone = on ? .on : .off }
    func setOutput(_ id: String, isHeadphones: Bool) {}
    func setVolume(_ volume: Double, for seat: Int) { people[seat]?.volume = volume }
    func close() {
        people = [:]
        microphone = .off
    }
}

/// Another member, whose player does at once what it is told.
@MainActor final class TestFriend: WatchPlayer {
    private(set) var party: WatchParty!
    private(set) var media: WatchMedia?
    private(set) var isPaused = true
    private(set) var speed = 1.0
    private(set) var opened: [WatchMedia] = []
    /// Has no copy of anything.
    var finds = true
    private var place = (position: 0.0, at: 0.0)
    private let duration: Double

    init(_ name: String, in room: TestRoom, duration: Double = 1400) {
        self.duration = duration
        party = room.party(name, self)
        party.join()
    }

    /// Closes their player and stays in the room.
    func close() {
        media = nil
        party.playerChanged()
    }

    var position: Double { place.position + (isPaused ? 0 : (ProcessInfo.processInfo.systemUptime - place.at) * speed) }

    var watchSnapshot: WatchSnapshot {
        guard let media else { return WatchSnapshot() }
        return WatchSnapshot(media: media, position: position, duration: duration, paused: isPaused, speed: speed, ready: true)
    }

    func perform(_ command: WatchCommand) {
        let now = ProcessInfo.processInfo.systemUptime
        place = (position, now)
        switch command {
        case .open(let media):
            opened.append(media)
            guard finds else { return party.reportMissing() }
            self.media = media
            isPaused = true
            place = (party.position ?? 0, now)
        case .play: isPaused = false
        case .pause: isPaused = true
        case .seek(let position): place = (position, now)
        case .speed(let speed): self.speed = speed
        }
    }
}
