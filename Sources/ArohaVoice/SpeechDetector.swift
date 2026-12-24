import Accelerate

/// 10 ms-ish chunks of mono Float samples in, two flags out. Time is counted in samples, no clock.
///
/// Runs on the real-time audio thread: fixed-size state only, nothing allocates.
struct SpeechDetector: Sendable {
    /// Voiced for 0.1 s in the last 0.2 s; false 0.3 s after the last voiced chunk.
    private(set) var isSpeaking = false
    /// Voiced for 0.35 s in the last 0.6 s; false once 0.1 s passed without a voiced chunk.
    private(set) var isSustained = false

    // All counts are 10 ms frames.
    private static let speakingFrames = 10
    private static let speakingWindow = 20
    private static let speakingHang = 30
    /// How long `isSpeaking` outlasts the last voiced chunk, in seconds.
    static let speakingHangSeconds = Double(speakingHang) / 100
    // 0.35 s plus the frames that two bursts of a cough can spill into, so that 0.35 s of cough never counts.
    private static let sustainedFrames = 38
    private static let sustainedWindow = 60
    private static let sustainedHang = 10
    private static let steadyFrames = 100

    private static let minimumLevel: Float = -60
    private static let margin: Float = 9
    private static let silence: Float = -100
    // No microphone is this quiet: the sender is muted, which says nothing about its noise.
    private static let deadLevel: Float = -90
    // High, so that noise is below the floor when it is first heard and is never taken for a voice.
    private static let startFloor: Float = -40
    private static let fall: Float = 0.2
    private static let rise: Float = 0.01
    // Speech does not stay within this for 1 s; a fan or a hum does.
    private static let steadyRange: Float = 8

    private var energy: Float = 0
    private var filled = 0
    private var frameLength = 0
    /// One bit per frame, newest in bit 0.
    private var history: UInt64 = 0
    private var floor = SpeechDetector.startFloor
    // The latest run of frames whose levels stayed within `steadyRange` of each other.
    private var runLow = Float.infinity
    private var runHigh = -Float.infinity
    private var runLength = 0

    mutating func process(_ samples: UnsafeBufferPointer<Float>, rate: Double) {
        let length = Int((rate * 0.01).rounded())
        guard length > 0, let base = samples.baseAddress else { return }
        if length != frameLength {
            frameLength = length
            energy = 0
            filled = 0
        }
        var offset = 0
        while offset < samples.count {
            let count = min(length - filled, samples.count - offset)
            var sum: Float = 0
            vDSP_svesq(base + offset, 1, &sum, vDSP_Length(count))
            energy += sum
            filled += count
            offset += count
            if filled == length {
                // `max` also turns the -infinity of digital silence into a number.
                frame(level: max(Self.silence, 10 * log10f(energy / Float(length))))
                energy = 0
                filled = 0
            }
        }
    }

    mutating func reset() {
        self = SpeechDetector()
    }

    private mutating func frame(level: Float) {
        let voiced = level > max(Self.minimumLevel, floor + Self.margin)
        if level <= Self.deadLevel {
            floor = Self.startFloor
        } else if level < floor {
            floor += (level - floor) * Self.fall
        } else if !voiced && !isSpeaking {
            floor += (level - floor) * Self.rise
        }
        followSteadyNoise(level)

        history = history << 1 | (voiced ? 1 : 0)
        let gap = history.trailingZeroBitCount
        if voicedFrames(in: Self.speakingWindow) >= Self.speakingFrames {
            isSpeaking = true
        }
        if gap >= Self.speakingHang {
            isSpeaking = false
        }
        if voicedFrames(in: Self.sustainedWindow) >= Self.sustainedFrames {
            isSustained = true
        }
        if gap >= Self.sustainedHang {
            isSustained = false
        }
    }

    private func voicedFrames(in window: Int) -> Int {
        (history & (1 << window - 1)).nonzeroBitCount
    }

    /// A noise that starts suddenly is never a "quiet chunk", so the floor also jumps up
    /// to a level that has hardly moved for 1 s.
    private mutating func followSteadyNoise(_ level: Float) {
        runLow = min(runLow, level)
        runHigh = max(runHigh, level)
        runLength += 1
        if runHigh - runLow >= Self.steadyRange {
            runLow = level
            runHigh = level
            runLength = 1
        } else if runLength >= Self.steadyFrames {
            floor = max(floor, runLow)
        }
    }
}
