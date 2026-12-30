import Accelerate

/// Something short that was said, mono at 16 kHz.
public struct Utterance: Sendable {
    public var samples: [Float]
    /// Seconds until the voice stops. A little silence follows.
    public var speechEnd: Double
    /// Seconds since the voice began, at the time this was cut out.
    public var age: Double
}

/// Cuts a stream of sound at 16 kHz into short utterances. Whoever goes on for longer is not giving a command, and is
/// left out as a whole.
///
/// What is left of the film over loudspeakers is much quieter than somebody who talks to this Mac. So an utterance is only
/// what comes near its loudest moment, and voices far below that count as silence.
struct UtteranceCutter {
    static let rate = 16_000
    private static let frame = rate / 100
    // All counts are frames of 10 ms.
    /// Kept from before the first loud moment, for the consonant it begins with.
    private static let lead = 20
    private static let tail = 15
    /// "快进……三十秒" is one command.
    private static let gap = 50
    private static let longest = 600
    /// Decibels below the loudest moment that still belong to the same voice.
    private static let range: Float = 15
    /// How fast a loud moment is forgotten, in decibels per frame.
    private static let fade: Float = 0.05

    private var detector = SpeechDetector()
    /// Less than a frame.
    private var rest: [Float] = []
    private var sound: [Float] = []
    /// Of each frame in `sound`.
    private var levels: [Float] = []
    private var peak = -Float.infinity
    /// Frames up to the last loud one, nil before there is one.
    private var end: Int?
    private var isTooLong = false

    mutating func take(_ samples: [Float]) -> [Utterance] {
        rest += samples
        var found: [Utterance] = []
        let whole = rest.count / Self.frame * Self.frame
        for start in stride(from: 0, to: whole, by: Self.frame) {
            if let utterance = add(rest[start..<start + Self.frame]) { found.append(utterance) }
        }
        rest.removeFirst(whole)
        return found
    }

    private mutating func add(_ samples: ArraySlice<Float>) -> Utterance? {
        sound += samples
        let level = samples.withUnsafeBufferPointer { buffer in
            detector.process(buffer, rate: Double(Self.rate))
            var power: Float = 0
            vDSP_measqv(buffer.baseAddress!, 1, &power, vDSP_Length(buffer.count))
            return max(-100, 10 * log10f(power))
        }
        levels.append(level)
        peak = max(peak - Self.fade, level)
        if detector.isSpeaking, level > peak - Self.range { end = levels.count }

        guard let end else {
            // Longer than `lead`: the detector takes a moment to notice a voice.
            if levels.count > 2 * Self.gap { drop(levels.count - Self.gap) }
            return nil
        }
        if levels.count - end >= Self.gap {
            defer {
                drop(levels.count - Self.lead)
                self.end = nil
                isTooLong = false
            }
            guard !isTooLong else { return nil }
            let start = start(before: end), begin = max(0, start - Self.lead)
            return Utterance(samples: Array(sound[begin * Self.frame..<(end + Self.tail) * Self.frame]), speechEnd: Double(end - begin) / 100,
                             age: Double(levels.count - start) / 100)
        }
        if levels.count > Self.longest {
            // Something quieter may have come before.
            let begin = max(0, start(before: end) - Self.lead)
            if begin > 0 { drop(begin) } else {
                isTooLong = true
                drop(end - 1)
            }
        }
        return nil
    }

    /// Where the voice that ends at `end` begins.
    private func start(before end: Int) -> Int {
        let loudest = vDSP.maximum(levels[..<end])
        return levels[..<end].firstIndex { $0 > loudest - Self.range } ?? 0
    }

    private mutating func drop(_ frames: Int) {
        guard frames > 0 else { return }
        levels.removeFirst(frames)
        sound.removeFirst(frames * Self.frame)
        end = end.map { max(1, $0 - frames) }
    }
}
