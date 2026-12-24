import Foundation
import Testing
@testable import ArohaVoice

@Suite struct VoiceSignalTests {
    private let me = String(repeating: "a", count: 32)
    private let them = String(repeating: "0", count: 31) + "f"

    private func sdp(candidates: Int, filler: Int = 0) -> String {
        var rows = ["v=0", "m=audio 9 UDP/TLS/RTP/SAVPF 111", "a=mid:0"]
        rows += (0..<candidates).map { "a=candidate:\($0) 1 udp 2122260223 192.168.1.\($0) 50000 typ host generation 0" }
        rows += ["a=end-of-candidates", "a=filler:" + String(repeating: "x", count: filler)]
        return rows.joined(separator: "\r\n") + "\r\n"
    }

    @Test func everyKindSurvivesTheTrip() {
        let candidate = VoiceSignal.Candidate(mid: "0", line: 0, sdp: "candidate:1 1 udp 1 10.0.0.1 9 typ host")
        let kinds: [VoiceSignal.Kind] = [.hello, .offer(1, sdp: sdp(candidates: 2)), .answer(7, sdp: "v=0\r\n\"quoted\" 中文"), .ice(3, [candidate]), .again(0)]
        for kind in kinds {
            let signal = VoiceSignal(id: me, to: them, kind: kind)
            #expect(VoiceSignal(text: signal.text) == signal)
        }
        let first = VoiceSignal(id: me, to: nil, kind: .hello)
        #expect(first.text == #"{"id":"\#(me)","t":"hello","v":1}"#)
        #expect(VoiceSignal(text: first.text) == first)
    }

    @Test func whatDoesNotFollowTheFormatIsDropped() {
        let ids = #""id":"\#(me)","to":"\#(them)""#
        let bad = [
            "", "[]", "hello",
            #"{"v":2,"t":"hello",\#(ids)}"#,
            #"{"t":"hello",\#(ids)}"#,
            #"{"v":1,"t":"bye",\#(ids)}"#,
            #"{"v":1,"t":"hello"}"#,
            #"{"v":1,"t":"hello","id":"abc"}"#,
            #"{"v":1,"t":"hello","id":"\#(me.uppercased())"}"#,
            #"{"v":1,"t":"hello","id":"\#(me)","to":5}"#,
            #"{"v":1,"t":"hello","id":"\#(me)","to":"abc"}"#,
            #"{"v":1,"t":"offer","id":"\#(me)","n":1,"sdp":"v=0"}"#,
            #"{"v":1,"t":"offer",\#(ids),"sdp":"v=0"}"#,
            #"{"v":1,"t":"offer",\#(ids),"n":0,"sdp":"v=0"}"#,
            #"{"v":1,"t":"offer",\#(ids),"n":2147483648,"sdp":"v=0"}"#,
            #"{"v":1,"t":"offer",\#(ids),"n":"1","sdp":"v=0"}"#,
            #"{"v":1,"t":"offer",\#(ids),"n":1}"#,
            #"{"v":1,"t":"answer",\#(ids),"n":1,"sdp":""}"#,
            #"{"v":1,"t":"ice",\#(ids),"n":1}"#,
            #"{"v":1,"t":"ice",\#(ids),"n":1,"c":[]}"#,
            #"{"v":1,"t":"ice",\#(ids),"n":1,"c":[{"mid":"0","line":0,"sdp":""}]}"#,
            #"{"v":1,"t":"again",\#(ids)}"#,
            #"{"v":1,"t":"again",\#(ids),"n":-1}"#,
            #"{"v":1,"t":"hello",\#(ids),"x":"\#(String(repeating: "x", count: VoiceSignal.maxBytes))"}"#,
        ]
        for text in bad { #expect(VoiceSignal(text: text) == nil, "\(text.prefix(120))") }
        #expect(VoiceSignal(text: #"{"v":1,"t":"again",\#(ids),"n":4,"later":{"x":[1]}}"#)?.kind == .again(4))
    }

    @Test func unusableCandidatesAreLeftOut() {
        let good = "candidate:1 1 udp 2122260223 192.168.1.7 50000 typ host generation 0"
        let good6 = "candidate:2 1 udp 2122260223 2001:db8::7 50000 typ host"
        let entries = [
            #"{"mid":"0","line":0,"sdp":""}"#,
            #"{"mid":"0","line":0,"sdp":"\#(good)"}"#,
            #"{"mid":"0","sdp":"\#(good)"}"#,
            #"{"mid":null,"line":0,"sdp":"\#(good)"}"#,
            #"{"mid":"0","line":-1,"sdp":"\#(good)"}"#,
            #"{"mid":"0","line":4294967296,"sdp":"\#(good)"}"#,
            #"{"mid":"0","line":0,"sdp":"a=\#(good)"}"#,
            #"{"mid":"0","line":0,"sdp":"candidate:1 1 udp 1 a1.example.com 5000 typ host"}"#,
            #"{"mid":"0","line":0,"sdp":"candidate:1 1 udp 1 4f2e.local 5000 typ host"}"#,
            #"{"mid":"0","line":0,"sdp":"candidate:1 1 udp 1 10.0.0.1\u0000.example.com 5000 typ host"}"#,
            #"{"mid":"0","line":0,"sdp":"candidate:1 1 udp  10.0.0.1 example.com 5000 typ host"}"#,
            #"{"mid":"0","line":0,"sdp":"candidate:"}"#,
            #"7"#,
            #"{"mid":"0","line":0,"sdp":"\#(good6)"}"#,
        ]
        let text = #"{"v":1,"t":"ice","id":"\#(me)","to":"\#(them)","n":1,"c":[\#(entries.joined(separator: ","))]}"#
        #expect(VoiceSignal(text: text)?.kind == .ice(1, [.init(mid: "0", line: 0, sdp: good), .init(mid: "0", line: 0, sdp: good6)]))
    }

    @Test func aLongDescriptionGivesUpItsCandidates() throws {
        let whole = VoiceSignal(id: me, to: them, kind: .offer(5, sdp: sdp(candidates: 20)))
        #expect(whole.fitted() == [whole])

        let long = VoiceSignal(id: me, to: them, kind: .offer(5, sdp: sdp(candidates: 200)))
        let parts = long.fitted()
        #expect(parts.count > 2)
        #expect(parts.allSatisfy { $0.text.utf8.count <= VoiceSignal.maxBytes && $0.id == me && $0.to == them })
        #expect(parts.first?.kind == .offer(5, sdp: sdp(candidates: 0).replacingOccurrences(of: "a=end-of-candidates\r\n", with: "")))
        let candidates = parts.dropFirst().flatMap { part -> [VoiceSignal.Candidate] in
            guard case .ice(5, let candidates) = part.kind else { return [] }
            return candidates
        }
        #expect(candidates.count == 200)
        #expect(candidates.last == .init(mid: "0", line: 0, sdp: "candidate:199 1 udp 2122260223 192.168.1.199 50000 typ host generation 0"))
    }

    @Test func whatCannotFitIsNotSent() {
        #expect(VoiceSignal(id: me, to: them, kind: .answer(1, sdp: sdp(candidates: 1, filler: 9000))).fitted().isEmpty)
    }
}
