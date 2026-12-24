import Foundation

/// The one rule for "watched", met in either of two ways:
/// - the last tenth is reached and then really played for a few seconds. Jumping there, pausing or buffering there
///   does not count;
/// - playback runs into the credits and they are skipped, wherever they start. Dragging into them does not count.
public struct WatchGate: Sendable {
    public static let fraction = 0.9
    private static let dwell = 5.0
    /// Media seconds. A shorter hole between two stretches is a pause, a stall or a nudge, not a jump.
    private static let gap = 2.0
    /// Positions arrive in batches, so the last one before a pause can fall just short of the credits.
    private static let slack = 0.5

    public private(set) var passed = false
    private var seconds = 0.0
    /// What was really played, joined, in no particular order.
    private var stretches: [ClosedRange<Double>] = []

    public init() {}

    /// Feed consecutive samples of normal playback only. `wall` is the real time between them.
    /// True exactly once, when the rule is first met.
    public mutating func played(from: Double, to: Double, wall: Double, duration: Double) -> Bool {
        guard !passed, wall > 0, from >= 0, to > from else { return false }
        remember(from, to)
        guard duration.isFinite, duration > 0 else { return false }
        let line = duration * Self.fraction
        guard to > line else { return false }
        seconds += wall * (to - max(from, line)) / (to - from)
        // A short clip has less than ten seconds left after the line: half of them are enough.
        let left = (duration - line) * wall / (to - from)
        guard seconds >= min(Self.dwell, left / 2) - 1e-6 else { return false }
        passed = true
        return true
    }

    /// The viewer leaves the credits that begin at `start` by skipping them. True exactly once, when that meets the rule:
    /// the seconds leading up to them were played, not jumped over.
    public mutating func skippedCredits(start: Double, duration: Double) -> Bool {
        // Credits in the first half end one episode of a file that holds several.
        guard !passed, duration.isFinite, duration > 0, start >= duration / 2,
              stretches.contains(where: {
                  $0.lowerBound <= max(0, start - Self.dwell) && $0.upperBound > start - Self.slack
              }) else { return false }
        passed = true
        return true
    }

    private mutating func remember(_ from: Double, _ to: Double) {
        var low = from < Self.gap ? 0 : from
        var high = to
        // Stored stretches are never within a gap of each other, so one pass joins everything.
        stretches.removeAll { known in
            guard low - known.upperBound < Self.gap, known.lowerBound - high < Self.gap else { return false }
            low = min(low, known.lowerBound)
            high = max(high, known.upperBound)
            return true
        }
        stretches.append(low...high)
    }

    /// What a server may be told before the rule is met. Servers mark an item played by themselves at 90 %, also after
    /// a mere drag, so the position stays just below that line until then.
    public static func reportable(_ position: Double, duration: Double, passed: Bool) -> Double {
        guard !passed, duration.isFinite, duration > 0 else { return position }
        return min(position, duration * (fraction - 0.005))
    }
}
