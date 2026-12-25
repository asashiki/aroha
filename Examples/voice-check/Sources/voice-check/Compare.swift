// Sound comparison. A codec keeps neither samples nor phase, so what is compared is how the energy in a few speech
// bands moves over time: log energy per band every 5 ms, correlated (gain does not matter).
import Foundation

let sampleRate = 48000.0

func decibels(_ samples: some Collection<Float>) -> Double {
    guard !samples.isEmpty else { return -200 }
    let power = samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)
    return 10 * log10(max(power, 1e-20))
}

/// Recorded chunks laid out on the host clock at 48 kHz.
struct Timeline: Sendable {
    static let block = 480                       // 10 ms
    var start = 0.0
    var samples: [Float] = []
    var covered: [Bool] = []                     // per 10 ms: did anything arrive
    var gaps: [(time: Double, seconds: Double)] = []

    init(start: Double, samples: [Float]) {
        self.start = start
        self.samples = samples
        covered = Array(repeating: true, count: samples.count / Self.block)
    }

    /// The test module's audio thread is late when the Mac is busy and then makes up for it in a burst: that is not
    /// missing sound. A gap is real only when nothing in the following half second gets back on schedule (by 50 ms).
    init(_ chunks: [Chunk]) {
        let ordered = chunks.sorted { $0.time < $1.time }
        guard !ordered.isEmpty else { return }
        let lengths = ordered.map { Int(Double($0.samples.count) * sampleRate / $0.rate) }
        /// The earliest start of the line that the half second from chunk `index` allows, with `position` samples
        /// before that chunk. Callbacks are only ever late, so the earliest is the true one.
        func implied(from index: Int, position: Int) -> Double {
            var position = position
            var earliest = Double.infinity
            var next = index
            while next < ordered.count, ordered[next].time < ordered[index].time + 0.5 {
                earliest = min(earliest, ordered[next].time - Double(position) / sampleRate)
                position += lengths[next]
                next += 1
            }
            return earliest
        }
        start = implied(from: 0, position: 0)
        var filled: [(Int, Int)] = []
        for (index, chunk) in ordered.enumerated() {
            let late = implied(from: index, position: samples.count) - start
            if late > 0.05 {
                gaps.append((start + Double(samples.count) / sampleRate, late))
                samples.append(contentsOf: repeatElement(0, count: Int(late * sampleRate)))
            }
            let from = samples.count
            if chunk.rate == sampleRate {
                samples.append(contentsOf: chunk.samples)
            } else {
                for sample in 0 ..< lengths[index] {
                    samples.append(chunk.samples[min(chunk.samples.count - 1, Int(Double(sample) * chunk.rate / sampleRate))])
                }
            }
            filled.append((from, samples.count))
        }
        covered = Array(repeating: false, count: samples.count / Self.block)
        for (from, to) in filled {
            var block = (from + Self.block / 2) / Self.block
            while block * Self.block + Self.block / 2 < to, block < covered.count {
                covered[block] = true
                block += 1
            }
        }
    }

    var end: Double { start + Double(samples.count) / sampleRate }

    /// Level of the 10 ms at `time`; nil when nothing arrived then.
    func level(at time: Double) -> Double? {
        let block = Int(((time - start) * sampleRate / Double(Self.block)).rounded(.down))
        guard block >= 0, block < covered.count, covered[block] else { return nil }
        return decibels(samples[block * Self.block ..< (block + 1) * Self.block])
    }

    func slice(_ from: Double, _ to: Double) -> ArraySlice<Float> {
        let low = max(0, min(samples.count, Int((from - start) * sampleRate)))
        let high = max(low, min(samples.count, Int((to - start) * sampleRate)))
        return samples[low ..< high]
    }
}

/// Band energies on a 5 ms grid of the host clock.
struct Features: Sendable {
    static let hop = 0.005
    static let bands = 6
    var first: Int                               // frame index of values[0]
    var values: [Float]                          // frames × bands

    var count: Int { values.count / Self.bands }
    var end: Int { first + count }

    static func frame(_ time: Double) -> Int { Int((time / hop).rounded()) }

    init(_ timeline: Timeline) {
        let step = Int(Self.hop * sampleRate)
        first = Self.frame(timeline.start)
        let frames = timeline.samples.count / step
        values = [Float](repeating: 0, count: frames * Self.bands)
        for (band, centre) in [300.0, 500, 850, 1400, 2300, 3600].enumerated() {
            // RBJ band-pass, Q 1.5.
            let omega = 2 * Double.pi * centre / sampleRate
            let alpha = sin(omega) / 3
            let b0 = Float(alpha / (1 + alpha))
            let a1 = Float(-2 * cos(omega) / (1 + alpha))
            let a2 = Float((1 - alpha) / (1 + alpha))
            var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0
            var energy = [Float](repeating: 0, count: frames)
            timeline.samples.withUnsafeBufferPointer { input in
                for frame in 0 ..< frames {
                    var sum: Float = 0
                    for index in frame * step ..< (frame + 1) * step {
                        let x = input[index]
                        let y = b0 * (x - x2) - a1 * y1 - a2 * y2
                        x2 = x1; x1 = x; y2 = y1; y1 = y
                        sum += y * y
                    }
                    energy[frame] = sum / Float(step)
                }
            }
            for frame in 0 ..< frames {
                let low = max(0, frame - 3)
                let mean = energy[low ... frame].reduce(0, +) / Float(frame - low + 1)
                values[frame * Self.bands + band] = log10(mean + 1e-7)
            }
        }
    }
}

