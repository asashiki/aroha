import Foundation
import Testing
@testable import ArohaVoice

/// Single rules, one mesh at a time. `low` offers to `high`.
@Suite struct VoiceMeshTests {
    private let low = String(repeating: "1", count: 32)
    private let high = String(repeating: "9", count: 32)
    private let other = String(repeating: "5", count: 32)
    private let day = Date(timeIntervalSince1970: 1_800_000_000)

    private struct Side {
        let id: String
        var mesh: VoiceMesh
        let day: Date

        init(_ id: String, _ day: Date) {
            self.id = id
            self.day = day
            mesh = VoiceMesh(id: id)
        }

        mutating func callAsFunction(_ event: VoiceMesh.Event, _ now: Double) -> [VoiceMesh.Effect] {
            mesh.handle(event, at: now, wallClock: day.addingTimeInterval(now))
        }

        /// Runs every timer up to `end`.
        mutating func wait(until end: Double) -> [(Double, VoiceMesh.Effect)] {
            var seen: [(Double, VoiceMesh.Effect)] = []
            while let due = mesh.nextDeadline, due <= end { seen += self(.tick, due).map { (due, $0) } }
            return seen
        }
    }

    private func signal(_ from: String, _ to: String?, _ kind: VoiceSignal.Kind) -> VoiceSignal { .init(id: from, to: to, kind: kind) }

    private func relay(lasting seconds: Double, from now: Double = 0) -> VoiceRelay {
        VoiceRelay(urls: ["turn:127.0.0.1"], username: "u", credential: "c", expires: day.addingTimeInterval(now + seconds))
    }

    /// An offering side with its first attempt connected at 1 s, as connection 1 to seat 2.
    private func connected(relay fresh: VoiceRelay? = nil, usingIt: Bool = false) -> Side {
        var side = Side(low, day)
        if let fresh { _ = side(.relay(fresh), 0) }
        _ = side(.joined([2]), 0)
        _ = side(.signal(signal(high, low, .hello), from: 2), 0)
        _ = side(.described(1, sdp: "offer"), 0.1)
        _ = side(.signal(signal(high, low, .answer(1, sdp: "answer")), from: 2), 0.5)
        _ = side(.transport(1, .connected(myRelay: usingIt)), 1)
        return side
    }

    @Test func onlyTheSmallerInstanceOffers() {
        var a = Side(low, day), b = Side(high, day)
        #expect(a(.joined([2]), 0) == [.send(signal(low, nil, .hello), to: 2)])
        #expect(b(.joined([1]), 0) == [.send(signal(high, nil, .hello), to: 1)])
        // Both speak at once.
        // My offer will tell them who I am, and their own hello a moment ago told me.
        #expect(a(.signal(signal(high, nil, .hello), from: 2), 0.1) == [.open(1, offer: nil, relay: nil)])
        #expect(b(.signal(signal(low, nil, .hello), from: 1), 0.1).isEmpty)
        #expect(a(.described(1, sdp: "offer"), 0.2) == [.send(signal(low, high, .offer(1, sdp: "offer")), to: 2)])
        #expect(b(.signal(signal(low, high, .offer(1, sdp: "offer")), from: 1), 0.3) == [.open(1, offer: "offer", relay: nil)])
        // An offer from the side that should answer is not taken.
        #expect(a(.signal(signal(high, low, .offer(9, sdp: "x")), from: 2), 0.3).isEmpty)
    }

    @Test func aLostOfferAndALostAnswerAreSentAgain() {
        var a = Side(low, day), b = Side(high, day)
        _ = a(.joined([2]), 0)
        _ = a(.signal(signal(high, low, .hello), from: 2), 0)
        let offer = signal(low, high, .offer(1, sdp: "offer")), answer = signal(high, low, .answer(1, sdp: "answer"))
        _ = a(.described(1, sdp: "offer"), 0.5)
        let late = VoiceSignal.Candidate(mid: "0", line: 0, sdp: "late")
        #expect(a(.candidates(1, [late]), 0.6) == [.send(signal(low, high, .ice(1, [late])), to: 2)])
        // The candidates were lost with the offer, so they go along again.
        #expect(a(.tick, 4.5) == [.send(offer, to: 2), .send(signal(low, high, .ice(1, [late])), to: 2)])

        _ = b(.joined([1]), 4.6)
        _ = b(.signal(offer, from: 1), 4.6)
        #expect(b(.described(1, sdp: "answer"), 4.7) == [.send(answer, to: 1)])
        #expect(b(.signal(offer, from: 1), 5).isEmpty)
        #expect(b(.signal(offer, from: 1), 8.5) == [.send(answer, to: 1)])
        #expect(a(.signal(answer, from: 2), 5.1) == [.accept(1, answer: "answer")])
        #expect(a(.signal(answer, from: 2), 5.2).isEmpty)
    }

    @Test func aSignalForAnEarlierInstanceIsAnsweredWithWhoIAm() {
        var b = Side(high, day)
        _ = b(.joined([1]), 0)
        #expect(b(.signal(signal(low, other, .offer(4, sdp: "old")), from: 1), 3) == [.send(signal(high, low, .hello), to: 1)])
        var a = connected()
        let effects = a(.signal(signal(other, nil, .hello), from: 2), 3)
        #expect(effects == [.close(1), .open(2, offer: nil, relay: nil)])
        #expect(a.mesh.people == [2: .connecting])
    }

    @Test func aNewSeatKeepsTheVoice() {
        var a = connected()
        #expect(a(.personLeft(2), 5).isEmpty)
        #expect(a.mesh.people.isEmpty)
        #expect(a(.personJoined(4), 10).isEmpty)
        #expect(a(.signal(signal(high, nil, .hello), from: 4), 10.1) == [.send(signal(low, high, .hello), to: 4)])
        #expect(a.mesh.people == [4: .connected])
        #expect(a.mesh.active(at: 4) == 1)
        #expect(a.wait(until: 100).isEmpty)
    }

    @Test func aSeatTakenBySomebodyElse() {
        var a = connected()
        _ = a(.personLeft(2), 5)
        _ = a(.personJoined(2), 6)
        #expect(a(.signal(signal(other, nil, .hello), from: 2), 6.1) == [.open(2, offer: nil, relay: nil)])
        #expect(a.mesh.people == [2: .connecting])
        // The first person did not come back: 60 seconds after leaving their connection goes, the other stays.
        _ = a(.described(2, sdp: "offer"), 6.2)
        _ = a(.signal(signal(other, low, .answer(2, sdp: "answer")), from: 2), 6.3)
        _ = a(.transport(2, .connected(myRelay: false)), 7)
        #expect(a.wait(until: 200).map(\.1) == [.close(1)])
        #expect(a.mesh.people == [2: .connected])
    }

