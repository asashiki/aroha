import Foundation
import Testing
@testable import ArohaCore

private let episode = WatchMedia(title: "a", episode: 1, bangumi: .init(subject: 1, episode: 1), duration: 1000)

@MainActor private final class QuietPlayer: WatchPlayer {
    var watchSnapshot = WatchSnapshot(media: episode, position: 10, duration: 1000, paused: true, ready: true)
    func perform(_ command: WatchCommand) {}
}

/// A scripted server that also answers clocks, sends broadcasts back, and notes when it heard what.
private final class Wire: WatchTransport, @unchecked Sendable {
    struct Up: Decodable { let t: String; let body: String?; let to: Int?; let keep: Bool?; let c: Int? }

    private struct Socket: WatchSocket {
        let inner: any WatchSocket
        let wire: Wire
        func send(_ text: String) async throws { wire.hear(text) }
        func receive() async throws -> String {
            do { return try await inner.receive() } catch { throw WatchSocketClosed(code: wire.code) }
        }
        func close() { inner.close() }
    }

    static let start = 1_798_118_400_000 - WatchClock.local()
    static var now: Double { start + WatchClock.local() }

    let script: ScriptedTransport
    private let lock = NSLock()
    private var lines: [(at: Double, up: Up)] = []
    private var closing: Int?

    var heard: [(at: Double, up: Up)] { lock.withLock { lines } }
    /// What the next end of a connection is blamed on.
    var code: Int? {
        get { lock.withLock { closing } }
        set { lock.withLock { closing = newValue } }
    }

    init(_ greeting: String?) { script = ScriptedTransport(greeting.map { [$0] }) }

    func open(_ url: URL) -> any WatchSocket { Socket(inner: script.open(url), wire: self) }