/// Pearson correlation of `window` frames of `a` from frame `at` with the frames of `b` from `bt`, band means removed.
/// Both ranges must lie inside their features.
private func correlation(_ a: Features, _ at: Int, _ b: Features, _ bt: Int, _ window: Int) -> Double {
    let bands = Features.bands
    var product = 0.0, powerA = 0.0, powerB = 0.0
    a.values.withUnsafeBufferPointer { x in
        b.values.withUnsafeBufferPointer { y in
            for band in 0 ..< bands {
                var sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0
                var i = at * bands + band, j = bt * bands + band
                for _ in 0 ..< window {
                    let u = Double(x[i]), v = Double(y[j])
                    sa += u; sb += v; saa += u * u; sbb += v * v; sab += u * v
                    i += bands; j += bands
                }
                let n = Double(window)
                product += sab - sa * sb / n
                powerA += saa - sa * sa / n
                powerB += sbb - sb * sb / n
            }
        }
    }
    return powerA > 1e-6 && powerB > 1e-6 ? product / (powerA * powerB).squareRoot() : 0
}

/// The sentence a person speaks, as it loops. `period` includes the silent gap.
struct Sentence: Sendable {
    let features: Features
    let period: Int                              // frames

    /// `window`: longest stretch of received sound it will be asked about, seconds.
    init(loop: [Float], window: Double = 8) {
        let seconds = Double(loop.count) / sampleRate
        let repeats = Int((window / seconds).rounded(.up)) + 1
        var long: [Float] = []
        long.reserveCapacity(loop.count * repeats)
        for _ in 0 ..< repeats { long.append(contentsOf: loop) }
        features = Features(Timeline(start: 0, samples: long))
        period = Int(seconds / Features.hop)
    }

    /// How well the received stretch matches this sentence at its best position in the loop.
    func score(_ received: Features, from: Double, to: Double) -> Double {
        let low = max(Features.frame(from), received.first)
        let window = min(min(Features.frame(to), received.end) - low, features.count - period)
        guard window >= 100 else { return 0 }
        var best = 0.0
        for offset in 0 ..< period {
            best = max(best, correlation(received, low - received.first, features, offset, window))
        }
        return best
    }
}

struct Identity: Sendable {
    var own: Double
    var other: Double                            // the best of the wrong sentences
    var passes: Bool { own >= 0.55 && own - other >= 0.2 }

    /// Silence between the two times matches nothing.
    init(_ received: Timeline, _ features: Features, from: Double, to: Double, speaker: String,
         sentences: [String: Sentence]) {
        own = 0
        other = 0
        guard decibels(received.slice(from, to)) > -55 else { return }
        for (name, sentence) in sentences {
            let score = sentence.score(features, from: from, to: to)
            if name == speaker { own = score } else { other = max(other, score) }
        }
    }
}

struct Delay: Sendable {
    var median: Double
    var worst: Double
    var windows: Int

    /// The lag that fits best for each 1.2 s stretch of received speech, every 0.6 s, and how well it fits. A lag
    /// that changes along the way is sound that was stretched or squeezed.
    static func series(sentFeatures: Features, received: Timeline, features: Features, from: Double, to: Double)
        -> [(time: Double, lag: Double, score: Double)] {
        let window = 240, maxLag = 400, minLag = -10
        var series: [(time: Double, lag: Double, score: Double)] = []
        var frame = max(Features.frame(from), features.first)
        let last = min(Features.frame(to), features.end) - window
        while frame <= last {
            defer { frame += window / 2 }
            let time = Double(frame) * Features.hop
            guard decibels(received.slice(time, time + 1.2)) > -55 else { continue }
            var best = 0.0, lag = 0
            for candidate in minLag ... maxLag {
                let source = frame - candidate - sentFeatures.first
                guard source >= 0, source + window <= sentFeatures.count else { continue }
                let score = correlation(features, frame - features.first, sentFeatures, source, window)
                if score > best { best = score; lag = candidate }
            }
            series.append((time, Double(lag) * Features.hop, best))
        }
        return series
    }

    /// Time from a sample leaving the speaker's file (`sent`, on the host clock) to its arrival, over the stretches
    /// that fit. nil when none does.
    init?(sentFeatures: Features, received: Timeline, features: Features, from: Double, to: Double) {
        let lags = Self.series(sentFeatures: sentFeatures, received: received, features: features, from: from, to: to)
            .filter { $0.score >= 0.55 }.map(\.lag).sorted()
        guard !lags.isEmpty else { return nil }
        median = lags[lags.count / 2]
        worst = lags[lags.count - 1]
        windows = lags.count
    }
}

/// How long the listener lost the speaker between `from` and `to`, the longest stretch and all of them together:
/// nothing arrived, or silence arrived while the speaker was talking `delay` earlier. Pauses of the speaker alone do
/// not count.
func breaks(received: Timeline, sent: Timeline, delay: Double, from: Double, to: Double) -> (longest: Double, total: Double) {
    var longest = 0.0, total = 0.0
    var first: Double?
    var time = from
    while time < to {
        let level = received.level(at: time)
        if let level, level > -60 {
            first = nil
        } else {
            // Loud all around, so jitter at the edge of a word is not a loss.
            let talking = [-0.04, -0.02, 0, 0.02, 0.04].allSatisfy { (sent.level(at: time - delay + $0) ?? -200) > -35 }
            if level == nil || talking {
                let began = first ?? time
                first = began
                longest = max(longest, time + 0.01 - began)
                total += 0.01
            }
        }
        time += 0.01
    }
    return (longest, total)
}
