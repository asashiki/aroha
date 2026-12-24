import Foundation
import Testing
@testable import ArohaCore

private func envelope(from seat: Int = 2, now: Double = 1_798_118_400_000) -> WatchEnvelope {
    WatchEnvelope(from: seat, seq: 1, now: now, body: "")
}

private func read(_ json: String, from seat: Int = 2) -> WatchMessage? {
    WatchMessage(Data(json.utf8), in: envelope(from: seat))
}

@Suite struct WatchWireTests {
    @Test func readsWhatTheServerSends() {
        let last = #"{"t":"msg","from":3,"seq":7,"now":90,"body":"AAAA"}"#
        #expect(WatchDown(#"{"t":"welcome","seat":2,"now":100.5,"seats":[1,2],"last":null}"#)
            == .welcome(seat: 2, now: 100.5, seats: [1, 2], last: nil))
        #expect(WatchDown(#"{"t":"welcome","seat":2,"now":100,"seats":[1,2],"last":\#(last)}"#)
            == .welcome(seat: 2, now: 100, seats: [1, 2], last: WatchEnvelope(from: 3, seq: 7, now: 90, body: "AAAA")))
        #expect(WatchDown(last) == .message(WatchEnvelope(from: 3, seq: 7, now: 90, body: "AAAA")))
        #expect(WatchDown(#"{"t":"msg","from":3,"now":90,"body":"AAAA"}"#) == .message(WatchEnvelope(from: 3, now: 90, body: "AAAA")))
        #expect(WatchDown(#"{"t":"join","seat":4}"#) == .join(4))
        #expect(WatchDown(#"{"t":"leave","seat":4}"#) == .leave(4))
        #expect(WatchDown(#"{"t":"clock","c":5,"now":7}"#) == .clock(5, now: 7))
        for text in ["", "[]", "1", #"{"t":"later"}"#, #"{"t":"msg","from":1}"#, #"{"t":"clock","c":1}"#, #"{"t":"join"}"#] {
            #expect(WatchDown(text) == nil)
        }
        // A welcome is worth more than what comes with it.
        for last in ["{}", "5", #"{"t":"msg","from":3,"seq":7,"now":1e300,"body":"AAAA"}"#] {
            #expect(WatchDown(#"{"t":"welcome","seat":1,"now":5,"seats":[1],"last":\#(last)}"#) == .welcome(seat: 1, now: 5, seats: [1], last: nil))
        }
    }

    @Test func timesNoServerCanHaveAreRefused() {
        // Two finite times this far apart make an infinite position.
        for now in ["1.7e308", "-1.7e308", "-1", "1.1e15", "1e999"] {
            #expect(WatchDown(#"{"t":"welcome","seat":1,"now":\#(now),"seats":[1],"last":null}"#) == nil)
            #expect(WatchDown(#"{"t":"clock","c":1,"now":\#(now)}"#) == nil)
            #expect(WatchDown(#"{"t":"msg","from":1,"seq":1,"now":\#(now),"body":"AAAA"}"#) == nil)
        }
        // And if a number does get out of hand, it costs a message and not the app.
        let state = WatchRoomState(seat: 1, id: "a", media: WatchMedia(title: "x"), position: .infinity, at: 0)
        #expect(WatchMessage.state(state).encoded(seat: 1) == nil)
    }

    @Test func aStateCountsOnlyWhenEverybodyGotIt() throws {
        let state = WatchRoomState(seat: 2, id: "a", media: WatchMedia(title: "x"), position: 1, at: 1_798_118_400_000)
        let data = try #require(WatchMessage.state(state).encoded(seat: 2))
        #expect(WatchMessage(data, in: envelope()) == .state(state))
        #expect(WatchMessage(data, in: WatchEnvelope(from: 2, now: 1_798_118_400_000, body: "")) == nil)
    }

    @Test func writesWhatTheServerAccepts() {
        #expect(WatchUp.clock(3) == #"{"t":"clock","c":3}"#)
        #expect(WatchUp.send("Ab_-") == #"{"t":"send","body":"Ab_-"}"#)
        #expect(WatchUp.send("Ab", keep: true) == #"{"t":"send","body":"Ab","keep":true}"#)
        #expect(WatchUp.send("Ab", to: 4) == #"{"t":"send","body":"Ab","to":4}"#)
    }

    @Test func messagesKeepTheAgreedShape() throws {
        for (message, kind) in [(WatchMessage.hello(name: "小明"), "hello"), (.chat(id: "a", text: "第一行\n第二行"), "chat"),
                                (.status(WatchStatus(ready: true, media: .missing, muted: false)), "status")] {
            let data = try #require(message.encoded(seat: 2))
            let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(object["v"] as? Int == 1 && object["k"] as? String == kind && object["seat"] as? Int == 2)
            #expect(WatchMessage(data, in: envelope()) == message)
            #expect(WatchMessage(data, in: envelope(from: 1)) == nil, "written in another seat's name")
        }
        #expect(read(#"{"v":1,"k":"status","seat":2,"ready":false,"media":"other","muted":true}"#)
            == .status(WatchStatus(ready: false, media: .other, muted: true)))
    }

    @Test func onlyAnEndThatCanBeOneCounts() throws {
        let ends: [(field: String, end: Double?)] = [
            ("", nil), (#","end":1420.5"#, 1420.5), (#","end":0"#, 0), (#","end":360000"#, 360_000), (#","end":null"#, nil), (#","end":"7""#, nil),
            (#","end":true"#, nil), (#","end":[1]"#, nil), (#","end":-0.1"#, nil), (#","end":360000.1"#, nil), (#","end":1e999"#, nil),
        ]
        for (field, end) in ends {
            #expect(read(#"{"v":1,"k":"status","seat":2,"ready":true,"media":"same","muted":false\#(field)}"#)
                == .status(WatchStatus(ready: true, media: .same, muted: false, end: end)), "\(field)")
        }
        for end in [nil, 1417.5] {
            let status = WatchMessage.status(WatchStatus(ready: true, media: .same, muted: false, end: end))
            let data = try #require(status.encoded(seat: 2))
            #expect(WatchMessage(data, in: envelope()) == status)
            #expect(String(decoding: data, as: UTF8.self).contains("end") == (end != nil))
        }
    }

    @Test func brokenMessagesAreDropped() {
        for json in [
            "", "null", "[]", #"{"v":2,"k":"hello","seat":2,"name":"x"}"#, #"{"v":1,"k":"hello","seat":2}"#,
            #"{"v":1,"k":"hello","seat":2,"name":5}"#, #"{"v":1,"k":"chat","seat":2,"id":"","text":"x"}"#, #"{"v":1,"k":"chat","seat":2,"id":"a","text":" \n "}"#,
            #"{"v":1,"k":"chat","seat":2,"id":"\#(String(repeating: "a", count: 65))","text":"x"}"#,
            #"{"v":1,"k":"status","seat":2,"ready":1,"media":"same","muted":true}"#, #"{"v":1,"k":"state","seat":2}"#,
        ] {
            #expect(read(json) == nil, "\(json)")
        }
        // Not broken, only newer than this version.
        #expect(read(#"{"v":1,"k":"later","seat":2}"#) == .other)
    }

    @Test func textFromOthersIsMadeSafe() {
        #expect(read(#"{"v":1,"k":"hello","seat":2,"name":"a\u0000\u001b[31m\u202eb\n\u2028c "}"#) == .hello(name: "a[31mb c"))
        #expect(read(#"{"v":1,"k":"hello","seat":2,"name":"\#(String(repeating: "名", count: 100))"}"#)
            == .hello(name: String(repeating: "名", count: 24)))
        #expect(WatchMessage.name("👨‍👩‍👧‍👦 家") == "👨‍👩‍👧‍👦 家")
        #expect(WatchMessage.chat(" 一\r\n\n二\u{7}\u{2028}三\n ") == "一\n二\n三")
        // One character made of thousands of marks.
        #expect(WatchMessage.name("a" + String(repeating: "\u{0301}", count: 10_000)).unicodeScalars.count == 24)
        // Nothing to see is nothing at all, and direction marks do not reach the neighbours.
        for blank in ["\u{2060}\u{FEFF}", "\u{200B}", "\u{3164}", "\u{200E}", "\u{00AD}", "\u{2800}", "\u{200D}", "\u{E0041}", " \u{2800} \n"] {
            #expect(WatchMessage.name(blank).isEmpty && WatchMessage.chat(blank).isEmpty, "\(blank.unicodeScalars.map(\.value))")
            #expect(read(#"{"v":1,"k":"chat","seat":2,"id":"a","text":"\#(blank.replacingOccurrences(of: "\n", with: "\\n"))"}"#) == nil)
        }
        #expect(WatchMessage.name("\u{200F}明\u{061C}小\u{200E}") == "明小")
    }

    @Test func theLongestChatFitsIntoOneMessage() throws {
        let cipher = WatchCipher(WatchInvite())
        for filler in ["字", "👨‍👩‍👧‍👦", "\"\\"] {
            let text = WatchMessage.chat(String(repeating: filler, count: 2000))
            let line = WatchUp.send(cipher.seal(try #require(WatchMessage.chat(id: UUID().uuidString, text: text).encoded(seat: 4))))
            #expect(line.utf8.count <= 16_384, "\(filler)")
        }
    }
}
