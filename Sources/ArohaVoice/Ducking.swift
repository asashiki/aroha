/// How far the film is turned down while other people talk.
public enum VoiceDucking: String, Sendable, CaseIterable {
    case off, light, strong

    var decibels: Double {
        switch self {
        case .off: 0
        case .light: 6
        case .strong: 12
        }
    }
}

/// Seconds in, decibels out.
///
/// The flags are those of the other people only: my own voice never ducks.
struct Ducker: Sendable {
    /// A change takes effect at the next `update`, as a ramp too.
    var strength: VoiceDucking

    private static let attack = 0.12
    // The film comes back 0.4 s after the last voiced sound, and `speaking` has already waited part of that.
    private static let hold = 0.4 - SpeechDetector.speakingHangSeconds
    private static let release = 0.6

    /// A straight line in dB, flat before and after.
    private struct Ramp {
        var from = 0.0
        var to = 0.0
        var start = 0.0
        var duration = 0.0

        var end: Double { start + duration }

        func value(at now: Double) -> Double {
            if now >= end { return to }
            if now <= start { return from }
            return from + (to - from) * (now - start) / duration
        }
    }

    private var ramp = Ramp()
    private var talking = false
    /// When the film starts to come back up; set between the end of speech and that moment.
    private var releaseAt: Double?

    init(strength: VoiceDucking = .light) {
        self.strength = strength
    }

    mutating func update(sustained: Bool, speaking: Bool, at now: Double) {
        if let releaseAt, now >= releaseAt {
            ramp = Ramp(from: ramp.value(at: releaseAt), to: 0, start: releaseAt, duration: Self.release)
            self.releaseAt = nil
        }
        // Short words keep a running conversation going, but cannot start ducking.
        let talks = sustained || (speaking && (talking || ramp.value(at: now) < 0))
        if talks {
            releaseAt = nil
        } else if talking {
            releaseAt = now + Self.hold
        }
        talking = talks

        let target = talking || releaseAt != nil ? -strength.decibels : 0
        guard target != ramp.to else { return }
        let current = ramp.value(at: now)
        ramp = Ramp(from: current, to: target, start: now, duration: target < current ? Self.attack : Self.release)
    }

    /// 0 ... -12
    func gain(at now: Double) -> Double {
        guard let releaseAt, now > releaseAt else { return ramp.value(at: now) }
        return Ramp(from: ramp.value(at: releaseAt), to: 0, start: releaseAt, duration: Self.release).value(at: now)
    }

    /// True when the gain will not move again without new flags or a new strength.
    func isSettled(at now: Double) -> Bool {
        if let releaseAt {
            if now >= releaseAt {
                return now >= releaseAt + Self.release || ramp.value(at: releaseAt) == 0
            }
            // Still holding: a ducked film is going to come back up.
            return strength == .off && ramp.to == 0 && now >= ramp.end
        }
        if talking && ramp.to != -strength.decibels { return false }
        return now >= ramp.end
    }
}