    @Test func oneRelayRequestServesEverybody() {
        var a = Side(low, day)
        _ = a(.joined([2, 3]), 0)
        _ = a(.signal(signal(high, low, .hello), from: 2), 0)
        _ = a(.signal(signal(other, low, .hello), from: 3), 0)
        let effects = a.wait(until: 8).map(\.1)
        #expect(effects.filter { $0 == .requestRelay }.count == 1)
        #expect(a.mesh.people == [2: .connecting, 3: .connecting])
        let fresh = relay(lasting: 3600, from: 9)
        let opened = a(.relay(fresh), 9)
        #expect(Set([3, 4].map { opened.contains(.open($0, offer: nil, relay: fresh)) }) == [true])
        // It did not help either.
        _ = a.wait(until: 17)
        #expect(a.mesh.people == [2: .unreachable, 3: .unreachable])
    }

    @Test func withoutARelayTheOthersAreLeftAlone() {
        var a = connected()
        _ = a(.personJoined(3), 2)
        _ = a(.signal(signal(other, low, .hello), from: 3), 2)
        #expect(a.wait(until: 10).map(\.1).suffix(1) == [.requestRelay])
        #expect(a(.relay(nil), 11).isEmpty)
        #expect(a.mesh.people == [2: .connected, 3: .unreachable])
        // Quietly tried again after 15 seconds, and not asked for a relay so soon.
        let later = a.wait(until: 40)
        #expect(later.first { $0.1 == .open(3, offer: nil, relay: nil) }?.0 == 26)
        #expect(!later.contains { $0.1 == .requestRelay })
        #expect(a.mesh.people == [2: .connected, 3: .unreachable])
    }

    @Test func aRelayIsRenewedWithoutAGap() {
        var a = connected(relay: relay(lasting: 3600), usingIt: true)
        #expect(a.wait(until: 3359).isEmpty)
        #expect(a.wait(until: 3360).map(\.1) == [.requestRelay])
        let fresh = relay(lasting: 3600, from: 3361)
        #expect(a(.relay(fresh), 3361) == [.open(2, offer: nil, relay: fresh)])
        #expect(a.mesh.active(at: 2) == 1)
        _ = a(.described(2, sdp: "offer"), 3361.2)
        _ = a(.signal(signal(high, low, .answer(2, sdp: "answer")), from: 2), 3361.4)
        #expect(a.mesh.people == [2: .connected])
        // The other side may need a moment longer, so the old one stays open, but silent.
        #expect(a(.transport(2, .connected(myRelay: true)), 3362).isEmpty)
        #expect(a.mesh.active(at: 2) == 2)
        #expect(a.mesh.isHeard(2) && !a.mesh.isHeard(1))
        #expect(a.wait(until: 3400).map(\.1) == [.close(1)])
    }

    @Test func theSameRelayAgainIsNothingNew() {
        let held = relay(lasting: 3600)
        var a = connected(relay: held, usingIt: true)
        #expect(a.wait(until: 3360).map(\.1) == [.requestRelay])
        #expect(a(.relay(held), 3361).isEmpty)
        #expect(a.wait(until: 3389).isEmpty)
        #expect(a.wait(until: 3390).map(\.1) == [.requestRelay])
        let fresh = relay(lasting: 3600, from: 3391)
        #expect(a(.relay(fresh), 3391) == [.open(2, offer: nil, relay: fresh)])
    }

    @Test func aRelayRenewedDuringAnAttemptIsStillUsed() {
        var a = connected(relay: relay(lasting: 120), usingIt: true)
        #expect(a(.signal(signal(high, low, .again(1)), from: 2), 59).count == 1)
        _ = a(.described(2, sdp: "offer"), 59.5)
        _ = a(.signal(signal(high, low, .answer(2, sdp: "answer")), from: 2), 59.8)
        #expect(a.wait(until: 60).map(\.1) == [.requestRelay])
        let fresh = relay(lasting: 120, from: 61)
        #expect(a(.relay(fresh), 61).isEmpty)
        // Connected with the credentials that are about to end. The other side gets the time to change over first.
        #expect(a(.transport(2, .connected(myRelay: true)), 62).isEmpty)
        #expect(a.wait(until: 64).map(\.1) == [.close(1), .open(3, offer: nil, relay: fresh)])
    }

    @Test func theOldConnectionTakesOverAgainWhenTheNewOneDoesNotLast() {
        var a = connected()
        _ = a(.signal(signal(high, low, .again(1)), from: 2), 10)
        _ = a(.described(2, sdp: "offer"), 10.2)
        _ = a(.signal(signal(high, low, .answer(2, sdp: "answer")), from: 2), 10.4)
        _ = a(.transport(2, .connected(myRelay: false)), 11)
        #expect(a(.transport(2, .failed), 12) == [.close(2)])
        #expect(a.mesh.people == [2: .connected])
        #expect(a.mesh.isHeard(1))
        #expect(a.wait(until: 200).isEmpty)
    }

    @Test func aRefusedRenewalLeavesTheVoiceAlone() {
        var a = connected(relay: relay(lasting: 3600), usingIt: true)
        #expect(a.wait(until: 3360).map(\.1) == [.requestRelay])
        #expect(a(.relay(nil), 3361).isEmpty)
        #expect(a.wait(until: 3421).map { $0.0 } == [3421])
        #expect(a(.relay(nil), 3422).isEmpty)
        #expect(a.mesh.people == [2: .connected])
    }

    @Test func hearingOfTheSamePeopleAgainKeepsTheVoice() {
        var a = connected()
        #expect(a(.personJoined(2), 5).isEmpty)
        #expect(a.mesh.people == [2: .connected])
        #expect(a(.joined([2]), 10) == [.send(signal(low, nil, .hello), to: 2)])
        #expect(a.mesh.isHeard(1))
        #expect(a(.signal(signal(high, low, .hello), from: 2), 10.1).isEmpty)
        #expect(a.mesh.people == [2: .connected])
        #expect(a.mesh.active(at: 2) == 1)
        #expect(a.wait(until: 200).isEmpty)
    }

    @Test func aDirectConnectionNeedsNoRenewal() {
        var a = connected(relay: relay(lasting: 3600))
        #expect(a.wait(until: 10_000).isEmpty)
    }

    @Test func aFloodOfSignalsDoesNotMakeMeFloodTheRoom() {
        var a = connected()
        let sent = (0..<500).flatMap { a(.signal(signal(high, nil, .hello), from: 2), 2 + Double($0) / 100) }
        #expect(sent.count <= VoiceMesh.signalsPerTenSeconds)
    }

    @Test func aNewIdWithEveryMessageGetsNoFurther() {
        for (me, theirs) in [(low, "f"), (high, "0")] {
            var side = Side(me, day)
            _ = side(.joined([2]), 0)
            let effects = (0..<300).flatMap { k -> [VoiceMesh.Effect] in
                let id = theirs + String(repeating: "0", count: 28) + String(100 + k)
                return side(.signal(theirs == "f" ? signal(id, nil, .hello) : signal(id, me, .offer(1, sdp: "offer")), from: 2), 1 + Double(k) / 100)
            }
            let opened = effects.filter { if case .open = $0 { true } else { false } }
            #expect((1...4).contains(opened.count))
            #expect(effects.filter { if case .send = $0 { true } else { false } }.count <= 4)
        }
    }

