import Foundation

// MARK: Between client and server

/// A message as the server passed it on.
struct WatchEnvelope: Decodable, Equatable, Sendable {
    let from: Int
    /// Missing when the message was meant for one seat only.
    var seq: Int?
    let now: Double
    let body: String
}

enum WatchDown: Equatable, Sendable {
    case welcome(seat: Int, now: Double, seats: [Int], last: WatchEnvelope?)
    case join(Int), leave(Int)
    case message(WatchEnvelope)
    case clock(Int, now: Double)
    /// nil: the server has none, or gives none.
    case relay(WatchRelayOffer?)

    private struct Frame: Decodable { let t: String; let seat: Int?; let now: Double?; let seats: [Int]?; let c: Int? }
    private struct Kept: Decodable { let last: WatchEnvelope }
    private struct Answer: Decodable { let relay: WatchRelayOffer }

    /// nil for anything this version does not know, and for a time no server can have: calculating with it would
    /// reach infinity.
    init?(_ text: String) {
        let data = Data(text.utf8), decoder = JSONDecoder(), times = 0...1e15
        guard let frame = try? decoder.decode(Frame.self, from: data), times.contains(frame.now ?? 0) else { return nil }
        switch (frame.t, frame.seat, frame.now) {
        case ("welcome", let seat?, let now?):
            // What cannot be read counts as nothing kept.
            let last = (try? decoder.decode(Kept.self, from: data))?.last
            self = .welcome(seat: seat, now: now, seats: frame.seats ?? [seat], last: last.flatMap { times.contains($0.now) ? $0 : nil })
        case ("join", let seat?, _): self = .join(seat)
        case ("leave", let seat?, _): self = .leave(seat)
        case ("msg", _, _):
            guard let envelope = try? decoder.decode(WatchEnvelope.self, from: data) else { return nil }
            self = .message(envelope)
        case ("clock", _, let now?):
            guard let number = frame.c else { return nil }
            self = .clock(number, now: now)
        case ("relay", _, _): self = .relay((try? decoder.decode(Answer.self, from: data))?.relay)
        default: return nil
        }
    }
}

enum WatchUp {
    static func clock(_ number: Int) -> String { #"{"t":"clock","c":\#(number)}"# }
    static let relay = #"{"t":"relay"}"#

    /// `body` is base64url, so nothing in it needs escaping.
    static func send(_ body: String, keep: Bool = false, to seat: Int? = nil) -> String {
        #"{"t":"send","body":"\#(body)"\#(keep ? #","keep":true"# : "")\#(seat.map { #","to":\#($0)"# } ?? "")}"#
    }
}

// MARK: Between members, encrypted

struct WatchStatus: Codable, Equatable, Sendable {
    var ready: Bool
    var media: WatchEngine.MediaStatus
    var muted: Bool
    /// The room's position at which this member's copy has played out (seconds). Older versions do not say it.
    var end: Double?

    private enum CodingKeys: String, CodingKey { case ready, media, muted, end }
}

extension WatchStatus {
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ready = try c.decode(Bool.self, forKey: .ready)
        media = try c.decode(WatchEngine.MediaStatus.self, forKey: .media)
        muted = try c.decode(Bool.self, forKey: .muted)
        // Whatever is wrong with this one, the rest still counts.
        end = (try? c.decode(Double.self, forKey: .end)).flatMap { (0...360_000).contains($0) ? $0 : nil }
    }
}

enum WatchMessage: Equatable, Sendable {
    case state(WatchRoomState)
    case hello(name: String)
    case status(WatchStatus)
    case chat(id: String, text: String)
    /// For the voice chat of one member; what is in it is not looked at here.
    case signal(String)
    /// Of a kind this version does not know.
    case other

    static let signalLimit = 8192

    static func name(_ text: String) -> String { cleaned(text, joining: " ", limit: 24) }
    static func chat(_ text: String) -> String { cleaned(text, joining: "\n", limit: 500) }

    /// Empty when there would be nothing to see.
    private static func cleaned(_ text: String, joining separator: String, limit: Int) -> String {
        let lines = text.split(whereSeparator: \.isNewline).map { String($0).watchText(limit: limit) }
        // Marks that turn the direction of neighbouring text.
        let scalars = lines.joined(separator: separator).unicodeScalars.filter { ![0x061C, 0x200E, 0x200F].contains($0.value) }.prefix(limit)
        // The empty Braille pattern is the one blank that Unicode does not call ignorable.
        guard scalars.contains(where: { !$0.properties.isDefaultIgnorableCodePoint && !$0.properties.isWhitespace && $0.value != 0x2800 })
        else { return "" }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct Head: Codable { var v = 1; let k: String; let seat: Int }
    private struct Hello: Codable { let name: String }
    private struct Chat: Codable { let id: String; let text: String }
    private struct Signal: Codable { let data: String }

    /// Two flat objects written into one.
    private struct Joined<Content: Encodable>: Encodable {
        let head: Head
        let content: Content
        func encode(to encoder: any Encoder) throws {
            try head.encode(to: encoder)
            try content.encode(to: encoder)
        }
    }

    /// nil when a number in it is not finite, or a signal too long.
    func encoded(seat: Int) -> Data? {
        func json(_ kind: String, _ content: some Encodable) -> Data? {
            try? JSONEncoder().encode(Joined(head: Head(k: kind, seat: seat), content: content))
        }
        return switch self {
        case .state(let state): json("state", state)
        case .hello(let name): json("hello", Hello(name: name))
        case .status(let status): json("status", status)
        case .chat(let id, let text): json("chat", Chat(id: id, text: text))
        case .signal(let text): text.utf8.count <= Self.signalLimit ? json("signal", Signal(data: text)) : nil
        case .other: nil
        }
    }

    /// nil for a message that is broken or written in the name of another seat, for a state that not everybody got, and
    /// for a signal that everybody got.
    init?(_ data: Data, in envelope: WatchEnvelope) {
        let decoder = JSONDecoder()
        guard let head = try? decoder.decode(Head.self, from: data), head.v == 1, head.seat == envelope.from else { return nil }
        switch head.k {
        case "state":
            guard envelope.seq != nil,
                  let state = try? decoder.decode(WatchRoomState.self, from: data).arrived(from: envelope.from, now: envelope.now) else { return nil }
            self = .state(state)
        case "hello":
            guard let hello = try? decoder.decode(Hello.self, from: data) else { return nil }
            self = .hello(name: Self.name(hello.name))
        case "status":
            guard let status = try? decoder.decode(WatchStatus.self, from: data) else { return nil }
            self = .status(status)
        case "chat":
            guard let chat = try? decoder.decode(Chat.self, from: data), (1...64).contains(chat.id.utf8.count),
                  case let text = Self.chat(chat.text), !text.isEmpty else { return nil }
            self = .chat(id: chat.id, text: text)
        case "signal":
            guard envelope.seq == nil, let signal = try? decoder.decode(Signal.self, from: data),
                  signal.data.utf8.count <= Self.signalLimit else { return nil }
            self = .signal(signal.data)
        default: self = .other
        }
    }
}
