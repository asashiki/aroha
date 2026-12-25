// `voice-check self-test`: the sound comparison on synthetic sound, no module and no processes.
import Foundation

/// Repeatable noise.
private struct Noise {
    var state: UInt64
    mutating func next() -> Float {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Float(state >> 40) / Float(1 << 23) - 1
    }
}

/// Speech-like: syllables of random pitch, length and pauses, then silence.
private func babble(seed: UInt64) -> [Float] {
    var noise = Noise(state: seed)
    var out: [Float] = []
    while out.count < Int(3 * sampleRate) {
        let length = Int((0.08 + 0.1 * Double(abs(noise.next()))) * sampleRate)
        let pitch = 110 + 80 * abs(noise.next())
        let formant = 500 + 2500 * abs(noise.next())
        let hiss: Float = noise.next() > 0.6 ? 0.08 : 0
        for index in 0 ..< length {
            let time = Float(index) / Float(sampleRate)
            let envelope = sin(Float.pi * Float(index) / Float(length))
            var value: Float = hiss * noise.next()
            for harmonic in 1 ... 20 {
                let frequency = pitch * Float(harmonic)
                value += sin(2 * Float.pi * frequency * time) * 0.03 / (1 + abs(frequency - formant) / 200)
            }
            out.append(value * envelope * 3)
        }
        out.append(contentsOf: repeatElement(0, count: Int(0.09 * Double(abs(noise.next())) * sampleRate)))
    }
    out.append(contentsOf: repeatElement(0, count: Int(0.6 * sampleRate)))
    return out
}

/// Roughly what a voice codec does: narrower band, phase shift, another gain, a noise floor.
private func codec(_ input: [Float]) -> [Float] {
    var noise = Noise(state: 99)
    var low: Float = 0, slow: Float = 0
    return input.map { sample in
        low += 0.45 * (sample - low)
        slow += 0.012 * (low - slow)
        return (low - slow) * 0.55 + noise.next() * 0.0004
    }
}

/// 10 ms chunks of `loop` played for `seconds`, stamped from `start`, with a little timing jitter.
private func chunks(_ loop: [Float], start: Double, seconds: Double) -> [Chunk] {
    var noise = Noise(state: 7)
    return (0 ..< Int(seconds * 100)).map { block in
        let samples = (block * 480 ..< (block + 1) * 480).map { loop[$0 % loop.count] }
        return Chunk(time: start + Double(block) * 0.01 + Double(noise.next()) * 0.002, seat: 1, rate: sampleRate, samples: samples)
    }
}

