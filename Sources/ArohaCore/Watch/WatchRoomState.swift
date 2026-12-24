import Foundation

/// An episode the way every member can recognise it, whatever server or file they play it from.
public struct WatchMedia: Codable, Hashable, Sendable {
    /// Sent as `[subject, episode]`.
    public struct Bangumi: Codable, Hashable, Sendable {
        public var subject: Int
        public var episode: Int

        public init(subject: Int, episode: Int) {
            self.subject = subject
            self.episode = episode
        }

        public init(from decoder: any Decoder) throws {
            var list = try decoder.unkeyedContainer()
            subject = try list.decode(Int.self)
            episode = try list.decode(Int.self)
        }

        public func encode(to encoder: any Encoder) throws {
            var list = encoder.unkeyedContainer()
            try list.encode(subject)
            try list.encode(episode)
        }
    }

    /// Sent as `["tv", id, season, episode]` or `["movie", id]`.
    public enum TMDB: Codable, Hashable, Sendable {
        case tv(id: Int, season: Int, episode: Int)
        case movie(id: Int)

        public init(from decoder: any Decoder) throws {
            var list = try decoder.unkeyedContainer()
            switch try list.decode(String.self) {
            case "tv":
                self = .tv(id: try list.decode(Int.self), season: try list.decode(Int.self), episode: try list.decode(Int.self))
            case "movie":
                self = .movie(id: try list.decode(Int.self))
            default:
                throw DecodingError.dataCorruptedError(in: list, debugDescription: "unknown TMDB kind")
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var list = encoder.unkeyedContainer()
            switch self {
            case .tv(let id, let season, let episode):
                try list.encode("tv")
                try list.encode(id)
                try list.encode(season)
                try list.encode(episode)
            case .movie(let id):
                try list.encode("movie")
                try list.encode(id)
            }
        }
    }

    public enum Match: Sendable { case same, unsure, different }

    /// Set only by `init`, which keeps them within what every member accepts.
    public private(set) var title: String
    public private(set) var episode: Int?
    public var bangumi: Bangumi?
    public var tmdb: TMDB?
    public private(set) var duration: Double?

    public init(title: String, episode: Int? = nil, bangumi: Bangumi? = nil, tmdb: TMDB? = nil, duration: Double? = nil) {
        self.title = title.watchText(limit: 200)
        self.episode = episode.flatMap { (0...100_000).contains($0) ? $0 : nil }
        self.bangumi = bangumi
        self.tmdb = tmdb
        self.duration = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(title: try c.decode(String.self, forKey: .title), episode: try c.decodeIfPresent(Int.self, forKey: .episode),
                  bangumi: try c.decodeIfPresent(Bangumi.self, forKey: .bangumi), tmdb: try c.decodeIfPresent(TMDB.self, forKey: .tmdb),
                  duration: try c.decodeIfPresent(Double.self, forKey: .duration))
    }

    /// Only an ID both sides know can say "same". A title alone needs the viewer's word, and a season and
    /// episode number alone say nothing.
    public func match(_ other: WatchMedia) -> Match {
        if let bangumi, bangumi == other.bangumi { return .same }
        if let tmdb, tmdb == other.tmdb { return .same }
        let comparable = (bangumi != nil && other.bangumi != nil) || (tmdb != nil && other.tmdb != nil)
        let title = title.trimmingCharacters(in: .whitespaces).lowercased()
        let alike = !title.isEmpty && title == other.title.trimmingCharacters(in: .whitespaces).lowercased()
        return !comparable && alike && episode == other.episode ? .unsure : .different
    }

    /// The length does not count: a player may learn it only after opening.
    func isSameEpisode(as other: WatchMedia) -> Bool {
        match(other) == .same || (title == other.title && episode == other.episode && bangumi == other.bangumi && tmdb == other.tmdb)
    }
}

/// What the room agrees on. Every message carries all of it; `base` and `change` say what the sender did to which
/// earlier state, so that two changes made at the same moment both survive (see `merge`).
public struct WatchRoomState: Codable, Equatable, Sendable {
    /// `position` stands for `position` and `at` together. Only a seek and a new episode change it: where a pause or
    /// a new speed takes effect follows from the timeline.
    public enum Change: String, Codable, Sendable { case media, position, paused, speed, wait, skip }

    public var seat: Int
    public var id: String
    /// The state this one was computed from.
    public var base: String?
    /// What the sender changed; empty for a repair that carries no new intent.
    public var change: Set<Change>
    public var media: WatchMedia
    /// Seconds, at server time `at` (ms).
    public var position: Double
    public var at: Double
    public var speed: Double
    /// What the viewers want. Waiting for someone does not touch it.
    public var paused: Bool
    /// Seats everyone waits for, and seats the viewers decided not to wait for.
    public var wait: [Int]
    public var skip: [Int]

    /// Not sent: merging found more than this message says, so the copy the server keeps is incomplete.
    var rebased = false

    private enum CodingKeys: String, CodingKey {
        case seat, id, base, change, media, position, at, speed, paused, wait, skip
    }