    @Test func aRestartOnTheSameSeatIsAnsweredAtOnce() {
        var a = connected()
        _ = a(.signal(signal(high, nil, .hello), from: 2), 9.9)
        _ = a(.personJoined(2), 10)
        #expect(a(.signal(signal(other, nil, .hello), from: 2), 10.1) == [.close(1), .open(2, offer: nil, relay: nil)])

        var b = Side(high, day)
        _ = b(.joined([1]), 0)
        _ = b(.signal(signal(low, high, .offer(1, sdp: "first")), from: 1), 1)
        _ = b(.personJoined(1), 1.2)
        #expect(b(.signal(signal(other, high, .offer(1, sdp: "second")), from: 1), 1.4) == [.close(1), .open(2, offer: "second", relay: nil)])
    }

    @Test func nobodyTakesOverAVoiceWithSomebodyElsesId() {
        var a = Side(high, day)
        _ = a(.joined([2, 3]), 0)
        _ = a(.signal(signal(other, high, .hello), from: 2), 0)
        _ = a(.signal(signal(low, high, .offer(1, sdp: "offer")), from: 3), 0)
        _ = a(.described(1, sdp: "answer"), 0.2)
        _ = a(.transport(1, .connected(myRelay: false)), 1)
        #expect(a(.signal(signal(low, high, .offer(2_147_483_647, sdp: "false")), from: 2), 1.5).isEmpty)
        #expect(a.mesh.people == [2: .connecting, 3: .connected])
        #expect(a.mesh.active(at: 3) == 1 && a.mesh.isHeard(1))
        // The real one is still listened to.
        #expect(a(.signal(signal(low, high, .offer(2, sdp: "newer")), from: 3), 1.8) == [.open(2, offer: "newer", relay: nil)])
    }

    @Test func aReplacementGetsMoreTimeThanAFirstConnection() {
        func replacing() -> Side {
            var side = connected()
            #expect(side(.signal(signal(high, low, .again(1)), from: 2), 10) == [.open(2, offer: nil, relay: nil)])
            _ = side(.described(2, sdp: "offer"), 10.2)
            _ = side(.signal(signal(high, low, .answer(2, sdp: "answer")), from: 2), 10.4)
            return side
        }
        var a = replacing()
        #expect(a.wait(until: 29).isEmpty)
        #expect(a.wait(until: 30).map(\.1) == [.close(2)])
        #expect(a.mesh.people == [2: .connected])
        // Once the older one is gone, somebody is waiting.
        var b = replacing()
        #expect(b(.transport(1, .failed), 15) == [.close(1)])
        #expect(b.wait(until: 17).isEmpty)
        #expect(b.wait(until: 18).map(\.1) == [.close(2), .requestRelay])
        // When it breaks later than that, there is a new attempt at once.
        var c = replacing()
        #expect(c(.transport(1, .failed), 20) == [.close(1), .close(2), .open(3, offer: nil, relay: nil)])
        #expect(c.mesh.people == [2: .connecting])
    }

    @Test func theAnsweringSideAsksOnlyWhenTheOtherOneDoesNotStart() {
        func broken() -> Side {
            var side = Side(high, day)
            _ = side(.joined([1]), 0)
            _ = side(.signal(signal(low, high, .offer(1, sdp: "offer")), from: 1), 0)
            _ = side(.described(1, sdp: "answer"), 0.2)
            _ = side(.transport(1, .connected(myRelay: false)), 1)
            #expect(side(.transport(1, .failed), 10) == [.close(1)])
            return side
        }
        var a = broken()
        #expect(a.wait(until: 10.9).isEmpty)
        #expect(a.wait(until: 11).map(\.1) == [.send(signal(high, low, .again(1)), to: 1)])
        var b = broken()
        #expect(b(.signal(signal(low, high, .offer(2, sdp: "newer")), from: 1), 10.5) == [.open(2, offer: "newer", relay: nil)])
        #expect(b.wait(until: 14).isEmpty)
    }

    // MARK: Everything at once, in every order

    /// Few signals are sent, so each one counts: whichever gets lost, everybody still has a next step.
    @Test func anySingleSignalMayGetLost() {
        var slowest = 0.0, story = "", total = 0.0, count = 0
        for scene in VoiceWorld.Scene.allCases {
            for lost in 1...45 {
                for seed in UInt64(1)...4 {
                    let world = VoiceWorld(seed: seed, slowShare: 0, losing: lost)
                    let time = world.play(scene)
                    #expect(time != nil && world.failure == nil, "\(scene), signal \(lost) lost, seed \(seed): \(world.failure ?? "not connected after two minutes")")
                    total += time ?? 120
                    count += 1
                    if let time, time > slowest { (slowest, story) = (time, "\(scene), signal \(lost) lost, seed \(seed)") }
                }
            }
        }
        // Nothing waits for the slow retries of somebody who cannot be reached.
        #expect(slowest < 30, "\(story)")
        if ProcessInfo.processInfo.environment["VOICE_ROUNDS"] != nil { print("rounds with one lost signal: slowest \(slowest) s, \(story), on average \(total / Double(count)) s") }
    }

    @Test func anyOrderOfEventsEndsWithEverybodyConnected() {
        let wanted = ProcessInfo.processInfo.environment["VOICE_ROUNDS"].flatMap(Int.init)
        let rounds = wanted ?? 400
        let first = ProcessInfo.processInfo.environment["VOICE_SEED"].flatMap(UInt64.init) ?? 1
        let summary = Summary()
        DispatchQueue.concurrentPerform(iterations: 4) { lane in
            for round in stride(from: lane, to: rounds, by: 4) {
                let world = VoiceWorld(seed: first + UInt64(round))
                world.run()
                summary.add(world)
            }
        }
        #expect(summary.failures.isEmpty, "\(summary.failures.count) of \(rounds) rounds: \(summary.failures.prefix(5).joined(separator: "\n"))")
        // Far enough below the limit that it never had to drop anything.
        #expect(summary.busiest < VoiceMesh.signalsPerTenSeconds, "seed \(summary.busiestSeed)")
        if wanted != nil { print("rounds \(rounds), busiest 10 s: \(summary.busiest) signals (seed \(summary.busiestSeed)), slowest recovery \(summary.slowest) s (seed \(summary.slowestSeed)), attempts \(summary.attempts), relayed \(summary.relayed), unreachable pairs \(summary.unreachable)") }
    }