func selfTest() -> Bool {
    var verdict = Verdict(name: "self-test")
    let loops = ["A": babble(seed: 1), "B": babble(seed: 2), "C": babble(seed: 3), "D": babble(seed: 4)]
    let sentences = loops.mapValues { Sentence(loop: $0) }
    let start = 1000.0, delay = 0.185
    let sent = Timeline(chunks(loops["A"]!, start: start, seconds: 8))

    func identity(_ received: Timeline, as speaker: String) -> Identity {
        Identity(received, Features(received), from: start + 1, to: start + 7, speaker: speaker, sentences: sentences)
    }
    func numbers(_ identity: Identity) -> String {
        String(format: "match %.2f, best other %.2f", identity.own, identity.other)
    }

    let delayed = chunks(loops["A"]!, start: start, seconds: 8).map { chunk in
        Chunk(time: chunk.time + delay, seat: 1, rate: sampleRate, samples: chunk.samples)
    }
    let filtered = codec(delayed.flatMap(\.samples))
    let coded = Timeline(delayed.enumerated().map { index, chunk in
        Chunk(time: chunk.time, seat: 1, rate: sampleRate, samples: Array(filtered[index * 480 ..< (index + 1) * 480]))
    })

    let right = identity(coded, as: "A")
    verdict.require(right.passes, "right sentence after codec and delay", numbers(right))
    for wrong in ["B", "C", "D"] {
        let result = identity(coded, as: wrong)
        verdict.require(!result.passes && result.own < 0.55, "taken for \(wrong)", numbers(result))
    }
    let silence = identity(Timeline(start: start, samples: [Float](repeating: 0, count: Int(8 * sampleRate))), as: "A")
    verdict.require(!silence.passes && silence.own == 0, "digital silence", numbers(silence))
    var noise = Noise(state: 5)
    let hum = identity(Timeline(start: start, samples: (0 ..< Int(8 * sampleRate)).map { _ in noise.next() * 0.05 }), as: "A")
    verdict.require(!hum.passes, "noise", numbers(hum))

    let measured = Delay(sentFeatures: Features(sent), received: coded, features: Features(coded),
                         from: start + 0.5, to: start + 7.5)
    verdict.require(measured.map { abs($0.median - delay) <= 0.015 && abs($0.worst - delay) <= 0.03 } ?? false,
                    "delay of 185 ms", measured.map { "median \($0.median) worst \($0.worst) over \($0.windows)" } ?? "none")

    let whole = breaks(received: coded, sent: sent, delay: delay, from: start + 0.5, to: start + 7.5).longest
    verdict.require(whole <= 0.05, "unbroken sound", "longest break \(whole)")
    let coding = delayed.enumerated().map { index, chunk in
        Chunk(time: chunk.time, seat: 1, rate: sampleRate, samples: Array(filtered[index * 480 ..< (index + 1) * 480]))
    }
    for muted in [true, false] {
        // 0.6 s lost: once as silence, once as nothing arriving.
        let lost = coding.indices.filter { coding[$0].time >= start + 2 && coding[$0].time < start + 2.6 }
        var broken = coding
        if muted {
            for index in lost { broken[index].samples = [Float](repeating: 0, count: 480) }
        } else {
            broken.removeSubrange(lost.first! ... lost.last!)
        }
        let gap = breaks(received: Timeline(broken), sent: sent, delay: delay, from: start + 0.5, to: start + 7.5).longest
        verdict.require(gap > 0.2 && gap < 0.75, muted ? "0.6 s of silence" : "0.6 s of nothing", "longest break \(gap)")
    }

    // A busy Mac: the audio thread stands still for 150 ms, at the start or in the middle, then catches up at once.
    for (from, name) in [(0.0, "at the start"), (3.0, "in the middle")] {
        let resumed = start + delay + from + 0.15
        let late = Timeline(coding.map { chunk in
            var chunk = chunk
            if chunk.time >= start + delay + from - 0.005 && chunk.time < resumed { chunk.time = resumed }
            return chunk
        })
        let result = identity(late, as: "A")
        let lag = Delay(sentFeatures: Features(sent), received: late, features: Features(late),
                        from: start + 0.5, to: start + 7.5)
        verdict.require(late.gaps.isEmpty && result.passes && lag.map { abs($0.worst - delay) <= 0.03 } == true,
                        "150 ms late and caught up \(name)",
                        "\(late.gaps.count) gaps, \(numbers(result)), delay worst \(lag?.worst ?? -1)")
    }

    let file = FileManager.default.temporaryDirectory.appendingPathComponent("voice-check-\(getpid()).bin")
    defer { try? FileManager.default.removeItem(at: file) }
    let written = [Chunk(time: 1.5, seat: 3, rate: 44100, samples: [0.25, -1]), Chunk(time: 2, seat: 0, rate: 0, samples: [-6])]
    let back = (try? ChunkFile.write(written, to: file)).flatMap { try? ChunkFile.read(file) } ?? []
    verdict.require(back.count == 2 && back[0].seat == 3 && back[0].rate == 44100 && back[0].samples == [0.25, -1]
                        && back[1].time == 2 && back[1].samples == [-6], "recording file", "\(back.count) chunks read back")

    for line in verdict.lines { print(line) }
    return verdict.failures.isEmpty
}