    private func hear(_ text: String) {
        let up = try! JSONDecoder().decode(Up.self, from: Data(text.utf8))
        #expect(text.utf8.count <= 16_384)
        lock.withLock { lines.append((WatchClock.local(), up)) }
        if let number = up.c { script.say(#"{"t":"clock","c":\#(number),"now":\#(Self.now)}"#) }
        if let body = up.body, up.to == nil { script.say(#"{"t":"msg","from":1,"seq":1,"now":\#(Self.now),"body":"\#(body)"}"#) }
    }
}

/// One member, at seat 1, whose voice events are written down.
@MainActor private final class Stage {
    let cipher: WatchCipher
    let player = QuietPlayer()
    let wire: Wire
    let party: WatchParty
    var events: [WatchVoiceEvent] = []
    var leftAt: Double?

    init(seats: [Int] = [1, 2, 3], greets: Bool = true) async {
        let invite = WatchInvite()
        cipher = WatchCipher(invite)
        let last = WatchRoomState(seat: 2, id: "first", change: [.media], media: episode, position: 10, at: Wire.now, paused: true)
        let kept = #"{"from":2,"seq":1,"now":\#(Wire.now),"body":"\#(cipher.seal(WatchMessage.state(last).encoded(seat: 2)!))"}"#
        wire = Wire(greets ? #"{"t":"welcome","seat":1,"now":\#(Wire.now),"seats":\#(seats),"last":\#(kept)}"# : nil)
        party = WatchParty(invite: invite, name: "me", player: player, transport: wire, now: WatchClock.local)
        party.onVoice = { [unowned self] event in
            events.append(event)
            if case .personLeft = event { leftAt = WatchClock.local() }
        }
        party.join()
        if greets { #expect(await eventually { !self.events.isEmpty }) }
    }

    func say(_ kind: String, _ seat: Int) { wire.script.say(#"{"t":"\#(kind)","seat":\#(seat)}"#) }

    /// A signal as a member who does not keep the rules could write it.
    func signal(_ text: String, from seat: Int, claiming other: Int? = nil, seq: Bool = false) {
        let plain = try! JSONSerialization.data(withJSONObject: ["v": 1, "k": "signal", "seat": other ?? seat, "data": text] as [String: Any])
        wire.script.say(#"{"t":"msg","from":\#(seat),\#(seq ? #""seq":7,"# : "")"now":\#(Wire.now),"body":"\#(cipher.seal(plain))"}"#)
    }

    /// The signals that have left, oldest first.
    var signals: [(at: Double, to: Int, text: String)] {
        wire.heard.compactMap { line in
            guard let to = line.up.to, case .signal(let text) = message(line.up, seq: nil) else { return nil }
            #expect(line.up.keep == nil)
            return (line.at, to, text)
        }
    }

    var states: [(at: Double, state: WatchRoomState)] {
        wire.heard.compactMap { line in if case .state(let state) = message(line.up, seq: 1) { (line.at, state) } else { nil } }
    }

    var questions: Int { wire.heard.count { $0.up.t == "relay" } }

    /// Returns when everything said before has been taken in.
    func settle() async {
        let count = events.count
        signal("settled", from: 2)
        #expect(await eventually { self.events.count > count })
    }

    private func message(_ up: Wire.Up, seq: Int?) -> WatchMessage? {
        up.body.flatMap(cipher.open).flatMap { WatchMessage($0, in: WatchEnvelope(from: 1, seq: seq, now: Wire.now, body: "")) }
    }
}

private func answer(urls: String = #"["turn:127.0.0.1:3478?transport=udp"]"#, username: String = #""u""#, credential: String = #""secret""#,
                    lasts: Double = 3_600_000, expires: String? = nil) -> String {
    #"{"t":"relay","relay":{"urls":\#(urls),"username":\#(username),"credential":\#(credential),"expires":\#(expires ?? "\(Wire.now + lasts)")}}"#
}

@Suite @MainActor struct WatchVoiceTests {
    // MARK: What voice chat is told

    @Test func eventsComeInOrderAlsoAcrossAReconnect() async throws {
        let stage = await Stage()
        stage.say("join", 2) // came back before the server noticed that they were gone
        stage.say("leave", 3)
        stage.say("join", 4)
        // Only a broken server would say these.
        stage.say("join", 1)
        stage.say("join", 9)
        stage.signal("hi", from: 4)
        #expect(await eventually { stage.events.count == 5 })
        stage.wire.script.hangUp()
        #expect(await eventually { stage.events.count == 7 })
        stage.party.leave()
        stage.party.leave()
        #expect(stage.events == [.joined(others: [2, 3]), .personJoined(2), .personLeft(3), .personJoined(4), .signal("hi", from: 4),
                                 .roomLost, .joined(others: [2, 3]), .roomLost])
    }

    @Test func aRoomThatEndsIsLostOnce() async throws {
        let stage = await Stage()
        stage.wire.code = WatchEnd.tooFast.rawValue
        stage.wire.script.hangUp()
        #expect(await eventually { stage.party.phase == .ended(.tooFast) })
        stage.party.leave()
        #expect(stage.events == [.joined(others: [2, 3]), .roomLost])
    }

    @Test func whatWasNeverJoinedIsNotLost() async throws {
        let stage = await Stage(greets: false)
        #expect(await eventually { stage.wire.script.times.count == 2 })
        stage.party.leave()
        #expect(stage.events.isEmpty)
    }

    // MARK: Signals

    @Test func signalsHaveALimitInBothDirections() async throws {
        let stage = await Stage()
        let most = String(repeating: "a", count: 8192), wide = String(repeating: "é", count: 4096)
        // As long as allowed, with the line ends and quotes such a text really has.
        let session = String(String(repeating: "a=candidate:1 1 udp 2113937151 \"192.0.2.1\" 5000\r\n", count: 200).prefix(8191 - 200))
        for text in [most, most + "a", wide, wide + "a", session] { stage.party.send(signal: text, to: 2) }
        // Within the limit, but not for the server once the escapes are written out.
        for text in ["\u{1}", "\""] { stage.party.send(signal: String(repeating: text, count: 8192), to: 2) }
        for seat in [1, 4, 0, 9] { stage.party.send(signal: "to nobody", to: seat) }
        stage.party.send(signal: "end", to: 3)
        #expect(await eventually { stage.signals.last?.text == "end" })
        #expect(stage.signals.map(\.text) == [most, wide, session, "end"])
        #expect(stage.signals.map(\.to) == [2, 2, 2, 3])
        // Counted on the wire too: reading them back would hide one that is too long.
        #expect(stage.wire.heard.count { $0.up.to != nil } == 4)

        stage.events = []
        stage.signal(most + "a", from: 2)
        stage.signal(wide + "a", from: 2)
        stage.signal("to everyone", from: 2, seq: true)
        stage.signal("from nobody here", from: 4)
        stage.signal("in another's name", from: 2, claiming: 3)
        stage.signal("my own", from: 1)
        stage.signal(most, from: 2)
        stage.signal(wide, from: 3)
        #expect(await eventually { stage.events.count >= 2 })
        #expect(stage.events == [.signal(most, from: 2), .signal(wide, from: 3)])
        stage.party.leave()
        stage.party.send(signal: "too late", to: 2)
    }

    @Test func aPauseDoesNotWaitForSignals() async throws {
        let stage = await Stage()
        #expect(await eventually { stage.party.state != nil })
        try await Task.sleep(for: .seconds(1))
        for number in 0..<60 { stage.party.send(signal: "s\(number)", to: 2) }
        try await Task.sleep(for: .seconds(1.5))
        for action in [WatchAction.play, .pause, .play] {
            let before = stage.states.count, pressed = WatchClock.local()
            stage.party.act(action)
            #expect(await eventually { stage.states.count > before })
            #expect(stage.states[before].at - pressed < 100)
            #expect(stage.states[before].state.paused == (action == .pause))
            try await Task.sleep(for: .milliseconds(600))
        }
        // Slowly, but in order and without losing any.
        let sent = stage.signals.map(\.text)
        #expect(sent == (0..<sent.count).map { "s\($0)" } && (10...20).contains(sent.count))
        stage.party.leave()
    }

    /// In virtual time: signals without end, and now and then something the viewer does.
    @Test(arguments: [350.0, 1000, 4000, .infinity]) func signalsLeaveRoomForEverythingElse(every pause: Double) {
        var pace = WatchPace(), now = 0.0, next = pause, all: [Double] = [], signals: [Double] = []
        while now < 60_000 {
            if now >= next {
                #expect(pace.take(at: now) == 0)
                all.append(now)
                next += pause
                continue
            }
            let wait = pace.take(at: now, signal: true)
            if wait == 0 {
                all.append(now)
                signals.append(now)
            }
            now = min(now + wait, max(next, now))
        }
        for start in all { #expect(all.count { $0 >= start && $0 < start + 10_000 } <= 45) }
        for start in signals { #expect(signals.count { $0 >= start && $0 < start + 10_000 } <= 30) }
        // Somebody operating every 350 ms uses up nearly everything there is.
        #expect(signals.count > (pause < 1000 ? 10 : 60))
    }

    @Test func whoeverTakesASeatDoesNotGetTheSignalsOfTheLast() async throws {
        let stage = await Stage()
        for number in 0..<20 { stage.party.send(signal: "s\(number)", to: number % 5 == 4 ? 3 : 2) }
        #expect(await eventually { stage.signals.count >= 5 })
        stage.say("leave", 2)
        stage.say("join", 2)
        #expect(await eventually { stage.events.last == .personJoined(2) })
        let left = try #require(stage.leftAt)
        stage.party.send(signal: "fresh", to: 2)
        #expect(await eventually(within: 8) { stage.signals.last?.text == "fresh" })
        // What was already on its way may still arrive; nothing that was waiting does.
        #expect(stage.signals.filter { $0.at > left + 100 && $0.to == 2 }.map(\.text) == ["fresh"])
        #expect(stage.signals.filter { $0.to == 3 }.map(\.text) == ["s4", "s9", "s14", "s19"])

        // Neither do they outlive the connection.
        for number in 0..<20 { stage.party.send(signal: "old\(number)", to: 3) }
        stage.wire.script.hangUp()
        #expect(await eventually { stage.events.last == .joined(others: [2, 3]) })
        let count = stage.signals.count
        stage.party.send(signal: "new", to: 3)
        #expect(await eventually { stage.signals.count > count })
        #expect(stage.signals.dropFirst(count).map(\.text) == ["new"])
        stage.party.leave()
    }

    // MARK: Relay

    @Test func aRelayIsAskedForOnceAndKept() async throws {
        let stage = await Stage()
        async let one = stage.party.relay()
        async let two = stage.party.relay()
        #expect(await eventually { stage.questions == 1 })
        try await Task.sleep(for: .milliseconds(100))
        stage.wire.script.say(answer())
        let relay = try #require(await one)
        #expect(await two == relay)
        #expect(relay.urls == ["turn:127.0.0.1:3478?transport=udp"] && relay.username == "u" && relay.credential == "secret")
        #expect(abs(relay.expires.timeIntervalSinceNow - 3600) < 2)
        #expect(await stage.party.relay() == relay)
        // A lost connection does not make it worse.
        stage.wire.script.hangUp()
        #expect(await eventually { stage.events.count == 3 })
        #expect(await stage.party.relay() == relay)
        #expect(stage.questions == 1)

        var shown = "\(relay) \(String(reflecting: relay))"
        dump(relay, to: &shown)
        #expect(!shown.contains("secret"))

        // Another room is another matter.
        stage.party.leave()
        #expect(await stage.party.relay() == nil)
        stage.party.join()
        #expect(await eventually { stage.party.phase == .connected })
        async let again = stage.party.relay()
        #expect(await eventually { stage.questions == 2 })
        stage.wire.script.say(#"{"t":"relay","relay":null}"#)
        #expect(await again == nil)
        stage.party.leave()
    }

    @Test func aRelayIsReplacedFiveMinutesBeforeItsEnd() async {
        let desk = WatchRelayDesk()
        let old = WatchRelay(urls: ["turn:a"], username: "u", credential: "old", expires: Date(timeIntervalSinceNow: 3600))
        var new = old
        new.credential = "new"
        #expect(await desk.relay(at: 0) { desk.answer(old, at: 0) } == old)
        #expect(await desk.relay(at: 54.9 * 60_000) { Issue.record("still good") } == old)
        #expect(await desk.relay(at: 55.1 * 60_000) { desk.answer(new, at: 55.1 * 60_000) } == new)
        #expect(await desk.relay(at: 100 * 60_000) { Issue.record("still good") } == new)
    }

    @Test func aQuestionWithoutAnswerEnds() async throws {
        let stage = await Stage()
        let asked = WatchClock.local()
        #expect(await stage.party.relay() == nil)
        #expect((4900..<15_000).contains(WatchClock.local() - asked))
        // The "none" for that question comes only now, when the next one is already asked.
        async let next = stage.party.relay()
        #expect(await eventually { stage.questions == 2 })
        stage.wire.script.say(#"{"t":"relay","relay":null}"#)
        await stage.settle()
        stage.wire.script.say(answer())
        #expect(await next != nil)
        stage.party.leave()
    }

    /// Not answering this is no reason to leave a server, unlike silence after a clock question.
    @Test func aServerThatIgnoresTheQuestionIsKept() async throws {
        let stage = await Stage()
        // Until the first clock questions are answered and nothing else is owed.
        try await Task.sleep(for: .seconds(1.5))
        #expect(await stage.party.relay() == nil)
        try await Task.sleep(for: .seconds(6))
        #expect(stage.wire.script.times.count == 1 && stage.party.phase == .connected)
        stage.party.leave()
    }

    /// A server that is asked again too soon says "none" at once, before the answer it is still working on.
    @Test func answersInTheWrongOrderAreTakenRight() async throws {
        let stage = await Stage()
        #expect(await stage.party.relay() == nil)
        async let next = stage.party.relay()
        #expect(await eventually { stage.questions == 2 })
        stage.wire.script.say(answer(username: #""first""#))
        #expect(await next?.username == "first")
        stage.wire.script.say(#"{"t":"relay","relay":null}"#)
        await stage.settle()
        #expect(await stage.party.relay()?.username == "first")
        #expect(stage.questions == 2)
        stage.party.leave()
    }

    @Test func aQuestionEndsWithItsConnection() async throws {
        let stage = await Stage()
        for end in [{ stage.wire.script.hangUp() }, { stage.party.leave() }] {
            #expect(await eventually { stage.party.phase == .connected })
            let before = stage.questions
            async let relay = stage.party.relay()
            #expect(await eventually { stage.questions > before })
            let ended = WatchClock.local()
            end()
            #expect(await relay == nil)
            #expect(WatchClock.local() - ended < 1000)
        }
    }

    @Test func whatNoRelayCanBeIsNone() async throws {
        let stage = await Stage()
        let long = String(repeating: "x", count: 513)
        let answers = [
            answer(urls: "[]"), answer(urls: #"["stun:a.example:3478","https://a.example","turn:","turn:a b","turn:a?transport=udp&x=1"]"#),
            answer(urls: "[1]"), answer(urls: #""turn:a""#), answer(urls: #"["turn:\#(long)"]"#),
            answer(username: #""""#), answer(username: #""a\nb""#), answer(username: "7"), answer(credential: #""\#(long)""#), answer(credential: "null"),
            answer(lasts: -1), answer(lasts: 49 * 3_600_000), answer(expires: "1e999"), answer(expires: "-1e300"), answer(expires: #""soon""#),
            #"{"t":"relay"}"#, #"{"t":"relay","relay":7}"#, #"{"t":"relay","relay":{}}"#,
        ]
        for (index, line) in answers.enumerated() {
            async let relay = stage.party.relay()
            try #require(await eventually(within: 2) { stage.questions == index + 1 }, "an answer before \(line.prefix(120)) was taken")
            stage.wire.script.say(line)
            #expect(await relay == nil, "\(line.prefix(120))")
        }
        async let relay = stage.party.relay()
        #expect(await eventually { stage.questions == answers.count + 1 })
        let good = (0..<12).map { #""turns:h\#($0).example:443?transport=tcp""# }.joined(separator: ",")
        stage.wire.script.say(answer(urls: #"["stun:a.example",\#(good),"turn:[2001:db8::1]:3478"]"#))
        #expect(await relay?.urls == (0..<10).map { "turns:h\($0).example:443?transport=tcp" })
        #expect(stage.party.phase == .connected)
        stage.party.leave()
    }
}

/// `TURN_URLS` and `TURN_SECRET` in the environment reach the server too, and then it has a relay to give.
@Suite(.enabled(if: LocalRoomServer.node != nil, "needs node to run the room server"))
@MainActor struct WatchVoiceServerTests {
    @Test func signalsPassThroughTheRealServer() async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let invite = server.invite(), player = QuietPlayer()
        final class Log { var events: [WatchVoiceEvent] = [] }
        func enter(_ name: String) async -> (WatchParty, Log) {
            let party = WatchParty(invite: invite, name: name, player: player), log = Log()
            party.onVoice = { log.events.append($0) }
            party.join()
            #expect(await eventually { party.phase == .connected })
            return (party, log)
        }
        let (a, atA) = await enter("a"), (b, atB) = await enter("b"), (c, atC) = await enter("c")
        #expect(await eventually { atA.events == [.joined(others: []), .personJoined(2), .personJoined(3)] })
        #expect(await eventually { atB.events == [.joined(others: [1]), .personJoined(3)] })
        #expect(atC.events == [.joined(others: [1, 2])])

        let offer = "v=0\r\no=- \"呼び出し\" 😀\r\n" + String(repeating: "x", count: 8000)
        a.send(signal: offer, to: 2)
        #expect(await eventually { atB.events.last == .signal(offer, from: 1) })
        b.send(signal: "answer", to: 1)
        for number in 0..<5 { b.send(signal: "\(number)", to: 1) }
        #expect(await eventually { atA.events.suffix(6) == ["answer", "0", "1", "2", "3", "4"].map { .signal($0, from: 2) } })

        c.leave()
        #expect(await eventually { atA.events.last == .personLeft(3) && atB.events.last == .personLeft(3) })
        #expect(atC.events == [.joined(others: [1, 2]), .roomLost])
        for party in [a, b] { party.leave() }
    }

    @Test func theRealServerAnswersAboutARelay() async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let player = QuietPlayer(), party = WatchParty(invite: server.invite(), name: "a", player: player)
        party.join()
        #expect(await eventually { party.phase == .connected })
        let asked = WatchClock.local(), relay = await party.relay()
        // Without an answer the question gives up after five seconds, and that is nil as well.
        #expect(WatchClock.local() - asked < 4900)
        let environment = ProcessInfo.processInfo.environment
        if let urls = environment["TURN_URLS"], environment["TURN_SECRET"] != nil {
            #expect(relay?.urls == urls.split(separator: ",").map(String.init))
            #expect(abs(try #require(relay).expires.timeIntervalSinceNow - 3600) < 5)
            #expect(await party.relay() == relay)
        } else {
            #expect(relay == nil)
        }
        #expect(party.phase == .connected)
        party.leave()
    }
}