    /// VOICE_TABLE=<rounds per row> prints how long friends wait for each other's voices. VOICE_SCENE picks one case, and
    /// VOICE_LOG=<seed> tells the story of one round.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VOICE_TABLE"] != nil)) func howLongFriendsWait() {
        let environment = ProcessInfo.processInfo.environment
        let rounds = environment["VOICE_TABLE"].flatMap(Int.init) ?? 1000
        let only = environment["VOICE_LOG"].flatMap(UInt64.init)
        for slow in [0, 0.01, 0.1] {
            for scene in VoiceWorld.Scene.allCases where environment["VOICE_SCENE"].map({ $0 == "\(scene)" }) ?? true {
                for isQueued in [false, true] {
                    let times = Times()
                    DispatchQueue.concurrentPerform(iterations: 4) { lane in
                        for round in stride(from: lane, to: rounds, by: 4) where only == nil || only == UInt64(round + 1) {
                            let world = VoiceWorld(seed: UInt64(round + 1), isQueued: isQueued, slowShare: slow)
                            times.add(world.play(scene), world)
                        }
                    }
                    print("row | \(scene) | slow \(slow) | \(isQueued ? "queue" : "no queue") | \(times.line)")
                }
            }
        }
    }

    private final class Times: @unchecked Sendable {
        private let lock = NSLock()
        private var times: [(Double, UInt64)] = []
        private var never: [UInt64] = [], failures: [String] = [], gaveUp = 0, held = 0.0
        /// Signals of each person: all, then hello, offer, answer, ice, again.
        private var counts: [[Int]] = [[], [], [], [], [], []]

        func add(_ time: Double?, _ world: VoiceWorld) {
            lock.withLock {
                if let time { times.append((time, world.seed)) } else { never.append(world.seed) }
                if let failure = world.failure { failures.append("seed \(world.seed): \(failure)") }
                gaveUp += world.gaveUp
                for person in world.sentByKind {
                    counts[0].append(person.reduce(0, +))
                    for (kind, count) in person.enumerated() { counts[kind + 1].append(count) }
                }
                held = max(held, world.longestHeld)
            }
        }

        var line: String {
            let sorted = times.sorted { $0.0 < $1.0 }
            func at(_ share: Double) -> String { sorted.isEmpty ? "-" : String(format: "%.1f", sorted[min(sorted.count - 1, Int(share * Double(sorted.count)))].0) }
            let kinds = zip(["all", "hello", "offer", "answer", "ice", "again"], counts).map { (name: String, values: [Int]) -> String in
                let sorted = values.sorted()
                guard !sorted.isEmpty else { return "\(name) -" }
                return "\(name) \(sorted[sorted.count / 2])/\(sorted[sorted.count * 99 / 100])/\(sorted[sorted.count - 1])"
            }
            let parts: [String] = [
                "median \(at(0.5))", "99% \(at(0.99))", "worst \(at(1)) (seed \(sorted.last?.1 ?? 0))",
                String(format: "given up per 100 rounds %.1f", Double(gaveUp) * 100 / Double(times.count + never.count)),
                String(format: "longest in the queue %.1f", held),
                "never \(never.count) \(never.prefix(3))", "failures \(failures.count) \(failures.prefix(2))",
                "signals per person, median/99%/worst: \(kinds.joined(separator: ", "))",
            ]
            return parts.joined(separator: " | ")
        }
    }

    private final class Summary: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var failures: [String] = []
        private(set) var busiest = 0, busiestSeed: UInt64 = 0, slowest = 0.0, slowestSeed: UInt64 = 0
        private(set) var attempts = 0, relayed = 0, unreachable = 0

        func add(_ world: VoiceWorld) {
            lock.withLock {
                if let failure = world.failure { failures.append("seed \(world.seed): \(failure)") }
                if world.busiest > busiest { (busiest, busiestSeed) = (world.busiest, world.seed) }
                if world.slowestRecovery > slowest { (slowest, slowestSeed) = (world.slowestRecovery, world.seed) }
                attempts += world.attempts
                relayed += world.relayed
                unreachable += world.unreachablePairs
            }
        }
    }
}

/// Up to four people, their room and the network between them, on a clock of its own.
private final class VoiceWorld {
    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// One end of a connection.
    private final class End {
        let name: String
        let process: Process
        let connection: Int
        let relay: VoiceRelay?
        /// The far end's description, once it is applied.
        var far: String?
        /// Some candidates come after the description; without them the far end finds no way.
        var lateCandidates: Bool
        var candidatesArrived = false
        var isDescribed = false
        var isClosed = false
        var isConnected = false
        var isBroken = false
        /// The pair has been told to connect.
        var isJoining = false

        init(_ process: Process, _ connection: Int, _ relay: VoiceRelay?, lateCandidates: Bool) {
            name = "\(process.id)/\(connection)"
            self.process = process
            self.connection = connection
            self.relay = relay
            self.lateCandidates = lateCandidates
        }
    }

    /// A running app. A restart makes a new one.
    private final class Process {
        let id: String
        let person: Int
        var mesh: VoiceMesh
        var ends: [Int: End] = [:]
        var isAlive = true
        var socket: Socket?
        var askedForRelay = false
        var relay: VoiceRelay?
        var relayRefusedAt = -Double.infinity
        var sent: [Double] = []
        var tickAt = Double.infinity
        var outbox = Outbox()
        /// When it last answered the arrival of somebody on a seat.
        var greetedAt: [Int: Double] = [:]
        /// hello, offer, answer, ice, again
        var sentByKind = [0, 0, 0, 0, 0]
        /// When this process last lost sight of an instance's seat.
        var lostSeatAt: [String: Double] = [:]

        init(id: String, person: Int) {
            self.id = id
            self.person = person
            mesh = VoiceMesh(id: id)
        }
    }

    private final class Socket {
        let process: Process
        var seat = 0
        var isOpenAtServer = false
        var isOpenAtClient = true
        var upFree = 0.0, downFree = 0.0
        init(_ process: Process) { self.process = process }
    }

    /// What the room's client holds back: `WatchPace` and the order of `WatchConnection.deliver`, in seconds.
    private struct Outbox {
        var messages = 0
        /// Only the newest of a kind waits.
        var notices: [String] = []
        var signals: [(signal: VoiceSignal, seat: Int, since: Double)] = []
        var turn = 0
        private var tokens = 15.0, voice = 10.0, last = 0.0

        var isEmpty: Bool { messages == 0 && notices.isEmpty && signals.isEmpty }

        mutating func take(at now: Double, signal: Bool) -> Double {
            tokens = min(15, tokens + (now - last) * 3)
            voice = min(10, voice + (now - last) * 2)
            last = now
            let wait = signal ? max((6 - tokens) / 3, (1 - voice) / 2) : (1 - tokens) / 3
            guard wait <= 0 else { return (wait * 1000).rounded(.up) / 1000 }
            tokens -= 1
            if signal { voice -= 1 }
            return 0
        }

        /// A new connection starts with nothing waiting, but not with new tokens.
        mutating func clear() {
            messages = 0
            notices = []
            signals = []
        }
    }

    private struct Seat { var person: Int, socket: Socket?, leftAt: Double }

    private struct Pair: Hashable {
        let a: Int, b: Int
        init(_ x: Int, _ y: Int) { (a, b) = (min(x, y), max(x, y)) }
    }

    let seed: UInt64
    private(set) var failure: String?
    private(set) var busiest = 0, slowestRecovery = 0.0, attempts = 0, relayed = 0, unreachablePairs = 0
    /// Attempts closed before they connected, and the longest a signal waited for its turn.
    private(set) var gaveUp = 0, longestHeld = 0.0

    private var random: Random
    private var now = 0.0
    private var queue = Heap()
    private var log: [String] = []
    private let keepsLog: Bool

