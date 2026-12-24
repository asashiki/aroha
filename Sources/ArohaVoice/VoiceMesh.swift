import Foundation

/// How the voice connection to one person is doing.
public enum VoiceLink: Sendable, Equatable { case connecting, connected, unreachable }

/// Addresses and short-lived credentials of a server that passes the sound on when two people cannot connect directly.
public struct VoiceRelay: Sendable, Equatable {
    public var urls: [String]
    public var username: String
    public var credential: String
    public var expires: Date

    public init(urls: [String], username: String, credential: String, expires: Date) {
        self.urls = urls
        self.username = username
        self.credential = credential
        self.expires = expires
    }
}

/// Decides who connects to whom and when to try again. A plain value: events with a time go in, things to do come out.
///
/// Every try is an attempt with a fresh connection on both sides. The person with the smaller instance id offers.
/// A connected attempt stays until a newer one is connected.
struct VoiceMesh {
    /// Local handle of one connection. Not the number on the wire, which two people may both use.
    typealias Connection = Int

    enum Transport: Equatable { case connected(myRelay: Bool), disconnected, failed }

    enum Event {
        case joined([Int]), personJoined(Int), personLeft(Int), roomLost
        case signal(VoiceSignal, from: Int)
        /// My offer or answer is ready to send.
        case described(Connection, sdp: String)
        case candidates(Connection, [VoiceSignal.Candidate])
        case transport(Connection, Transport)
        case relay(VoiceRelay?)
        case tick
    }

    enum Effect: Equatable {
        case send(VoiceSignal, to: Int)
        /// Without an offer: make one.
        case open(Connection, offer: String?, relay: VoiceRelay?)
        case accept(Connection, answer: String)
        case add(Connection, [VoiceSignal.Candidate])
        case close(Connection)
        case requestRelay
    }

    /// Seconds.
    enum Wait {
        static let hello = [2.0, 4, 8, 10]
        /// Whoever just arrived speaks first; the others only do when nothing is heard for this long.
        static let newcomer = 1.0
        /// The answering side gives the other one this long to offer by itself.
        static let offer = 2.0
        /// After a connection broke, that side mostly notices too and starts by itself.
        static let ownAccord = 1.0
        static let resend = 4.0
        /// What just went out is not sent again, whoever asks.
        static let betweenCopies = 2.0
        static let candidates = 0.5
        static let connect = 8.0
        /// The same while an older connection still works. Nobody is waiting then, and giving up just when the other side
        /// has changed over would cut the voice.
        static let replace = 20.0
        static let disconnected = 5.0
        static let retry = [15.0, 30, 60]
        /// Between two tries with one person, whatever the reason.
        static let betweenTries = 2.0
        /// Between two of their offers that are taken up. They repeat the one that came too soon.
        static let betweenOffers = 1.0
        /// Both sides change over to a newer connection, one a little later than the other.
        static let handover = 2.0
        static let withoutSeat = 60.0
        static let relayRefused = 60.0
        /// Before the credentials end. The room hands out the old ones again while they last 5 minutes.
        static let relayRenewal = 240.0
        static let relayNothingNew = 30.0
        static let shortestRelay = 60.0
    }

    /// The room cuts off whoever sends 60 messages in 10 seconds. Lost signals are made up for, being cut off is not.
    static let signalsPerTenSeconds = 25

    private struct Attempt {
        let connection: Connection
        let number: Int
        let relay: Relay?
        let openedAt: Double
        /// My offer or answer, once it is ready.
        var description: VoiceSignal.Kind?
        var sentAt = -Double.infinity
        /// My offer has its answer.
        var isAnswered = false
        /// Found after the description; the first `sentCandidates` of them are on their way.
        var candidates: [VoiceSignal.Candidate] = []
        var sentCandidates = 0
        var candidatesSentAt = -Double.infinity
        var disconnectedAt: Double?
        /// When the credentials of my relay, if it carries this, need replacing.
        var renewAt = Double.infinity
    }

