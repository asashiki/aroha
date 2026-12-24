import Foundation

/// One message between two people's voice modules. The format is described in docs/WATCH_VOICE.md.
struct VoiceSignal: Equatable, Sendable {
    struct Candidate: Codable, Equatable, Sendable {
        var mid: String
        var line: Int
        var sdp: String

        /// Whether WebRTC may see this. It stops the app at an empty text, which browsers send when they have found
        /// everything, and looks up any host name that stands in place of the address.
        static func isUsable(_ sdp: String) -> Bool {
            guard sdp.hasPrefix("candidate:") else { return false }
            let fields = sdp.split(separator: " ", maxSplits: 5, omittingEmptySubsequences: false)
            // An empty field would leave it open which one is the address, a zero byte would hide the rest of it.
            guard fields.count > 5, !fields[..<5].contains(where: \.isEmpty), !fields[4].utf8.contains(0) else { return false }
            var address = in6_addr()
            return inet_pton(AF_INET, String(fields[4]), &address) == 1 || inet_pton(AF_INET6, String(fields[4]), &address) == 1
        }
    }

    enum Kind: Equatable, Sendable {
        case hello
        case offer(Int, sdp: String)
        case answer(Int, sdp: String)
        case ice(Int, [Candidate])
        case again(Int)
    }

    /// The room quotes, encrypts and base64-encodes this text into a frame of 16384 bytes.
    static let maxBytes = 8192

    var id: String
    var to: String?
    var kind: Kind
}

extension VoiceSignal {
    private struct Wire: Codable {
        var v: Int
        var t: String
        var id: String
        var to: String?
        var n: Int?
        var sdp: String?
        var c: [Entry]?
    }

    /// One that does not decode must not take the others with it.
    private struct Entry: Codable {
        let candidate: Candidate?
        init(_ candidate: Candidate) { self.candidate = candidate }
        init(from decoder: any Decoder) { candidate = try? Candidate(from: decoder) }
        func encode(to encoder: any Encoder) throws { try candidate?.encode(to: encoder) }
    }

    /// Nil for anything that does not follow the format.
    init?(text: String) {
        guard text.utf8.count <= Self.maxBytes,
              let wire = try? JSONDecoder().decode(Wire.self, from: Data(text.utf8)),
              wire.v == 1, Self.isInstance(wire.id), wire.to.map(Self.isInstance) ?? true
        else { return nil }
        id = wire.id
        to = wire.to
        if wire.t == "hello" {
            kind = .hello
            return
        }
        guard wire.to != nil, let number = wire.n, number < 1 << 31 else { return nil }
        switch (wire.t, wire.sdp, wire.c) {
        case ("offer", let sdp?, _) where number > 0 && !sdp.isEmpty: kind = .offer(number, sdp: sdp)
        case ("answer", let sdp?, _) where number > 0 && !sdp.isEmpty: kind = .answer(number, sdp: sdp)
        case ("ice", _, let entries?) where number > 0:
            let usable = entries.compactMap(\.candidate).filter { 0...Int(Int32.max) ~= $0.line && Candidate.isUsable($0.sdp) }
            guard !usable.isEmpty else { return nil }
            kind = .ice(number, usable)
        case ("again", _, _) where number >= 0: kind = .again(number)
        default: return nil
        }
    }

    var text: String {
        var wire = Wire(v: 1, t: "", id: id, to: to)
        switch kind {
        case .hello: wire.t = "hello"
        case .offer(let number, let sdp): (wire.t, wire.n, wire.sdp) = ("offer", number, sdp)
        case .answer(let number, let sdp): (wire.t, wire.n, wire.sdp) = ("answer", number, sdp)
        case .ice(let number, let candidates): (wire.t, wire.n, wire.c) = ("ice", number, candidates.map { Entry($0) })
        case .again(let number): (wire.t, wire.n) = ("again", number)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Strings and integers always encode.
        return String(decoding: try! encoder.encode(wire), as: UTF8.self)
    }

    /// The same news in messages that each fit the limit. A description that is too long gives up its candidates,
    /// which follow in messages of their own. Empty when even that does not help.
    func fitted() -> [VoiceSignal] {
        // Escaping at most doubles SDP text, so short ones need no trial encoding.
        guard roughBytes > Self.maxBytes / 2 - 256, text.utf8.count > Self.maxBytes else { return [self] }
        var short = self
        switch kind {
        case .offer(let number, let sdp):
            let (bare, candidates) = Self.takeCandidates(from: sdp)
            short.kind = .offer(number, sdp: bare)
            return short.followed(by: candidates, number: number)
        case .answer(let number, let sdp):
            let (bare, candidates) = Self.takeCandidates(from: sdp)
            short.kind = .answer(number, sdp: bare)
            return short.followed(by: candidates, number: number)
        case .ice(let number, let candidates) where candidates.count > 1:
            let half = candidates.count / 2
            return [candidates[..<half], candidates[half...]].flatMap { part in
                VoiceSignal(id: id, to: to, kind: .ice(number, Array(part))).fitted()
            }
        case .hello, .ice, .again: return []
        }
    }

    private func followed(by candidates: [Candidate], number: Int) -> [VoiceSignal] {
        guard !candidates.isEmpty, text.utf8.count <= Self.maxBytes else { return [] }
        return [self] + VoiceSignal(id: id, to: to, kind: .ice(number, candidates)).fitted()
    }

    private var roughBytes: Int {
        switch kind {
        case .hello, .again: 0
        case .offer(_, let sdp), .answer(_, let sdp): sdp.utf8.count
        case .ice(_, let candidates): candidates.reduce(0) { $0 + $1.sdp.utf8.count + $1.mid.utf8.count + 32 }
        }
    }

    private static func takeCandidates(from sdp: String) -> (bare: String, candidates: [Candidate]) {
        var bare = "", candidates: [Candidate] = [], pending: [String] = []
        var line = -1, mid = ""
        func section() { candidates += pending.map { Candidate(mid: mid, line: max(line, 0), sdp: $0) } }
        for row in sdp.split(whereSeparator: \.isNewline) {
            if row.hasPrefix("m=") {
                section()
                pending = []
                line += 1
                mid = ""
            }
            if row.hasPrefix("a=mid:") { mid = String(row.dropFirst(6)) }
            if row.hasPrefix("a=candidate:") {
                pending.append(String(row.dropFirst(2)))
            } else if row != "a=end-of-candidates" {
                bare += row + "\r\n"
            }
        }
        section()
        return (bare, candidates)
    }

    private static func isInstance(_ id: String) -> Bool {
        id.utf8.count == 32 && id.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }
}