    private var people: [Int: Process] = [:]
    private var seats: [Int: Seat] = [:]
    private var ends: [String: End] = [:]
    /// Pairs whose packets do not get through directly at the moment, and those that never do.
    private var cut: Set<Pair> = []
    private var needsRelay: Set<Pair> = []
    private var refusedRelay: Set<Int> = []
    /// Signals between these are lost.
    private var deaf: Set<Pair> = []
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    /// From here on nothing goes wrong any more, and nobody may notice anything.
    private var quietSince = Double.infinity
    /// Whether the room's client paces what is sent.
    private let isQueued: Bool
    /// How many messages take half a second or more.
    private let slowShare: Double
    private var arrivedAt = 0.0
    /// With STUN, some candidates always come later than the description: one `ice` per attempt and side.
    private var iceIsAlwaysLate = false
    /// Only of the one who joins, when one joins three: the others have less to say.
    var sentByKind: [[Int]] { people.values.filter { !countsNewcomer || $0.person == 3 }.sorted { $0.person < $1.person }.map(\.sentByKind) }
    private var countsNewcomer = false
    /// Which signal of a scene gets lost, counted from the moment its clock starts.
    private let losing: Int?
    private var transmitted = 0

    init(seed: UInt64, isQueued: Bool = true, slowShare: Double = 0.1, losing: Int? = nil) {
        self.losing = losing
        self.seed = seed
        self.isQueued = isQueued
        self.slowShare = slowShare
        random = Random(state: seed)
        keepsLog = ProcessInfo.processInfo.environment["VOICE_LOG"] == "\(seed)"
    }

    // MARK: Clock

    private struct Heap {
        private var items: [(time: Double, order: Int, run: () -> Void)] = []
        private var count = 0
        var isEmpty: Bool { items.isEmpty }
        var first: Double? { items.first?.time }

        mutating func push(_ time: Double, _ run: @escaping () -> Void) {
            count += 1
            items.append((time, count, run))
            var i = items.count - 1
            while i > 0, precedes(i, (i - 1) / 2) { items.swapAt(i, (i - 1) / 2); i = (i - 1) / 2 }
        }

        mutating func pop() -> (time: Double, run: () -> Void) {
            items.swapAt(0, items.count - 1)
            let last = items.removeLast()
            var i = 0
            while true {
                var least = i
                for child in [2 * i + 1, 2 * i + 2] where child < items.count && precedes(child, least) { least = child }
                if least == i { return (last.time, last.run) }
                items.swapAt(i, least)
                i = least
            }
        }

        private func precedes(_ i: Int, _ j: Int) -> Bool { (items[i].time, items[i].order) < (items[j].time, items[j].order) }
    }

    private func after(_ delay: Double, _ run: @escaping () -> Void) { queue.push(now + delay, run) }

    private func advance(to end: Double) {
        while failure == nil, let next = queue.first, next <= end {
            let item = queue.pop()
            now = item.time
            item.run()
        }
        now = end
    }

    private func pick(_ range: ClosedRange<Double>) -> Double { .random(in: range, using: &random) }
    private func chance(_ p: Double) -> Bool { pick(0...1) < p }
    private func note(_ text: @autoclosure () -> String) { if keepsLog { log.append(String(format: "%8.3f ", now) + text()) } }
    private func fail(_ text: String) {
        guard failure == nil else { return }
        failure = String(format: "at %.3f s: ", now) + text
    }

    // MARK: A round

    func run() {
        defer { if keepsLog { print(log.joined(separator: "\n")) } }
        let count = Int.random(in: 2...4, using: &random)
        for a in 0..<count {
            for b in a + 1..<count where chance(0.15) { needsRelay.insert(Pair(a, b)) }
            if chance(0.2) { refusedRelay.insert(a) }
            after(pick(0...3)) { self.startUp(a) }
        }
        let trouble = pick(5...150)
        var time = 0.0
        while time < trouble {
            time += pick(0...1) < 0.3 ? pick(0...0.5) : pick(0...20)
            queue.push(time) { self.somethingHappens(among: count) }
        }
        advance(to: max(trouble, time))
        // The trouble ends. Whoever is away for good stays away.
        cut = []
        deaf = []
        for person in 0..<count {
            if let process = people[person] {
                if process.socket?.isOpenAtClient != true { connect(process) }
            } else if chance(0.7) { startUp(person) }
        }
        settle()
    }

    enum Scene: CaseIterable { case fourAtOnce, oneJoinsThree, restartVoicesUp, restartVoicesBroken, fourAtOnceOneNeedsRelay }

    /// Seconds from the last arrival until everybody hears everybody. Nil when that takes more than two minutes.
    func play(_ scene: Scene) -> Double? {
        countsNewcomer = scene == .oneJoinsThree
        defer { if keepsLog { print(log.joined(separator: "\n")) } }
        iceIsAlwaysLate = true
        if scene == .fourAtOnceOneNeedsRelay { for other in 1..<4 { needsRelay.insert(Pair(0, other)) } }
        for person in 0..<(scene == .oneJoinsThree ? 3 : 4) { after(pick(0...1)) { self.startUp(person) } }
        if scene == .fourAtOnce || scene == .fourAtOnceOneNeedsRelay { return waitForEverybody(4) }

        guard waitForEverybody(scene == .oneJoinsThree ? 3 : 4) != nil else { return nil }
        advance(to: now + pick(15...40))
        gaveUp = 0
        for process in people.values { process.sentByKind = [0, 0, 0, 0, 0] }
        longestHeld = 0
        transmitted = 0
        if scene == .oneJoinsThree { startUp(3) } else { restartServer(breakingVoices: scene == .restartVoicesBroken) }
        return waitForEverybody(4)
    }

    private func waitForEverybody(_ count: Int) -> Double? {
        let limit = now + 120
        while failure == nil, now < limit {
            advance(to: now + 0.05)
            if people.count == count, everybodyHears() { return now - arrivedAt }
        }
        return nil
    }

    private func everybodyHears() -> Bool {
        people.values.allSatisfy { process in
            process.mesh.people.count == people.count - 1 && process.mesh.people.allSatisfy { seat, state in
                state == .connected && process.mesh.active(at: seat).flatMap { process.ends[$0] }.map(isHealthy) ?? false
            }
        }
    }

    private func restartServer(breakingVoices: Bool) {
        note("the server restarts")
        let processes = people.values.sorted { $0.person < $1.person }
        for process in processes {
            process.socket?.isOpenAtServer = false
            process.socket?.isOpenAtClient = false
        }
        // It may have forgotten who sat where.
        if chance(0.5) { seats = [:] }
        for seat in seats.keys {
            seats[seat]?.socket = nil
            seats[seat]?.leftAt = now
        }
        let back = now + pick(0.2...3)
        for process in processes {
            if breakingVoices { fade(process.ends.values.sorted { $0.connection < $1.connection }) }
            handle(process, .roomLost)
            comeBack(process, after: back, attempt: 0)
        }
    }

    private func comeBack(_ process: Process, after back: Double, attempt: Int) {
        after([0.5, 1, 2, 4, 8, 15][min(attempt, 5)] * pick(0.75...1.25)) {
            if self.now < back { self.comeBack(process, after: back, attempt: attempt + 1) } else { self.connect(process) }
        }
    }