    private struct Link {
        var seat: Int?
        var them: String?
        var state = VoiceLink.connecting
        /// Connected, and what is heard.
        var live: Attempt?
        /// Under way.
        var next: Attempt?
        /// Replaced a moment ago and silent here; the other side may still be listening to it.
        var old: Attempt?
        /// Until then the other side may not have changed over to `live`.
        var settledAt = -Double.infinity
        /// The largest number they offered.
        var highest = 0
        var since: Double
        var seatLostAt = Double.infinity
        var helloAt = Double.infinity
        var hellos = 0
        /// When they were last sent anything at this seat: all of it tells them who I am.
        var toldAt = -Double.infinity
        /// Answering side: when to ask for an offer, and when to stop waiting for one.
        var askAt = Double.infinity
        var askUntil = Double.infinity
        var waitsForRelay = false
        var retryAt = Double.infinity
        var retries = 0
        var lastTry = -Double.infinity
        /// When their last offer was taken up.
        var offerAt = -Double.infinity

        init(seat: Int, since: Double) {
            self.seat = seat
            self.since = since
        }

        /// When the attempt under way has taken too long.
        var overdueAt: Double { next.map { $0.openedAt + (live == nil ? Wait.connect : Wait.replace) } ?? .infinity }

        var isIdle: Bool { live == nil && next == nil }
    }

    private struct Relay {
        let relay: VoiceRelay
        let expiresAt: Double
        let renewAt: Double
    }

    private let id: String
    private var links: [Link] = []
    /// Never reset, so a later attempt has a larger number even after a link was forgotten.
    private var lastNumber = 0
    private var lastConnection = 0
    private var relay: Relay?
    private var relayRequested = false
    private var relayRefusedUntil = -Double.infinity
    private var sent: [Double] = []
    private var effects: [Effect] = []

    init(id: String) { self.id = id }

    // MARK: What the outside sees

    var people: [Int: VoiceLink] {
        links.reduce(into: [:]) { people, link in
            if let seat = link.seat { people[seat] = link.state }
        }
    }

    /// The connection that is heard.
    func active(at seat: Int) -> Connection? { links.first { $0.seat == seat }?.live?.connection }

    /// Only these may sound: somebody without a seat goes on being heard, a connection just replaced does not.
    func isHeard(_ connection: Connection) -> Bool { links.contains { $0.live?.connection == connection } }

    func seat(of connection: Connection) -> Int? { link(of: connection)?.seat }

    /// The person's instance id, which stays the same when the seat changes. Nil until they were heard of.
    func person(at seat: Int) -> String? { links.first { $0.seat == seat }?.them }

    func person(of connection: Connection) -> String? { link(of: connection)?.them }

    private func link(of connection: Connection) -> Link? {
        links.first { $0.live?.connection == connection || $0.next?.connection == connection }
    }

    // MARK: Events

    mutating func handle(_ event: Event, at now: Double, wallClock: Date) -> [Effect] {
        switch event {
        case .joined(let others):
            // Seats may have been dealt anew: who sits where is only known once they speak.
            loseSeats(at: now)
            for seat in Set(others).sorted() { greet(seat, at: now) }
        case .personJoined(let seat):
            personJoined(seat, at: now)
        case .personLeft(let seat):
            if let i = links.firstIndex(where: { $0.seat == seat }) { loseSeat(i, at: now) }
        case .roomLost:
            loseSeats(at: now)
        case .signal(let signal, let seat):
            receive(signal, from: seat, at: now)
        case .described(let connection, let sdp):
            guard let i = links.firstIndex(where: { $0.next?.connection == connection }), let next = links[i].next else { break }
            let description: VoiceSignal.Kind = offers(i) ? .offer(next.number, sdp: sdp) : .answer(next.number, sdp: sdp)
            links[i].next?.description = description
            describe(i, at: now)
        case .candidates(let connection, let candidates):
            guard let i = links.firstIndex(where: { $0.next?.connection == connection }) else { break }
            links[i].next?.candidates += candidates
        case .transport(let connection, let transport):
            transportChanged(connection, transport, at: now)
        case .relay(let fresh):
            relayArrived(fresh, at: now, wallClock: wallClock)
        case .tick:
            break
        }
        runTimers(at: now)
        defer { effects.removeAll() }
        return effects
    }

