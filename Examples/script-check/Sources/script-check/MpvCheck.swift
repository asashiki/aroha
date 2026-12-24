import Foundation
import Libmpv
@testable import ArohaPluginSDK

/// Serves real and forged subtitles to a module and hands what it offers to the linked libmpv.
@MainActor func mpvCheck() async throws -> [String] {
    var out: [String] = []
    func expect(_ name: String, _ ok: Bool, _ detail: String = "") { out.append((ok ? "ok   " : "FAIL ") + name + (ok ? "" : ": \(detail)")) }

    let ass = """
        [Script Info]
        ScriptType: v4.00+

        [V4+ Styles]
        Format: Name, Fontname, Fontsize
        Style: Default,Arial,20

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,你好

        """
    let srt = "1\n00:00:01,000 --> 00:00:02,000\n你好\n\n2\n00:00:03,000 --> 00:00:04,000\n再见\n"
    let vtt = "WEBVTT\n\n00:00:01.000 --> 00:00:02.000\n你好\n"
    func utf16(_ text: String, big: Bool) -> Data { Data(big ? [0xFE, 0xFF] : [0xFF, 0xFE]) + text.data(using: big ? .utf16BigEndian : .utf16LittleEndian)! }
    let good: [(name: String, codec: String, body: Data)] = [
        ("ass", "ass", Data(ass.utf8)), ("ass-bom", "ass", Data("\u{FEFF}\(ass)".utf8)), ("ass-16le", "ass", utf16(ass, big: false)), ("ass-16be", "ass", utf16(ass, big: true)),
        ("srt", "subrip", Data(srt.utf8)), ("srt-crlf", "subrip", Data(srt.replacingOccurrences(of: "\n", with: "\r\n").utf8)),
        ("srt-bom", "subrip", Data("\u{FEFF}\(srt)".utf8)), ("srt-16le", "subrip", utf16(srt, big: false)),
        ("vtt", "webvtt", Data(vtt.utf8)), ("vtt-bom", "webvtt", Data("\u{FEFF}\(vtt)".utf8)),
    ]
    // FFmpeg opens each of the first four as SDP, which joins a multicast group and binds UDP ports.
    let session = "v=0\no=- 0 0 IN IP4 127.0.0.1\ns=x\nc=IN IP4 239.255.77.77/4\nt=0 0\nm=video 45006 RTP/AVP 96\n"
    let bad = ["WEBVTTX\n", "[script infoX\n", "00:00:01,000 -->\n", "1\n00:01.000 -->\n", "WEBVTT\n\n", "[Script Info]\n", srt].map { Data(($0 + session).utf8) }

    let bodies = Dictionary(uniqueKeysWithValues: good.map { ("/" + $0.name, $0.body) } + bad.enumerated().map { ("/bad\($0)", $1) })
    let server = try await LoopbackServer { path in LoopbackServer.reply(bodies[path] ?? Data()) }
    let script = try Script(hosts: ["config:server"])
    script.context.settings.setAddress("server", "http://127.0.0.1:\(server.port)")
    defer { script.close(); server.stop() }
    func offer(_ names: [String]) async -> [(name: String, file: URL)] {
        let list = names.map { "{ url: aroha.settings.get('server') + '/\($0)', title: '\($0)' }" }.joined(separator: ", ")
        return await script.tracks("[\(list)]").map { ($0.title, $0.url) }
    }
    let forged = await offer(bad.indices.map { "bad\($0)" })
    expect("forged subtitles were fetched", bad.indices.allSatisfy { server.received.contains("GET /bad\($0) ") })
    expect("and never offered to mpv", forged.isEmpty, "\(forged)")
    let offered = await offer(good.map(\.name))
    expect("real subtitles are offered", offered.map(\.name) == good.map(\.name), "\(offered.map(\.name))")

    // A second of silence to add them to.
    let wav = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-check-\(UUID().uuidString).wav")
    func little(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    let parts: [Data] = [Data("RIFF".utf8), little(8036), Data("WAVEfmt ".utf8), little(16), Data([1, 0, 1, 0]), little(8000), little(8000), Data([1, 0, 8, 0]),
                         Data("data".utf8), little(8000), Data(repeating: 0x80, count: 8000)]
    try parts.reduce(Data(), +).write(to: wav)
    defer { try? FileManager.default.removeItem(at: wav) }

    guard let mpv = mpv_create() else { throw CheckError("mpv_create") }
    defer { mpv_terminate_destroy(mpv) }
    for (name, value) in ["config": "no", "vo": "null", "ao": "null", "vid": "no", "idle": "yes", "pause": "yes", "terminal": "no"] { mpv_set_option_string(mpv, name, value) }
    guard mpv_initialize(mpv) >= 0 else { throw CheckError("mpv_initialize") }
    func command(_ arguments: String...) -> Int32 {
        var pointers: [UnsafePointer<CChar>?] = arguments.map { UnsafePointer(strdup($0)) } + [nil]
        defer { for pointer in pointers { free(UnsafeMutablePointer(mutating: pointer)) } }
        return mpv_command(mpv, &pointers)
    }
    func property(_ name: String) -> String {
        guard let text = mpv_get_property_string(mpv, name) else { return "" }
        defer { mpv_free(text) }
        return String(cString: text)
    }
    _ = command("loadfile", wav.path)
    let deadline = Date.now + 10
    while Date.now < deadline, mpv_wait_event(mpv, 0.1).pointee.event_id != MPV_EVENT_FILE_LOADED {}
    for (track, wanted) in zip(offered, good) {
        let status = command("sub-add", track.file.path, "select", track.name)
        let last = (Int(property("track-list/count")) ?? 0) - 1
        let codec = property("track-list/\(last)/codec")
        expect("mpv loads \(track.name)", status >= 0 && property("track-list/\(last)/title") == track.name && codec == wanted.codec, "status \(status), codec \(codec)")
    }
    return out
}