    private func somethingHappens(among count: Int) {
        let person = Int.random(in: 0..<count, using: &random)
        let other = (person + Int.random(in: 1..<count, using: &random)) % count
        let pair = Pair(person, other)
        guard let process = people[person] else { return startUp(person) }
        switch Int.random(in: 0..<12, using: &random) {
        case 0:
            note("person \(person) leaves")
            process.socket.map(leave)
            stop(process)
        case 1, 2:
            note("person \(person) is killed")
            process.socket.map { socket in
                socket.isOpenAtClient = false
                // The server may hear of it only after the new instance is there.
                after(chance(0.5) ? 0.05 : pick(0...8)) { self.serverLoses(socket) }
            }
            stop(process)
            if chance(0.8) { after(pick(0.1...6)) { self.startUp(person) } }
        case 3, 4:
            guard let socket = process.socket, socket.isOpenAtClient else { return connect(process) }
            note("person \(person) loses the room")
            drop(socket)
            // Beyond 60 seconds the seat is anybody's.
            after(chance(0.8) ? pick(0.1...10) : pick(50...80)) {
                if process.isAlive, process.socket?.isOpenAtClient != true { self.connect(process) }
            }
        case 5, 6:
            note("network between \(pair) breaks")
            cut.insert(pair)
            breakConnections(of: pair)
            after(pick(0.5...25)) { self.cut.remove(pair) }
        case 7:
            note("signals between \(pair) are lost")
            deaf.insert(pair)
            after(pick(0.5...15)) { self.deaf.remove(pair) }
        case 8:
            // Only one side notices.
            if let end = process.ends.values.filter({ $0.isConnected }).min(by: { $0.name < $1.name }) {
                note("\(end.name) fails on one side")
                end.isBroken = true
                self.tell(end, .failed)
            }
        case 9:
            guard let socket = process.socket, socket.isOpenAtServer else { return }
            note("person \(person) is told again who is there")
            let others = seats.filter { $0.key != socket.seat && $0.value.socket != nil }.keys.sorted()
            deliver(to: socket) { self.handle(process, .joined(others)) }
        case 10:
            guard let socket = process.socket, socket.isOpenAtServer else { return }
            note("the others are told again that person \(person) joined")
            for (number, seat) in seats.sorted(by: { $0.key < $1.key }) where number != socket.seat {
                seat.socket.map { deliver(to: $0) { self.handle($0, .personJoined(socket.seat)) } }
            }
        default:
            if chance(0.5) { refusedRelay.formSymmetricDifference([person]) }
        }
    }

    // MARK: Apps

    private func startUp(_ person: Int) {
        guard people[person] == nil else { return }
        let process = Process(id: (0..<32).map { _ in String(Int.random(in: 0..<16, using: &random), radix: 16) }.joined(), person: person)
        note("person \(person) starts as \(process.id.prefix(4))")
        people[person] = process
        arrivedAt = now
        connect(process)
    }

    private func stop(_ process: Process) {
        process.isAlive = false
        people[process.person] = nil
        for end in process.ends.values.sorted(by: { $0.connection < $1.connection }) { close(end) }
    }

    private func loseSight(of seat: Int, _ process: Process) {
        if let them = process.mesh.person(at: seat) { process.lostSeatAt[them] = now }
    }

    private func handle(_ process: Process, _ event: VoiceMesh.Event) {
        guard process.isAlive, failure == nil else { return }
        let before = process.mesh.people
        switch event {
        case .joined, .roomLost: for seat in before.keys { loseSight(of: seat, process) }
        case .personLeft(let seat):
            loseSight(of: seat, process)
            process.outbox.signals.removeAll { $0.seat == seat }
        // Somebody else may have the seat by now.
        case .personJoined(let seat): process.outbox.signals.removeAll { $0.seat == seat }
        default: break
        }
        for effect in process.mesh.handle(event, at: now, wallClock: start.addingTimeInterval(now)) { carryOut(effect, process) }
        for seat in process.mesh.people.keys {
            if let them = process.mesh.person(at: seat) { process.lostSeatAt[them] = nil }
        }
        if keepsLog, process.mesh.people != before { note("  \(process.id.prefix(4)) sees \(process.mesh.people)") }
        guard process.mesh.nextDeadline != process.tickAt else { return }
        process.tickAt = process.mesh.nextDeadline ?? .infinity
        guard process.tickAt < .infinity else { return }
        if process.tickAt <= now { return fail("a timer of \(process.id.prefix(4)) is still due after it ran") }
        let due = process.tickAt
        queue.push(due) { if process.tickAt == due { process.tickAt = -1; self.handle(process, .tick) } }
    }

    private func carryOut(_ effect: VoiceMesh.Effect, _ process: Process) {
        switch effect {
        case .send(let signal, let seat):
            note("  \(process.id.prefix(4)) -> seat \(seat): \(signal.kind)")
            process.sent.removeAll { $0 <= now - 10 }
            process.sent.append(now)
            switch signal.kind {
            case .hello: process.sentByKind[0] += 1
            case .offer: process.sentByKind[1] += 1
            case .answer: process.sentByKind[2] += 1
            case .ice: process.sentByKind[3] += 1
            case .again: process.sentByKind[4] += 1
            }
            busiest = max(busiest, process.sent.count)
            guard let socket = process.socket, socket.isOpenAtClient else { return fail("a signal is sent without a room") }
            guard isQueued else { return transmit(signal, socket, to: seat) }
            process.outbox.signals.append((signal, seat, now))
            post(process)
        case .open(let connection, let offer, let relay):
            attempts += 1
            if let relay, relay.expires <= start.addingTimeInterval(now) { fail("an expired relay is used") }
            guard process.ends[connection] == nil else { return fail("connection \(connection) is opened twice") }
            let end = End(process, connection, relay, lateCandidates: iceIsAlwaysLate || chance(0.3))
            note("  \(process.id.prefix(4)) opens \(connection) \(offer.map { "for \($0.prefix(4))" } ?? "to offer")")
            process.ends[connection] = end
            ends[end.name] = end
            end.far = offer
            if process.ends.count > 3 * 3 { fail("\(process.ends.count) connections are open") }
            after(pick(0.01...0.7)) {
                guard !end.isClosed else { return }
                end.isDescribed = true
                self.handle(process, .described(connection, sdp: end.name))
                if end.lateCandidates {
                    self.after(self.pick(0...1.5)) {
                        if !end.isClosed { self.handle(process, .candidates(connection, [.init(mid: "0", line: 0, sdp: end.name)])) }
                    }
                }
                self.join(end)
            }
        case .accept(let connection, let answer):
            guard let end = process.ends[connection], end.far == nil else { return fail("an answer arrives for connection \(connection), which wants none") }
            if ends[answer]?.far != end.name { fail("the answer \(answer) is for another offer") }
            end.far = answer
            join(end)
        case .add(let connection, let candidates):
            guard let end = process.ends[connection] else { return fail("candidates for a closed connection") }
            if candidates.contains(where: { $0.sdp == end.far }) {
                end.candidatesArrived = true
                join(end)
            }
        case .close(let connection):
            guard let end = process.ends[connection] else { return fail("connection \(connection) is closed twice") }
            note("  \(process.id.prefix(4)) closes \(connection)")
            if !end.isConnected { gaveUp += 1 }
            if isHealthy(end), let far = end.far.flatMap({ ends[$0] }), far.process.isAlive,
               now < (process.lostSeatAt[far.process.id] ?? .infinity) + 59.9 {
                if !process.ends.values.contains(where: { $0 !== end && $0.isConnected && $0.far.flatMap { ends[$0] }?.process === far.process }) {
                    fail("\(end.name) is closed although it works and nothing replaces it")
                }
                if now > quietSince, far.process.mesh.isHeard(far.connection) { fail("\(end.name) is closed while the other side listens to it") }
            }
            close(end)
        case .requestRelay:
            if process.askedForRelay { fail("a relay is asked for twice at once") }
            process.askedForRelay = true
            say(process)
            after(pick(0.05...5)) {
                process.askedForRelay = false
                if self.refusedRelay.contains(process.person) {
                    process.relay = nil
                    process.relayRefusedAt = self.now
                } else if (process.relay?.expires ?? self.start) <= self.start.addingTimeInterval(self.now + 300) {
                    // The room hands out what it holds while that lasts 5 minutes.
                    process.relay = VoiceRelay(urls: ["turn:relay"], username: "u", credential: "c", expires: self.start.addingTimeInterval(self.now + (self.chance(0.5) ? 120 : 3600)))
                }
                self.handle(process, .relay(process.relay))
            }
        }
    }

