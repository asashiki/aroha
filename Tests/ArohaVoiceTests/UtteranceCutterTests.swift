import Testing
@testable import ArohaVoice

@Suite struct UtteranceCutterTests {
    /// A faint noise with bursts of a changing tone in it, which count as a voice. Times in seconds.
    private func sound(_ length: Double, voices: [ClosedRange<Double>]) -> [Float] {
        var noise = SystemRandomNumberGenerator()
        return (0..<Int(length * 16_000)).map { index in
            let time = Double(index) / 16_000
            let hiss = Float.random(in: -0.001...0.001, using: &noise)
            guard voices.contains(where: { $0.contains(time) }) else { return hiss }
            // Loud and soft in turn, as syllables are.
            return hiss + (index / 1600 % 2 == 0 ? 0.3 : 0.05) * (index / 40 % 2 == 0 ? 1 : -1)
        }
    }

    private func cut(_ samples: [Float], by size: Int = 1600) -> [Utterance] {
        var cutter = UtteranceCutter()
        return stride(from: 0, to: samples.count, by: size).flatMap { cutter.take(Array(samples[$0..<min($0 + size, samples.count)])) }
    }

    @Test(arguments: [160, 1600, 1764]) func eachCommandComesAlone(size: Int) {
        let found = cut(sound(8, voices: [2...2.6, 4.5...5.5]), by: size)
        #expect(found.count == 2)
        for (utterance, length) in zip(found, [0.6, 1.0]) {
            #expect(abs(utterance.speechEnd - length - 0.2) < 0.25, "\(utterance.speechEnd)")
            #expect(Double(utterance.samples.count) / 16_000 < length + 0.9)
            #expect(abs(utterance.age - length - 0.5) < 0.2, "\(utterance.age)")
        }
    }

    @Test func aShortPauseDoesNotSplit() { #expect(cut(sound(6, voices: [2...2.5, 2.8...3.4])).count == 1) }

    @Test func longTalkIsLeftOutAndTheNextCounts() {
        let found = cut(sound(16, voices: [2...10, 12...12.6]))
        #expect(found.count == 1 && found[0].speechEnd < 1.5)
    }

    @Test func silenceIsNothing() { #expect(cut(sound(5, voices: [])).isEmpty) }

    /// What is left of a film in which somebody talks all the time.
    @Test func aCommandStandsOutFromTheFilm() {
        let command = sound(12, voices: [6...6.8]), film = sound(12, voices: [0...12])
        let found = cut(zip(command, film).map { $0 + $1 * 0.06 })
        #expect(found.contains { abs($0.speechEnd - 1.0) < 0.3 }, "\(found.map(\.speechEnd))")
    }
}
