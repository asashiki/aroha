import Foundation

/// What voice chat has to know about the room, told in the order it happened.
public enum WatchVoiceEvent: Equatable, Sendable {
    /// After every welcome, the first and each one after a lost connection: everyone else who is here.
    case joined(others: [Int])
    /// Also for a seat that was not reported as left: whoever has it now starts from nothing.
    case personJoined(Int), personLeft(Int)
    /// The connection was lost, the room ended, or this member left. Another `joined` may follow.
    case roomLost
    case signal(String, from: Int)
}

/// A TURN server that passes voice on when two members cannot reach each other.
public struct WatchRelay: Equatable, Sendable {
    public var urls: [String]
    public var username, credential: String
    public var expires: Date

    public init(urls: [String], username: String, credential: String, expires: Date) {
        self.urls = urls
        self.username = username
        self.credential = credential
        self.expires = expires
    }
}

// Whoever has the credential can send traffic at the operator's expense, so a log must not show it.
extension WatchRelay: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "WatchRelay(\(urls.count) urls, expires \(expires))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["urls": urls, "expires": expires]) }
}

/// A relay as the server offers it; `expires` is the server's time in ms.
struct WatchRelayOffer: Decodable, Equatable, Sendable {
    let urls: [String]
    let username, credential: String
    let expires: Double

    /// nil when there is nothing usable in it, whatever kind of server this is.
    func relay(at server: Double) -> WatchRelay? {
        let urls = urls.filter { $0.utf8.count <= 255 && $0.wholeMatch(of: /turns?:[A-Za-z0-9.:\[\]-]+(\?transport=(udp|tcp))?/) != nil }.prefix(10)
        let left = expires - server
        guard !urls.isEmpty, [username, credential].allSatisfy({ (1...512).contains($0.utf8.count) && $0.utf8.allSatisfy { (0x21...0x7E).contains($0) } }),
              left > 0, left <= 48 * 3_600_000 else { return nil }
        return WatchRelay(urls: Array(urls), username: username, credential: credential, expires: Date(timeIntervalSinceNow: left / 1000))
    }
}

/// Asks the server for a relay once for everyone who wants it, and keeps the answer while it is good.
@MainActor final class WatchRelayDesk {
    /// Kept as long as it is valid for this much longer (ms).
    static let spare = 5 * 60_000.0

    private var known: (relay: WatchRelay, until: Double)?
    private var waiting: [CheckedContinuation<WatchRelay?, Never>] = []
    private var patience: Task<Void, Never>?
    /// The server answers every question once, but perhaps after we have stopped waiting and asked again.
    private var unanswered = 0

    /// `now` is local time in ms. nil after five seconds without an answer.
    func relay(at now: Double, ask: () -> Void) async -> WatchRelay? {
        if let known, known.until - now > Self.spare { return known.relay }
        return await withCheckedContinuation { continuation in
            waiting.append(continuation)
            guard waiting.count == 1 else { return }
            unanswered += 1
            ask()
            patience = Task {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { release(nil) }
            }
        }
    }

    func answer(_ relay: WatchRelay?, at now: Double) {
        unanswered = max(0, unanswered - 1)
        if let relay { known = (relay, now + relay.expires.timeIntervalSinceNow * 1000) }
        // While another answer is still to come, a "none" may belong to the question before.
        if relay != nil || unanswered == 0 { release(relay) }
    }

    /// The connection is gone, and any question with it.
    func disconnected() {
        unanswered = 0
        release(nil)
    }

    private func release(_ relay: WatchRelay?) {
        patience?.cancel()
        let waiting = waiting
        self.waiting = []
        for continuation in waiting { continuation.resume(returning: relay) }
    }
}