    // MARK: Room, as in docs/WATCH_PROTOCOL.md

    private func delay() -> Double { chance(slowShare) ? pick(0.5...3) : pick(0.01...0.2) }

    /// A state, a line of chat or a relay request; with a name, a notice, of which only the newest waits.
    private func say(_ process: Process, _ notice: String? = nil) {
        guard isQueued, process.isAlive, process.socket?.isOpenAtClient == true else { return }
        if let notice {
            if !process.outbox.notices.contains(notice) { process.outbox.notices.append(notice) }
        } else {
            process.outbox.messages += 1
        }
        post(process)
    }

    private func post(_ process: Process) {
        while let socket = process.socket, socket.isOpenAtClient, !process.outbox.isEmpty {
            let isSignal = process.outbox.messages == 0 && process.outbox.notices.isEmpty
            process.outbox.turn += 1
            let turn = process.outbox.turn, wait = process.outbox.take(at: now, signal: isSignal)
            guard wait == 0 else { return after(wait) { if process.isAlive, process.outbox.turn == turn { self.post(process) } } }
            if isSignal {
                let item = process.outbox.signals.removeFirst()
                longestHeld = max(longestHeld, now - item.since)
                if now > item.since { note("  \(process.id.prefix(4)) => seat \(item.seat) after \(String(format: "%.1f", now - item.since)) s: \(item.signal.kind)") }
                transmit(item.signal, socket, to: item.seat)
            } else {
                if process.outbox.messages > 0 { process.outbox.messages -= 1 } else { process.outbox.notices.removeFirst() }
                socket.upFree = max(socket.upFree, now + delay())
            }
        }
    }

    private func transmit(_ signal: VoiceSignal, _ socket: Socket, to seat: Int) {
        socket.upFree = max(socket.upFree, now + delay())
        transmitted += 1
        if transmitted == losing { return note("  that one is lost") }
        queue.push(socket.upFree) { self.serverForwards(signal, from: socket, to: seat) }
    }

    /// What the rest of the app has to say on arrival.
    private func arrive(_ process: Process, on socket: Socket) {
        guard isQueued else { return }
        process.greetedAt = [:]
        say(process, "hello")
        for k in 0..<5 { after(Double(k) * 0.2) { if process.socket === socket { self.say(process, "clock") } } }
        after(0.01) { if process.socket === socket { self.say(process, "status") } }
        // The film loads and is lined up, and people talk.
        for _ in 0..<3 { after(pick(0.2...6)) { if process.socket === socket { self.say(process, "status") } } }
        for _ in 0..<2 { after(pick(0.2...6)) { if process.socket === socket { self.say(process) } } }
        chatter(process, on: socket)
    }

    private func chatter(_ process: Process, on socket: Socket) {
        after(pick(1...20)) {
            guard process.isAlive, process.socket === socket, socket.isOpenAtClient else { return }
            self.say(process)
            self.chatter(process, on: socket)
        }
    }

    private func welcome(_ seat: Int, _ process: Process) {
        guard now >= (process.greetedAt[seat] ?? -.infinity) + 2 else { return }
        process.greetedAt[seat] = now
        say(process, "hello \(seat)")
        say(process, "status \(seat)")
    }

    private func connect(_ process: Process) {
        let socket = Socket(process)
        process.socket = socket
        process.outbox.clear()
        after(delay()) {
            guard socket.isOpenAtClient else { return }
            let token = process.person
            socket.isOpenAtServer = true
            if let (number, seat) = self.seats.first(where: { $0.value.person == token }) {
                // The same person again: the old connection is closed, nobody hears of a `leave`.
                seat.socket?.isOpenAtServer = false
                socket.seat = number
            } else {
                let held = self.seats.filter { $0.value.socket == nil && self.now < $0.value.leftAt + 60 }
                let free = (1...4).first { self.seats[$0]?.socket == nil && held[$0] == nil }
                socket.seat = free ?? held.min { $0.value.leftAt < $1.value.leftAt }!.key
            }
            self.arrivedAt = max(self.arrivedAt, self.now)
            self.seats[socket.seat] = Seat(person: token, socket: socket, leftAt: 0)
            let others = self.seats.filter { $0.key != socket.seat && $0.value.socket != nil }.keys.sorted()
            self.note("person \(token) sits at \(socket.seat)")
            self.deliver(to: socket) {
                self.arrive(process, on: socket)
                self.handle(process, .joined(others))
            }
            for other in others {
                self.deliver(to: self.seats[other]!.socket!) {
                    self.handle($0, .personJoined(socket.seat))
                    self.welcome(socket.seat, $0)
                }
            }
        }
    }

    private func deliver(to socket: Socket, _ run: @escaping () -> Void) { deliver(to: socket) { _ in run() } }

    private func deliver(to socket: Socket, _ run: @escaping (Process) -> Void) {
        socket.downFree = max(socket.downFree, now + delay())
        queue.push(socket.downFree) { if socket.isOpenAtClient { run(socket.process) } }
    }

    private func serverForwards(_ signal: VoiceSignal, from socket: Socket, to number: Int) {
        guard socket.isOpenAtServer, let target = seats[number]?.socket else { return }
        if deaf.contains(Pair(socket.process.person, target.process.person)) { return }
        deliver(to: target) { self.handle($0, .signal(signal, from: socket.seat)) }
    }

    private func leave(_ socket: Socket) {
        socket.isOpenAtClient = false
        after(0.05) { self.serverLoses(socket) }
    }

    private func drop(_ socket: Socket) {
        socket.isOpenAtClient = false
        handle(socket.process, .roomLost)
        after(pick(0...8)) { self.serverLoses(socket) }
    }

    private func serverLoses(_ socket: Socket) {
        guard socket.isOpenAtServer else { return }
        socket.isOpenAtServer = false
        seats[socket.seat]?.socket = nil
        seats[socket.seat]?.leftAt = now
        note("seat \(socket.seat) is empty")
        for seat in seats.keys.sorted() {
            guard let other = seats[seat]?.socket else { continue }
            deliver(to: other) {
                self.handle($0, .personLeft(socket.seat))
            }
        }
    }