    private mutating func greet(_ seat: Int, at now: Double, after pause: Double = 0) {
        var link = Link(seat: seat, since: now)
        link.helloAt = now + pause
        links.append(link)
    }

    private mutating func sayHello(_ i: Int, at now: Double) {
        links[i].helloAt = now + Wait.hello[min(links[i].hellos, Wait.hello.count - 1)]
        links[i].hellos += 1
        send(.hello, i, at: now)
    }

    private mutating func personJoined(_ seat: Int, at now: Double) {
        guard let i = links.firstIndex(where: { $0.seat == seat }) else { return greet(seat, at: now, after: Wait.newcomer) }
        // They connected to the room again without leaving first, perhaps as a new instance, which their hello will tell.
        if links[i].state == .unreachable { links[i].state = .connecting }
        links[i].since = now
        links[i].retries = 0
        links[i].hellos = 0
        links[i].toldAt = -.infinity
        links[i].offerAt = -.infinity
        if links[i].them == nil {
            links[i].helloAt = now + Wait.newcomer
        } else if links[i].isIdle, !links[i].waitsForRelay {
            links[i].retryAt = now + Wait.newcomer
        }
    }

    private mutating func loseSeats(at now: Double) {
        for i in links.indices.reversed() where links[i].seat != nil { loseSeat(i, at: now) }
    }

    /// The room connection broke, which says nothing about the voice.
    private mutating func loseSeat(_ i: Int, at now: Double) {
        links[i].seat = nil
        links[i].seatLostAt = now
        if links[i].isIdle { discard(i) }
    }

    // MARK: Signals

    private mutating func receive(_ signal: VoiceSignal, from seat: Int, at now: Double) {
        guard signal.id != id, let (i, isNews) = link(for: signal.id, at: seat, now: now) else { return }
        // Meant for an earlier instance of me: all it says is that they are there and do not know me.
        let isMine = signal.to == id
        switch signal.kind {
        case .offer(let number, let sdp) where isMine: receiveOffer(number, sdp, i, at: now)
        case .answer(let number, let sdp) where isMine:
            guard offers(i), let next = links[i].next, next.number == number, next.description != nil, !next.isAnswered else { break }
            links[i].next?.isAnswered = true
            effects.append(.accept(next.connection, answer: sdp))
        case .ice(let number, let candidates) where isMine:
            if let attempt = [links[i].next, links[i].live].compactMap({ $0 }).first(where: { $0.number == number }) {
                effects.append(.add(attempt.connection, candidates))
            }
        case .again(let number) where isMine:
            guard offers(i) else { break }
            // Signals of one person arrive in order: whoever has answered an offer no longer asks with an older number.
            if let next = links[i].next, !next.isAnswered, number < next.number {
                describe(i, at: now)
            } else {
                tryAgain(i, at: now)
            }
        default:
            meet(i, at: now)
            // An offer about to go out, or whatever I sent them a moment ago, tells them who I am. The room lets only
            // a few signals through at once.
            let isOfferComing = offers(i) && links[i].next.map { $0.description == nil } ?? false
            if !isMine, !isOfferComing, now >= links[i].toldAt + Wait.betweenCopies { send(.hello, i, at: now) }
            return
        }
        if isNews { meet(i, at: now) }
    }

    private mutating func receiveOffer(_ number: Int, _ sdp: String, _ i: Int, at now: Double) {
        guard !offers(i) else { return }
        if number == links[i].next?.number { return describe(i, at: now) }
        guard number > links[i].highest, now >= links[i].offerAt + Wait.betweenOffers else { return }
        links[i].highest = number
        links[i].offerAt = now
        open(i, number: number, offer: sdp, at: now)
    }

