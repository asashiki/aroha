import Foundation

/// Estimates the server's clock from question and answer pairs. All times in milliseconds.
struct WatchClock: Sendable {
    private struct Sample { let roundTrip: Double; let offset: Double }

    private var samples: [Sample] = []
    private var asked: [Int: Double] = [:]
    private var count = 0

    /// Server time minus local time, from the quickest of the last ten answers.
    var offset: Double? { samples.min { $0.roundTrip < $1.roundTrip }?.offset }

    /// The number to send. A counter, because the local clock would tell the server how long this Mac has been running.
    mutating func ask(at local: Double) -> Int {
        count += 1
        asked[count] = local
        return count
    }

    mutating func answer(_ number: Int, now: Double, at local: Double) {
        guard let sent = asked.removeValue(forKey: number) else { return }
        add(sent: sent, now: now, received: local)
    }

    mutating func add(sent: Double, now: Double, received: Double) {
        samples.append(Sample(roundTrip: received - sent, offset: now - (sent + received) / 2))
        if samples.count > 10 { samples.removeFirst() }
    }

    private static let origin = (continuous: ContinuousClock.now, awake: SuspendingClock.now)

    /// Monotonic, unaffected by changes of the system time, and it goes on during sleep.
    static func local() -> Double {
        origin.continuous.duration(to: .now) / .milliseconds(1)
    }

    /// How long this Mac has been asleep in all since the first use of either clock.
    static func slept() -> Double {
        (origin.continuous.duration(to: .now) - origin.awake.duration(to: .now)) / .milliseconds(1)
    }
}