    // MARK: Network

    private func tell(_ end: End, _ transport: VoiceMesh.Transport) {
        if !end.isClosed { handle(end.process, .transport(end.connection, transport)) }
    }

    private func isHealthy(_ end: End) -> Bool {
        guard end.isConnected, !end.isBroken, let far = end.far.flatMap({ ends[$0] }) else { return false }
        return far.isConnected && !far.isBroken && !far.isClosed
    }

    private func path(_ a: End, _ b: End) -> Bool {
        let pair = Pair(a.process.person, b.process.person)
        guard !cut.contains(pair) else { return false }
        return !needsRelay.contains(pair) || relays(a) || relays(b)
    }

    private func relays(_ end: End) -> Bool {
        needsRelay.contains(Pair(end.process.person, end.far.flatMap { ends[$0] }!.process.person))
            && end.relay.map { start.addingTimeInterval(now) < $0.expires } ?? false
    }

    /// Connects two ends that hold each other's description, if there is a way.
    private func join(_ end: End) {
        guard let far = end.far.flatMap({ ends[$0] }), far.far == end.name, !end.isJoining,
              !end.isClosed, !far.isClosed, end.isDescribed, far.isDescribed,
              !end.lateCandidates || far.candidatesArrived, !far.lateCandidates || end.candidatesArrived else { return }
        guard path(end, far) else { return after(0.5) { self.join(end) } }
        end.isJoining = true
        far.isJoining = true
        let pair = Pair(end.process.person, far.process.person)
        let isRelayed = needsRelay.contains(pair)
        if isRelayed { relayed += 1 }
        for side in [end, far] {
            after(pick(0.05...1.5)) {
                guard !side.isClosed, !end.isBroken, !far.isBroken else { return }
                side.isConnected = true
                self.note("  \(side.name.prefix(4)) connected on \(side.connection)")
                self.tell(side, .connected(myRelay: self.relays(side)))
            }
        }
        if isRelayed, let expires = [end, far].compactMap({ $0.relay?.expires }).min() {
            // The relay ends with its credentials.
            let ending = expires.timeIntervalSince(start)
            let isRenewable = now > quietSince && ending > now + 62 && [end, far].allSatisfy { !refusedRelay.contains($0.process.person) && now > $0.process.relayRefusedAt + 60 }
            queue.push(ending) {
                if isRenewable, !end.isClosed, !far.isClosed, self.isHealthy(end), end.process.mesh.isHeard(end.connection) {
                    self.fail("the relay of \(end.name) ends and nothing has replaced it")
                }
                self.fade([end, far])
            }
        }
    }

    private func breakConnections(of pair: Pair) {
        guard let a = people[pair.a], let b = people[pair.b] else { return }
        for end in a.ends.values.sorted(by: { $0.connection < $1.connection }) {
            guard let far = end.far.flatMap({ ends[$0] }), far.process === b, end.isJoining else { continue }
            if chance(0.3) {
                // A hiccup: back before anybody gave up.
                for side in [end, far] {
                    tell(side, .disconnected)
                    after(pick(0.2...4)) { if side.isConnected, !side.isBroken { self.tell(side, .connected(myRelay: self.relays(side))) } }
                }
            } else { fade([end, far]) }
        }
    }

    private func fade(_ sides: [End]) {
        for side in sides {
            side.isBroken = true
            after(pick(0.2...3)) {
                self.tell(side, .disconnected)
                self.after(self.pick(1...12)) { self.tell(side, .failed) }
            }
        }
    }

    private func close(_ end: End) {
        end.isClosed = true
        end.process.ends[end.connection] = nil
        guard let far = end.far.flatMap({ ends[$0] }), far.far == end.name, !far.isClosed else { return }
        if chance(0.5) {
            far.isBroken = true
            after(pick(0.01...0.3)) { self.tell(far, .failed) }
        } else { fade([far]) }
    }

    // MARK: The end

    private func settle() {
        let end = now
        quietSince = now + 30
        var settled: Double?, fine = now
        // The longest pause between two tries, plus the tries themselves.
        while failure == nil, now < end + 240 || fine < now {
            advance(to: now + 1)
            guard let complaint = complaint() else {
                settled = settled ?? now
                fine = now
                continue
            }
            // Relays still change hands now and then. Without a new one the voice breaks when the old one ends, and the
            // way through the other person's relay takes several tries.
            let isRefused = people.values.contains { refusedRelay.contains($0.person) || now < $0.relayRefusedAt + 120 }
            if settled != nil, now > fine + (isRefused ? 90 : 45) { fail("again, without any trouble: " + complaint) }
            if settled == nil, now > end + 200 { fail(complaint) }
        }
        slowestRecovery = (settled ?? now) - end
        unreachablePairs = hopeless().count
    }

    private func hopeless() -> [(Process, Process)] {
        let processes = people.values.sorted { $0.person < $1.person }
        return processes.flatMap { a in processes.filter { a.person < $0.person && isHopeless(a, $0) }.map { (a, $0) } }
    }

    private func isHopeless(_ a: Process, _ b: Process) -> Bool {
        needsRelay.contains(Pair(a.person, b.person)) && refusedRelay.isSuperset(of: [a.person, b.person])
    }

    private func complaint() -> String? {
        for process in people.values.sorted(by: { $0.person < $1.person }) {
            let name = process.id.prefix(4)
            guard let socket = process.socket, socket.isOpenAtServer else { return "\(name) has no seat" }
            let others = people.values.filter { $0 !== process }
            guard Set(process.mesh.people.keys) == Set(others.compactMap { $0.socket?.seat }) else { return "\(name) sees seats \(process.mesh.people.keys.sorted())" }
            for other in others {
                guard let seat = other.socket?.seat, let state = process.mesh.people[seat] else { return "a seat is missing" }
                let ends = process.ends.values.filter { $0.far.flatMap { self.ends[$0] }?.process === other }
                if isHopeless(process, other) {
                    // A relay from before the refusal may still carry them.
                    if ends.contains(where: isHealthy) { continue }
                    if state != .unreachable { return "\(name) shows \(state) for \(other.id.prefix(4)), who cannot be reached" }
                    if ends.count > 1 { return "\(name) keeps \(ends.count) useless connections" }
                    continue
                }
                guard state == .connected, let active = process.mesh.active(at: seat), let end = process.ends[active] else {
                    return "\(name) shows \(state) for \(other.id.prefix(4))"
                }
                guard isHealthy(end), let far = end.far.flatMap({ self.ends[$0] }), far.process === other,
                      other.mesh.active(at: socket.seat) == far.connection else {
                    return "\(name) and \(other.id.prefix(4)) do not hear each other on \(end.name)"
                }
                if ends.count != 1 { return "\(name) has \(ends.count) connections to \(other.id.prefix(4))" }
            }
            let reachable = others.filter { !isHopeless(process, $0) }.count
            if process.ends.count > others.count || process.ends.count < reachable { return "\(name) has \(process.ends.count) connections for \(others.count) people" }
        }
        return nil
    }
}