    /// The link to instance `them`, who just spoke from `seat`. `isNews` when they were not known to sit there.
    private mutating func link(for them: String, at seat: Int, now: Double) -> (Int, isNews: Bool)? {
        // The room announces everybody before their first message.
        guard let there = links.firstIndex(where: { $0.seat == seat }) else { return nil }
        if links[there].them == them { return (there, false) }
        if var known = links.first(where: { $0.them == them }) {
            // The room gives nobody a second seat before it said that they left the first: somebody else uses their id.
            guard known.seat == nil else { return nil }
            known.seat = seat
            known.seatLostAt = .infinity
            known.toldAt = links[there].toldAt
            discard(there)
            links.removeAll { $0.them == them }
            links.append(known)
            return (links.count - 1, true)
        }
        if links[there].them != nil {
            // The pauses belong to the seat, or a new id with every message would get around them.
            var fresh = Link(seat: seat, since: now)
            (fresh.lastTry, fresh.toldAt, fresh.offerAt) = (links[there].lastTry, links[there].toldAt, links[there].offerAt)
            discard(there)
            links.append(fresh)
        }
        let i = links.firstIndex { $0.seat == seat }!
        links[i].them = them
        links[i].helloAt = .infinity
        return (i, true)
    }

    /// They are there and listening: make sure something is under way.
    private mutating func meet(_ i: Int, at now: Double) {
        if let next = links[i].next {
            if offers(i), !next.isAnswered { describe(i, at: now) }
        } else if links[i].live == nil, !links[i].waitsForRelay {
            if offers(i) {
                tryAgain(i, at: now)
            } else if links[i].askUntil == .infinity {
                links[i].retryAt = .infinity
                links[i].askAt = now + Wait.offer
                links[i].askUntil = now + Wait.offer + Wait.connect
            }
        }
    }

    // MARK: Attempts

    /// By instance, never by seat: seats change.
    private func offers(_ i: Int) -> Bool { id < links[i].them ?? "" }

    private mutating func tryAgain(_ i: Int, at now: Double, after pause: Double = 0) {
        links[i].waitsForRelay = false
        // A newer attempt would take away what the other side is just changing over to.
        let earliest = max(links[i].lastTry + Wait.betweenTries, links[i].live == nil ? -.infinity : links[i].settledAt)
        guard now >= earliest else {
            links[i].retryAt = earliest
            return
        }
        links[i].lastTry = now
        links[i].retryAt = .infinity
        if offers(i) {
            lastNumber += 1
            open(i, number: lastNumber, offer: nil, at: now)
        } else {
            links[i].askAt = now + pause
            links[i].askUntil = now + pause + Wait.connect
        }
    }

    private mutating func open(_ i: Int, number: Int, offer: String?, at now: Double) {
        if let next = links[i].next { effects.append(.close(next.connection)) }
        let usable = relay.flatMap { now < $0.expiresAt ? $0 : nil }
        lastConnection += 1
        links[i].next = Attempt(connection: lastConnection, number: number, relay: usable, openedAt: now)
        links[i].waitsForRelay = false
        links[i].retryAt = .infinity
        links[i].askAt = .infinity
        links[i].askUntil = .infinity
        effects.append(.open(lastConnection, offer: offer, relay: usable?.relay))
    }

    /// Sends my offer or answer, with every candidate found since.
    private mutating func describe(_ i: Int, at now: Double) {
        guard links[i].seat != nil, let next = links[i].next, let description = next.description,
              now >= next.sentAt + Wait.betweenCopies else { return }
        send(description, i, at: now)
        links[i].next?.sentAt = now
        links[i].next?.sentCandidates = 0
        sendCandidates(i, at: now)
    }

    private mutating func sendCandidates(_ i: Int, at now: Double) {
        guard let next = links[i].next, next.sentCandidates < next.candidates.count else { return }
        send(.ice(next.number, Array(next.candidates[next.sentCandidates...])), i, at: now)
        links[i].next?.sentCandidates = next.candidates.count
        links[i].next?.candidatesSentAt = now
    }