    public init(seat: Int, id: String, base: String? = nil, change: Set<Change> = [], media: WatchMedia, position: Double,
                at: Double, speed: Double = 1, paused: Bool = false, wait: [Int] = [], skip: [Int] = []) {
        self.seat = seat
        self.id = id
        self.base = base
        self.change = change
        self.media = media
        self.position = position
        self.at = at
        self.speed = speed
        self.paused = paused
        self.wait = wait
        self.skip = skip
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys, _ range: ClosedRange<Double>) throws -> Double {
            let value = try c.decode(Double.self, forKey: key)
            guard value.isFinite else {
                throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "not finite")
            }
            return min(max(value, range.lowerBound), range.upperBound)
        }
        func identifier(_ value: String) throws -> String {
            guard (1...64).contains(value.utf8.count) else {
                throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "bad length")
            }
            return value
        }
        func seats(_ key: CodingKeys) throws -> [Int] {
            Set(try c.decodeIfPresent([Int].self, forKey: key) ?? []).filter { (1...4).contains($0) }.sorted()
        }
        seat = try c.decode(Int.self, forKey: .seat)
        id = try identifier(c.decode(String.self, forKey: .id))
        base = try c.decodeIfPresent(String.self, forKey: .base).map(identifier)
        change = Set((try c.decodeIfPresent([String].self, forKey: .change) ?? []).compactMap(Change.init))
        media = try c.decode(WatchMedia.self, forKey: .media)
        position = try number(.position, 0...360_000)
        at = try number(.at, 0...1e15)
        speed = try number(.speed, 0.25...4)
        paused = try c.decode(Bool.self, forKey: .paused)
        wait = try seats(.wait)
        skip = try seats(.skip)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(seat, forKey: .seat)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(base, forKey: .base)
        try c.encode(change.map(\.rawValue).sorted(), forKey: .change)
        try c.encode(media, forKey: .media)
        try c.encode(position, forKey: .position)
        try c.encode(at, forKey: .at)
        try c.encode(speed, forKey: .speed)
        try c.encode(paused, forKey: .paused)
        try c.encode(wait, forKey: .wait)
        try c.encode(skip, forKey: .skip)
    }

    /// A decoded state as every client has to read it, given the seat and time the server put on the message:
    /// nil when the sender claims another seat, and a start time that cannot be right becomes the server's.
    public func arrived(from sender: Int, now: Double) -> WatchRoomState? {
        guard sender == seat else { return nil }
        var state = self
        if abs(at - now) > 5000 { state.at = now }
        return state
    }

    public func runs(at time: Double) -> Bool { !paused && wait.isEmpty && time >= at }

    /// Where the room is at a server time (ms).
    public func position(at time: Double) -> Double {
        runs(at: time) ? position + (time - at) / 1000 * speed : position
    }

    /// Folds the next message, in the server's order, into what the room had. Every client runs this on the same
    /// messages and gets the same answer. `now` is the server time on the message.
    static func merge(_ current: WatchRoomState?, _ incoming: WatchRoomState, now: Double) -> WatchRoomState {
        guard let current else { return incoming }
        // Its author had exactly this state from the server, and knew everything up to here.
        if incoming.base == current.id { return incoming }
        let change = incoming.change
        var s: WatchRoomState
        if change.contains(.media) {
            s = incoming
            if !change.contains(.speed) { s.speed = current.speed }
        } else {
            s = current
            s.seat = incoming.seat
            s.id = incoming.id
            s.base = incoming.base
            s.change = change
            let time = min(incoming.at, now)
            s.position = current.position(at: time)
            s.at = max(current.at, time)
            if change.contains(.position), incoming.media.isSameEpisode(as: current.media) {
                s.position = incoming.position
                s.at = incoming.at
            }
            if change.contains(.paused) { s.paused = incoming.paused }
            if change.contains(.speed) { s.speed = incoming.speed }
            if change.contains(.wait) {
                s.wait = Self.seats(s.wait, set: incoming.seat, to: incoming.wait.contains(incoming.seat))
                s.skip = Self.seats(s.skip, set: incoming.seat, to: incoming.skip.contains(incoming.seat))
            }
            if change.contains(.skip) {
                s.skip = Set(s.skip + incoming.skip).sorted()
                s.wait.removeAll(where: incoming.skip.contains)
            }
            if !current.wait.isEmpty, s.wait.isEmpty { s.at = max(s.at, now + WatchTuning.start) }
        }
        s.rebased = !s.says(the: incoming, now: now)
        return s
    }

    static func seats(_ list: [Int], set seat: Int, to present: Bool) -> [Int] {
        if present { return list.contains(seat) ? list : (list + [seat]).sorted() }
        return list.filter { $0 != seat }
    }

    /// Same content, whoever sent it.
    func says(the other: WatchRoomState, now: Double) -> Bool {
        let time = max(at, other.at, now)
        return media == other.media && paused == other.paused && speed == other.speed && wait == other.wait
            && skip == other.skip && abs(position(at: time) - other.position(at: time)) <= 0.02
    }
}

extension String {
    /// Text from another member: no control or direction-override characters, and not endless.
    func watchText(limit: Int) -> String {
        String(String.UnicodeScalarView(unicodeScalars.filter {
            $0.properties.generalCategory != .control && !(0x202A...0x202E).contains($0.value) && !(0x2066...0x2069).contains($0.value)
        }).prefix(limit))
    }
}
