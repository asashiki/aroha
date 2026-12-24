import Foundation
import Testing
@testable import ArohaVoice

private func expect(_ ducker: Ducker, _ time: Double, _ gain: Double, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(abs(ducker.gain(at: time) - gain) < 1e-9, "at \(time): \(ducker.gain(at: time))", sourceLocation: sourceLocation)
}

/// A ducker that has been fully down since second 1.
private func talking(_ strength: VoiceDucking = .light) -> Ducker {
    var ducker = Ducker(strength: strength)
    ducker.update(sustained: true, speaking: true, at: 1)
    return ducker
}

/// Plays 48 kHz samples through a detector into a light ducker, 10 ms at a time.
private func duck(_ samples: [Float]) -> (ducker: Ducker, gains: [Double]) {
    var detector = SpeechDetector()
    var ducker = Ducker()
    var gains: [Double] = []
    samples.withUnsafeBufferPointer { all in
        for offset in stride(from: 0, to: all.count, by: 480) {
            detector.process(UnsafeBufferPointer(rebasing: all[offset ..< offset + 480]), rate: 48_000)
            let time = Double(offset + 480) / 48_000
            ducker.update(sustained: detector.isSustained, speaking: detector.isSpeaking, at: time)
            gains.append(ducker.gain(at: time))
        }
    }
    return (ducker, gains)
}

@Suite struct VoiceDuckingTests {
    @Test(arguments: [(VoiceDucking.light, -6.0), (.strong, -12.0)])
    func downAndBackUp(strength: VoiceDucking, depth: Double) {
        var ducker = talking(strength)
        expect(ducker, 1, 0)
        expect(ducker, 1.06, depth / 2)
        expect(ducker, 1.12, depth)
        #expect(!ducker.isSettled(at: 1.1))
        #expect(ducker.isSettled(at: 1.2))

        ducker.update(sustained: false, speaking: false, at: 3)
        expect(ducker, 3.1, depth)
        #expect(!ducker.isSettled(at: 3.05))
        expect(ducker, 3.25, depth * 0.75)
        expect(ducker, 3.4, depth / 2)
        #expect(!ducker.isSettled(at: 3.6))
        expect(ducker, 3.7, 0)
        #expect(ducker.isSettled(at: 3.71))
    }

    @Test func offNeverDucks() {
        var ducker = talking(.off)
        expect(ducker, 1.5, 0)
        #expect(ducker.isSettled(at: 1))
        ducker.update(sustained: false, speaking: false, at: 2)
        expect(ducker, 2.7, 0)
        #expect(ducker.isSettled(at: 2))
    }

    @Test func shortWordsDoNotStartDucking() {
        var ducker = Ducker(strength: .strong)
        ducker.update(sustained: false, speaking: true, at: 1)
        expect(ducker, 2, 0)
        #expect(ducker.isSettled(at: 1))
    }

    /// `isSustained` drops between words; the film stays down while `isSpeaking` holds.
    @Test func speakingAloneHoldsADuckedFilm() {
        var ducker = talking()
        ducker.update(sustained: false, speaking: true, at: 2)
        expect(ducker, 5, -6)
        ducker.update(sustained: false, speaking: false, at: 5)
        expect(ducker, 5.1, -6)
        ducker.update(sustained: false, speaking: true, at: 5.05)
        expect(ducker, 6.5, -6)
    }

    @Test func speechThatResumesDuringTheReleasePressesDownAgain() {
        var ducker = talking()
        ducker.update(sustained: false, speaking: false, at: 2)
        ducker.update(sustained: false, speaking: true, at: 2.4)
        expect(ducker, 2.4, -3)
        expect(ducker, 2.46, -4.5)
        expect(ducker, 2.52, -6)
        expect(ducker, 4, -6)
    }

    @Test func strongerAndWeakerDuringSpeech() {
        var ducker = talking()
        ducker.strength = .strong
        expect(ducker, 2, -6)
        #expect(!ducker.isSettled(at: 2))
        ducker.update(sustained: true, speaking: true, at: 2)
        expect(ducker, 2.06, -9)
        expect(ducker, 2.12, -12)

        ducker.strength = .light
        ducker.update(sustained: true, speaking: true, at: 3)
        expect(ducker, 3.3, -9)
        expect(ducker, 3.6, -6)
    }

    @Test func offAndOnAgainDuringSpeech() {
        var ducker = talking()
        ducker.strength = .off
        ducker.update(sustained: true, speaking: true, at: 2)
        expect(ducker, 2.3, -3)
        expect(ducker, 2.6, 0)
        ducker.update(sustained: false, speaking: true, at: 3)
        ducker.strength = .light
        #expect(!ducker.isSettled(at: 4))
        ducker.update(sustained: false, speaking: true, at: 4)
        expect(ducker, 4.12, -6)
    }

    @Test func strengthChangesWhileTheFilmIsStillHeldDown() {
        var ducker = talking()
        ducker.update(sustained: false, speaking: false, at: 2)
        ducker.strength = .strong
        ducker.update(sustained: false, speaking: false, at: 2)
        expect(ducker, 2.06, -9)
        expect(ducker, 2.1, -11)
        expect(ducker, 2.4, -5.5)
        expect(ducker, 2.7, 0)
    }

    @Test func strengthChangeDuringTheReleaseDoesNotStopIt() {
        var ducker = talking()
        ducker.update(sustained: false, speaking: false, at: 2)
        ducker.strength = .strong
        ducker.update(sustained: false, speaking: false, at: 2.4)
        expect(ducker, 2.4, -3)
        expect(ducker, 2.7, 0)
    }

    /// Detector and ducker together: the film comes back 0.4 s after the last voiced sample.
    @Test func releaseCountsFromTheLastSound() {
        var samples = [Float](repeating: 0, count: 5 * 48_000)
        for index in 48_000 ..< 3 * 48_000 {
            // Loudness swings like syllables (a flat tone would be learnt as a hum) and ends loud.
            let time = Double(index) / 48_000
            samples[index] = Float(0.2 * (0.6 + 0.4 * cos(2 * .pi * 4 * time)) * sin(2 * .pi * 150 * time))
        }
        let ducker = duck(samples).ducker
        expect(ducker, 2.9, -6)
        expect(ducker, 3.4, -6)
        #expect(ducker.gain(at: 3.43) > -6)
        #expect(ducker.gain(at: 3.99) < 0)
        expect(ducker, 4.03, 0)
    }

    @Test func coughLeavesTheFilmAlone() {
        var samples = [Float](repeating: 0, count: 3 * 48_000)
        for index in 48_000 ..< 48_000 + 16_800 { samples[index] = index % 2 == 0 ? 0.2 : -0.2 }
        #expect(duck(samples).gains.allSatisfy { $0 == 0 })
    }
}