    private mutating func transportChanged(_ connection: Connection, _ transport: Transport, at now: Double) {
        if let i = links.firstIndex(where: { $0.old?.connection == connection }) {
            switch transport {
            case .connected: links[i].old?.disconnectedAt = nil
            case .disconnected: links[i].old?.disconnectedAt = now
            case .failed: closeOld(i)
            }
            return
        }
        guard let i = links.firstIndex(where: { $0.live?.connection == connection || $0.next?.connection == connection }) else { return }
        let isLive = links[i].live?.connection == connection
        switch transport {
        case .connected(let myRelay):
            if !isLive {
                closeOld(i)
                links[i].old = links[i].live
                links[i].settledAt = now + Wait.handover
                links[i].live = links[i].next
                links[i].next = nil
                links[i].state = .connected
                links[i].retries = 0
                links[i].retryAt = .infinity
            }
            links[i].live?.disconnectedAt = nil
            let renewAt = myRelay ? links[i].live?.relay?.renewAt ?? .infinity : .infinity
            links[i].live?.renewAt = renewAt
        case .disconnected:
            if isLive, links[i].live?.disconnectedAt == nil { links[i].live?.disconnectedAt = now }
        case .failed:
            if isLive { liveFailed(i, at: now) } else { nextFailed(i, at: now) }
        }
    }

    private mutating func closeOld(_ i: Int) {
        if let old = links[i].old { effects.append(.close(old.connection)) }
        links[i].old = nil
    }

    private mutating func liveFailed(_ i: Int, at now: Double) {
        guard let live = links[i].live else { return }
        effects.append(.close(live.connection))
        links[i].live = nil
        if let old = links[i].old, old.disconnectedAt == nil {
            // The newer one did not last. The one before it is still there.
            links[i].live = old
            links[i].old = nil
            return
        }
        links[i].state = .connecting
        // It had the longer time, which is over now that somebody is waiting: start afresh.
        if let next = links[i].next, now >= links[i].overdueAt {
            effects.append(.close(next.connection))
            links[i].next = nil
        }
        guard links[i].next == nil else { return }
        if links[i].seat == nil { discard(i) } else { tryAgain(i, at: now, after: Wait.ownAccord) }
    }

    private mutating func nextFailed(_ i: Int, at now: Double) {
        guard let next = links[i].next else { return }
        effects.append(.close(next.connection))
        links[i].next = nil
        guard links[i].live == nil else { return }
        if links[i].seat == nil { discard(i) } else { setback(i, triedRelay: next.relay != nil, at: now) }
    }

    private mutating func setback(_ i: Int, triedRelay: Bool, at now: Double) {
        guard links[i].live == nil else { return }
        if triedRelay {
            giveUp(i, at: now)
        } else if let relay, now < relay.expiresAt {
            tryAgain(i, at: now)
        } else if !relayRequested, now < relayRefusedUntil {
            giveUp(i, at: now)
        } else {
            links[i].waitsForRelay = true
            requestRelay()
        }
    }

    /// For now: tries go on in silence.
    private mutating func giveUp(_ i: Int, at now: Double) {
        links[i].waitsForRelay = false
        links[i].state = .unreachable
        links[i].retryAt = now + Wait.retry[min(links[i].retries, Wait.retry.count - 1)]
        links[i].retries += 1
    }

    private mutating func discard(_ i: Int) {
        closeOld(i)
        if let live = links[i].live { effects.append(.close(live.connection)) }
        if let next = links[i].next { effects.append(.close(next.connection)) }
        links.remove(at: i)
    }

    // MARK: Relay

    private mutating func requestRelay() {
        guard !relayRequested else { return }
        relayRequested = true
        effects.append(.requestRelay)
    }

    private mutating func relayArrived(_ fresh: VoiceRelay?, at now: Double, wallClock: Date) {
        relayRequested = false
        let lifetime = fresh?.expires.timeIntervalSince(wallClock) ?? 0
        guard let fresh, lifetime >= Wait.shortestRelay else {
            relayRefusedUntil = now + Wait.relayRefused
            for i in links.indices where links[i].waitsForRelay { giveUp(i, at: now) }
            return
        }
        if fresh.expires > relay?.relay.expires ?? .distantPast {
            let renewal = lifetime < 600 ? lifetime / 2 : lifetime - Wait.relayRenewal
            relay = Relay(relay: fresh, expiresAt: now + lifetime, renewAt: now + renewal)
            for i in links.indices {
                if let live = links[i].live, live.renewAt < .infinity, let used = live.relay, now >= used.renewAt { links[i].live?.renewAt = now }
            }
        }
        for i in links.indices where links[i].waitsForRelay { tryAgain(i, at: now) }
    }

