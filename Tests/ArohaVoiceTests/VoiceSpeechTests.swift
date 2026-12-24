import Foundation
import Testing
@testable import ArohaVoice

private let rate = 48_000.0

/// SplitMix64, so that every run hears the same noise.
private struct Generator: RandomNumberGenerator {
    var state: UInt64 = 0x5EED
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A noise floor with sounds mixed on top. Levels are RMS in dBFS.
private struct Sound {
    var samples: [Float]
    var random = Generator()
    let rate: Double

    init(seconds: Double, floor: Double = -65, rate: Double = 48_000) {
        self.rate = rate
        samples = [Float](repeating: 0, count: Int(seconds * rate))
        noise(at: 0, for: seconds, level: floor)
    }

    private func range(_ start: Double, _ length: Double) -> Range<Int> {
        let first = Int((start * rate).rounded())
        return first ..< min(samples.count, first + Int((length * rate).rounded()))
    }

    mutating func noise(at start: Double, for length: Double, level: Double) {
        // Uniform noise in ±a has an RMS of a / √3.
        let peak = Float(pow(10, level / 20) * 3.0.squareRoot())
        for index in range(start, length) {
            samples[index] += Float.random(in: -peak ... peak, using: &random)
        }
    }

    /// A voiced tone whose loudness swings 14 dB four times a second, like syllables.
    mutating func speech(at start: Double, for length: Double, level: Double = -20) {
        let amplitude = pow(10, level / 20) * 2.0.squareRoot()
        for (step, index) in range(start, length).enumerated() {
            let time = Double(step) / rate
            let envelope = 0.6 + 0.4 * cos(2 * .pi * 4 * time)
            let tone = 0.8 * sin(2 * .pi * 150 * time) + 0.6 * sin(2 * .pi * 450 * time)
            samples[index] += Float(amplitude * envelope * tone)
        }
    }
}

private struct Flags {
    var speakingOn: [Double] = []
    var speakingOff: [Double] = []
    var sustainedOn: [Double] = []
    var sustainedOff: [Double] = []
}

/// Feeds `sound` in chunks and notes the time (end of chunk) of every change.
private func listen(_ sound: Sound, chunk: Int = 480, detector: inout SpeechDetector) -> Flags {
    var flags = Flags()
    sound.samples.withUnsafeBufferPointer { all in
        var offset = 0
        while offset < all.count {
            let end = min(all.count, offset + chunk)
            let speaking = detector.isSpeaking, sustained = detector.isSustained
            detector.process(UnsafeBufferPointer(rebasing: all[offset ..< end]), rate: sound.rate)
            let time = Double(end) / sound.rate
            if detector.isSpeaking != speaking {
                if speaking { flags.speakingOff.append(time) } else { flags.speakingOn.append(time) }
            }
            if detector.isSustained != sustained {
                if sustained { flags.sustainedOff.append(time) } else { flags.sustainedOn.append(time) }
            }
            offset = end
        }
    }
    return flags
}

private func listen(_ sound: Sound, chunk: Int = 480) -> Flags {
    var detector = SpeechDetector()
    return listen(sound, chunk: chunk, detector: &detector)
}

/// Each time lies in its expected moment, give or take the 10 ms frames.
private func expect(
    _ times: [Double], at expected: [Double], early: Double = 0.005, late: Double = 0.035,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(times.count == expected.count, "\(times) vs \(expected)", sourceLocation: sourceLocation)
    for (time, wanted) in zip(times, expected) {
        #expect(time >= wanted - early && time <= wanted + late, "\(time) vs \(wanted)", sourceLocation: sourceLocation)
    }
}

/// Speech from `start` to `end`: the four flag changes the design asks for. A flag can only change
/// between two chunks, which `late` has to cover.
private func expectBursts(
    _ flags: Flags, _ bursts: [(start: Double, end: Double)], late: Double = 0.035,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    expect(flags.speakingOn, at: bursts.map { $0.start + 0.1 }, late: late, sourceLocation: sourceLocation)
    expect(flags.sustainedOn, at: bursts.map { $0.start + 0.35 }, late: late, sourceLocation: sourceLocation)
    expect(flags.sustainedOff, at: bursts.map { $0.end + 0.1 }, late: late, sourceLocation: sourceLocation)
    expect(flags.speakingOff, at: bursts.map { $0.end + 0.3 }, late: late, sourceLocation: sourceLocation)
}

@Suite struct VoiceSpeechTests {
    @Test(arguments: [(-20.0, -65.0), (-36.0, -75.0), (-3.0, -60.0)])
    func burstsWithPauses(level: Double, floor: Double) {
        var sound = Sound(seconds: 12, floor: floor)
        let bursts = [(start: 1.0, end: 2.5), (start: 3.5, end: 7.5), (start: 9.0, end: 10.0)]
        for burst in bursts { sound.speech(at: burst.start, for: burst.end - burst.start, level: level) }
        expectBursts(listen(sound), bursts)
    }

    /// The floor must not creep up under someone who talks on and on.
    @Test func longSpeechStaysOn() {
        var sound = Sound(seconds: 32)
        sound.speech(at: 1, for: 30)
        expectBursts(listen(sound), [(1, 31)])
    }

    @Test(arguments: [0.0, 0.0031, 0.0077])
    func coughIsNotSpeechThatLasts(shift: Double) {
        var sound = Sound(seconds: 2)
        sound.noise(at: 1 + shift, for: 0.35, level: -15)
        #expect(listen(sound).sustainedOn.isEmpty)
    }

    @Test(arguments: [0.05, 0.11, 0.2], [0.0, 0.0031, 0.0077])
    func doubleCoughIsNotSpeechThatLasts(gap: Double, shift: Double) {
        var sound = Sound(seconds: 2)
        sound.noise(at: 1 + shift, for: 0.15, level: -15)
        sound.noise(at: 1.15 + gap + shift, for: 0.2, level: -15)
        #expect(listen(sound).sustainedOn.isEmpty)
    }

