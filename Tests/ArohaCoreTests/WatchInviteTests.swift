import CryptoKit
import Foundation
import Testing
@testable import ArohaCore

private let secret = "AAECAwQFBgcICQoLDA0ODw"

@Suite struct WatchInviteTests {
    // Computed with Node's crypto, not with this code; the same values are in docs/WATCH_PROTOCOL.md.
    @Test func derivesRoomAndKeyLikeOtherImplementations() throws {
        let invite = try #require(WatchInvite("https://aroha.win/watch#\(secret)"))
        #expect(invite.room == "d645354f31056ee5c21dcc9669e15704")
        #expect(invite.key.withUnsafeBytes { Data($0) }
            == Data(hex: "cef9b71539ff1eeb8bf281fa6a55b87cfc85e1c25b121cc82c5ba48e3199f0cd"))
    }

    @Test func opensAndSealsTheFixedMessage() throws {
        let cipher = WatchCipher(try #require(WatchInvite("aroha://watch/\(secret)")))
        let plain = Data(#"{"v":1,"k":"chat","seat":1,"id":"c1","text":"一起看"}"#.utf8)
        let body = "oKGio6SlpqeoqaqrK_JWvoUGfq4Mhn8-Ql42BSAnf_caYGUpuzbijLCRoBdLs3sj_yO00Csg6mxh1cDOiOLq5iC5ajUFIQYlc-GrrkUPefYJy76F"
        #expect(cipher.open(body) == plain)
        #expect(cipher.seal(plain, nonce: try .init(data: Data(hex: "a0a1a2a3a4a5a6a7a8a9aaab"))) == body)
    }

    @Test func sealedMessagesOpenOnlyInTheirRoomAndUnchanged() {
        let invite = WatchInvite(), cipher = WatchCipher(invite)
        let body = cipher.seal(Data("hello".utf8))
        #expect(cipher.open(body) == Data("hello".utf8))
        #expect(cipher.seal(Data("hello".utf8)) != body)
        #expect(WatchCipher(WatchInvite()).open(body) == nil)
        var bytes = Array(body)
        bytes[20] = bytes[20] == "A" ? "B" : "A"
        #expect(cipher.open(String(bytes)) == nil)
        for bad in ["", "AAAA", "***", body + "=", String(body.dropLast(4))] { #expect(cipher.open(bad) == nil) }
    }

    @Test(arguments: [
        ("https://aroha.win/watch#\(secret)", WatchInvite.defaultHost),
        ("aroha://watch/\(secret)", WatchInvite.defaultHost),
        ("来一起看！https://aroha.win/watch#\(secret)，快点", WatchInvite.defaultHost),
        ("(HTTPS://Aroha.win/watch#\(secret))", WatchInvite.defaultHost),
        ("https://aroha.win/watch#\(secret)&s=Watch.Example.com", "watch.example.com"),
        ("https://aroha.win/watch#\(secret)&s=watch.example.com:8443.", "watch.example.com:8443"),
        ("aroha://watch/\(secret)?s=127.0.0.1:8787\n等你", "127.0.0.1:8787"),
        ("aroha://watch/\(secret)?s=%5B::1%5D%3A8787", "[::1]:8787"),
        ("aroha://watch/\(secret)?x=1&s=nas.local", "nas.local"),
        ("(https://aroha.win/watch#\(secret)&s=my.example)", "my.example"),
        ("\"https://aroha.win/watch#\(secret)&s=my.example:81\".", "my.example:81"),
        ("[https://aroha.win/watch#\(secret)&s=my.example]", "my.example"),
        ("(aroha://watch/\(secret)?s=[::1]:80)", "[::1]:80"),
        ("https://aroha.win/watch#\(secret)&amp;s=my.example", "my.example"),
        ("https://aroha.win/watch#\(secret)&s=my.example快来", "my.example"),
        ("https://aroha.win/watch#\(secret)&s=my.example。快来", "my.example"),
    ])
    func readsPastedLinks(text: String, host: String) throws {
        let invite = try #require(WatchInvite(text))
        #expect(invite.host == host)
        #expect(invite.secret.base64URL == secret)
    }

    @Test(arguments: [
        "", secret, "https://aroha.win/watch", "https://aroha.win/watch#short", "https://aroha.win/watch#\(secret)A",
        "https://evil.example/watch#\(secret)", "http://aroha.win/watch#\(secret)", "https://aroha.win.evil.example/watch#\(secret)",
        "aroha://watch/\(secret)?s=", "aroha://watch/\(secret)?s=user@evil.example", "aroha://watch/\(secret)?s=user:pw@evil.example",
        "aroha://watch/\(secret)?s=example.com/path", "aroha://watch/\(secret)?s=example.com%2Fpath", "aroha://watch/\(secret)?s=example.com%23",
        "aroha://watch/\(secret)?s=example.com:0", "aroha://watch/\(secret)?s=example.com:65536", "aroha://watch/\(secret)?s=example.com:",
        "aroha://watch/\(secret)?s=wss://example.com", "aroha://watch/\(secret)?s=-example.com", "aroha://watch/\(secret)?s=a..b",
        "aroha://watch/\(secret)?s=::1",
        // Names in other scripts have to be written in punycode; the ASCII part alone is another server.
        "https://aroha.win/watch#\(secret)&s=nas.例子.cn", "https://aroha.win/watch#\(secret)&s=watch.例子.com 来",
        "https://aroha.win/watch#\(secret)&s=nas例子.cn", "https://aroha.win/watch#\(secret)&s=例子.cn",
        "https://aroha.win/watch#\(secret)&#38;s=my.example",
    ])
    func refusesOtherTexts(text: String) {
        #expect(WatchInvite(text) == nil)
    }

    @Test func writtenLinksReadBackTheSame() throws {
        for invite in [WatchInvite(), try #require(WatchInvite(host: "nas.example:8443")), try #require(WatchInvite(host: "[::1]:80"))] {
            #expect(WatchInvite(invite.webURL.absoluteString) == invite)
            #expect(WatchInvite(invite.appURL.absoluteString) == invite)
        }
        #expect(WatchInvite() != WatchInvite())
        #expect(!WatchInvite().webURL.absoluteString.contains("s="))
        #expect(WatchInvite(host: "example.com/x") == nil)
    }

    @Test func onlyThisMacIsReachedWithoutEncryption() throws {
        for (host, scheme) in [("localhost:1", "ws"), ("127.0.0.1", "ws"), ("[::1]:9", "ws"), ("localhost.evil.example", "wss"),
                               ("127.0.0.10", "wss"), ("[::2]", "wss"), ("192.168.1.2:80", "wss"), ("watch.aroha.win", "wss")] {
            let url = try #require(WatchInvite(host: host)).socketURL(member: "m")
            #expect(url.scheme == scheme, "\(host)")
        }
        let url = try #require(WatchInvite("aroha://watch/\(secret)")).socketURL(member: "0f")
        #expect(url.absoluteString == "wss://watch.aroha.win/v1/rooms/d645354f31056ee5c21dcc9669e15704?member=0f")
    }

    @Test func printingAnInviteHidesTheSecret() throws {
        let invite = try #require(WatchInvite("aroha://watch/\(secret)"))
        var dumped = ""
        dump(invite, to: &dumped)
        for text in ["\(invite)", String(reflecting: invite), dumped, "\([invite])"] {
            #expect(!text.contains(secret) && !text.contains(invite.room) && !text.contains("16 bytes"))
        }
    }
}

extension Data {
    init(hex: String) {
        let digits = Array(hex)
        self.init(stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...$0 + 1]), radix: 16)! })
    }
}