    /// The credentials of the relay that carries this link end soon: a newer attempt takes over with newer ones.
    private mutating func renew(_ i: Int, at now: Double) {
        guard let used = links[i].live?.relay else { return }
        if let relay, relay.expiresAt > used.expiresAt {
            links[i].live?.renewAt = now + Wait.retry[0]
            if links[i].next == nil { tryAgain(i, at: now) }
        } else if now >= used.expiresAt {
            // Nothing newer was to be had. Leave the connection alone until it breaks.
            links[i].live?.renewAt = .infinity
        } else if now < relayRefusedUntil {
            links[i].live?.renewAt = relayRefusedUntil
        } else {
            links[i].live?.renewAt = now + Wait.relayNothingNew
            requestRelay()
        }
    }

    // MARK: Time

    /// When `tick` is due.
    var nextDeadline: Double? {
        let next = links.reduce(.infinity) { min($0, deadline(of: $1)) }
        return next == .infinity ? nil : next
    }

    private func deadline(of link: Link) -> Double {
        var next = min(link.seatLostAt + Wait.withoutSeat, link.overdueAt, link.old == nil ? .infinity : link.settledAt,
                       (link.live?.disconnectedAt ?? .infinity) + Wait.disconnected)
        guard link.seat != nil else { return next }
        next = min(next, link.helloAt, link.askAt, link.askUntil, link.retryAt, link.live?.renewAt ?? .infinity)
        if link.them == nil, link.state == .connecting { next = min(next, link.since + Wait.connect) }
        if let attempt = link.next, attempt.description != nil {
            if id < link.them ?? "", !attempt.isAnswered { next = min(next, attempt.sentAt + Wait.resend) }
            if attempt.sentCandidates < attempt.candidates.count { next = min(next, attempt.candidatesSentAt + Wait.candidates) }
        }
        return next
    }

    private mutating func runTimers(at now: Double) {
        // Backwards: a link may remove itself.
        for i in links.indices.reversed() where now >= deadline(of: links[i]) { runTimers(i, at: now) }
    }

    private mutating func runTimers(_ i: Int, at now: Double) {
        if now >= links[i].seatLostAt + Wait.withoutSeat { return discard(i) }
        if now >= links[i].settledAt { closeOld(i) }
        if let since = links[i].live?.disconnectedAt, now >= since + Wait.disconnected {
            liveFailed(i, at: now)
        }
        guard i < links.count else { return }
        if now >= links[i].overdueAt {
            nextFailed(i, at: now)
        }
        guard i < links.count, links[i].seat != nil else { return }

        if now >= links[i].helloAt { sayHello(i, at: now) }
        if links[i].them == nil, now >= links[i].since + Wait.connect { links[i].state = .unreachable }
        if now >= links[i].askUntil {
            links[i].askAt = .infinity
            links[i].askUntil = .infinity
            // No offer came, so it is the signals that do not get through. A relay does not help there.
            setback(i, triedRelay: true, at: now)
        }
        if let live = links[i].live, now >= live.renewAt { renew(i, at: now) }
        if now >= links[i].retryAt { tryAgain(i, at: now) }
        if now >= links[i].askAt {
            links[i].askAt = now + Wait.resend
            send(.again(links[i].highest), i, at: now)
        }
        guard let next = links[i].next, next.description != nil else { return }
        if offers(i), !next.isAnswered, now >= next.sentAt + Wait.resend { describe(i, at: now) }
        if now >= next.candidatesSentAt + Wait.candidates { sendCandidates(i, at: now) }
    }

    private mutating func send(_ kind: VoiceSignal.Kind, _ i: Int, at now: Double) {
        guard let seat = links[i].seat else { return }
        sent.removeAll { $0 <= now - 10 }
        for signal in VoiceSignal(id: id, to: links[i].them, kind: kind).fitted() where sent.count < Self.signalsPerTenSeconds {
            sent.append(now)
            links[i].toldAt = now
            effects.append(.send(signal, to: seat))
        }
    }
}