    @Test func clicksAndKeyPressesAreNothing() {
        var sound = Sound(seconds: 6)
        for step in 0 ..< 10 { sound.noise(at: 1 + 0.17 * Double(step), for: 0.003, level: -6) }
        for step in 0 ..< 8 { sound.noise(at: 3.5 + 0.25 * Double(step), for: 0.035, level: -20) }
        let flags = listen(sound)
        #expect(flags.speakingOn.isEmpty)
        #expect(flags.sustainedOn.isEmpty)
    }

    /// A fan that starts is heard as a voice only until it has proved to be steady.
    @Test(arguments: [3.0, 3.23, 3.49])
    func suddenFanNoiseIsLearnt(start: Double) {
        var sound = Sound(seconds: 20)
        sound.noise(at: start, for: 17, level: -30)
        sound.speech(at: 10, for: 2, level: -6)
        let flags = listen(sound)
        #expect(flags.sustainedOn.count == 2)
        #expect(flags.sustainedOff.count == 2)
        #expect(flags.sustainedOff[0] <= start + 1.15)
        #expect(flags.speakingOff[0] <= start + 1.35)
        expect([flags.sustainedOn[1]], at: [10.35])
        expect([flags.sustainedOff[1]], at: [12.1])
    }

    /// The room is already loud when the person starts to talk, and they never pause for long.
    @Test func loudRoomIsLearntInAShortPause() {
        var sound = Sound(seconds: 9, floor: -48)
        sound.speech(at: 0, for: 2, level: -12)
        sound.speech(at: 3.2, for: 2, level: -12)
        sound.speech(at: 6.4, for: 2, level: -12)
        let flags = listen(sound)
        // The noise between the bursts is below the floor at once.
        expect(flags.sustainedOff, at: [2.1, 5.3, 8.5])
        expect(flags.speakingOff, at: [2.3, 5.5, 8.7])
    }

    /// A raw headset microphone: speech at -45 dBFS RMS, its syllables dipping to -55.
    @Test func quietRawMicrophoneHoldsLikeLoudSpeech() {
        // `level` is that of a syllable's peak, 3.6 dB above the RMS of the whole.
        var sound = Sound(seconds: 8, floor: -65)
        sound.speech(at: 1, for: 5, level: -41.4)
        expectBursts(listen(sound), [(1, 6)])
    }

    @Test func microphoneNoiseIsNeverSpeech() {
        let flags = listen(Sound(seconds: 12, floor: -50))
        #expect(flags.speakingOn.isEmpty)
        #expect(flags.sustainedOn.isEmpty)
    }

    @Test func microphoneNoiseAfterAMuteIsNeverSpeech() {
        var sound = Sound(seconds: 17, floor: -200)
        sound.noise(at: 0, for: 4, level: -65)
        sound.noise(at: 9, for: 8, level: -50)
        let flags = listen(sound)
        #expect(flags.speakingOn.isEmpty)
        #expect(flags.sustainedOn.isEmpty)
    }

    /// The mute's digital silence must not leave the floor where quiet noise would count, and a
    /// quarter second of microphone noise is enough to learn it again.
    @Test func quietSpeechSoonAfterAMute() {
        var sound = Sound(seconds: 6, floor: -200)
        sound.noise(at: 1, for: 5, level: -65)
        sound.speech(at: 1.25, for: 3, level: -41.4)
        expectBursts(listen(sound), [(1.25, 4.25)])
    }

    /// With no noise ahead of it, a quiet voice is only heard well after its first real gap.
    @Test func quietSpeechTheMomentTheMuteEnds() {
        var sound = Sound(seconds: 5, floor: -200)
        sound.noise(at: 1, for: 4, level: -65)
        sound.speech(at: 1, for: 0.5, level: -41.4)
        sound.speech(at: 1.6, for: 2, level: -41.4)
        let flags = listen(sound)
        #expect((flags.sustainedOn.first ?? .infinity) <= 2)
        expect([flags.sustainedOff.last ?? 0], at: [3.7])
    }

    @Test func quietSpeakerAfterTheFanStops() {
        var sound = Sound(seconds: 14, floor: -70)
        sound.noise(at: 1, for: 6, level: -30)
        sound.speech(at: 9, for: 2, level: -36)
        let flags = listen(sound)
        expect([flags.sustainedOn.last ?? 0], at: [9.35])
        expect([flags.sustainedOff.last ?? 0], at: [11.1])
    }

    @Test func soundBelowMinus60IsNeverSpeech() {
        var sound = Sound(seconds: 4, floor: -85)
        sound.speech(at: 1, for: 2, level: -66)
        #expect(listen(sound).speakingOn.isEmpty)
    }

    @Test(arguments: [(48_000.0, 128), (48_000.0, 1024), (44_100.0, 441), (16_000.0, 160)])
    func anyChunkSizeAndRate(rate: Double, chunk: Int) {
        var sound = Sound(seconds: 4, rate: rate)
        sound.speech(at: 1, for: 2)
        expectBursts(listen(sound, chunk: chunk), [(1, 3)], late: 0.035 + Double(chunk) / rate)
    }

    @Test func resetForgets() {
        var speech = Sound(seconds: 1.25)
        speech.speech(at: 0.25, for: 1)
        var detector = SpeechDetector()
        _ = listen(speech, detector: &detector)
        #expect(detector.isSpeaking && detector.isSustained)
        detector.reset()
        #expect(!detector.isSpeaking && !detector.isSustained)
        expect(listen(speech, detector: &detector).sustainedOn, at: [0.6])
    }
}
