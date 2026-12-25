// What a failing pair prints, to tell damaged speech from a fault of the measurement. The recordings have no counters
// of WebRTC's own (the test hooks give none): missing sound, stretching and late audio threads are read off them.
import Darwin
import Foundation

/// How regularly a hook was called: the longest wait between two calls and how often it was over 30 ms (due: 10).
private func rhythm(_ chunks: [Chunk], _ from: Double, _ to: Double) -> String {
    let times = chunks.map(\.time).filter { $0 >= from && $0 < to }.sorted()
    let waits = zip(times.dropFirst(), times).map { $0 - $1 }
    return String(format: "%d calls, longest wait %.0f ms, %d over 30 ms", times.count, (waits.max() ?? 0) * 1000,
                  waits.filter { $0 > 0.03 }.count)
}

private func missing(_ timeline: Timeline, _ from: Double, _ to: Double) -> String {
    let inside = timeline.gaps.filter { $0.time >= from && $0.time < to }
    guard !inside.isEmpty else { return "nothing missing" }
    return "missing " + inside.map { String(format: "%.0f ms at %+.1f s", $0.seconds * 1000, $0.time - from) }
        .joined(separator: ", ")
}

/// `said` is what the speaker's process fed in, `received` what the listener's got from it.
func diagnosis(received: [Chunk], said: [Chunk], speaker: Sentence, from: Double, to: Double) -> [String] {
    let heard = Timeline(received), sent = Timeline(said)
    let features = Features(heard)
    var loads = [0.0, 0, 0]
    getloadavg(&loads, 3)
    var lines = [
        "  listener's audio thread: \(rhythm(received, from, to)); \(missing(heard, from, to))",
        "  speaker's audio thread: \(rhythm(said, from, to)); \(missing(sent, from, to))",
        String(format: "  load of the Mac now %.1f (1 min), %.1f (5 min), %d cores", loads[0], loads[1],
               ProcessInfo.processInfo.activeProcessorCount),
    ]
    let delays = Delay.series(sentFeatures: Features(sent), received: heard, features: features, from: from, to: to)
    lines.append("  delay over time (ms, match): "
        + delays.map { String(format: "%.0f/%.2f", $0.lag * 1000, $0.score) }.joined(separator: " "))
    if let delay = Delay(sentFeatures: Features(sent), received: heard, features: features, from: from, to: to) {
        let lost = breaks(received: heard, sent: sent, delay: delay.median, from: from, to: to)
        lines.append(String(format: "  silent or nothing while the speaker talked: %.0f ms, longest %.0f ms",
                            lost.total * 1000, lost.longest * 1000))
    }
    let seconds = stride(from: from, to: to - 0.99, by: 1).map { time in
        String(format: "%.0f/%.0f/%.2f", decibels(heard.slice(time, time + 1)),
               decibels(sent.slice(time, time + 1)), speaker.score(features, from: time, to: time + 1))
    }
    lines.append("  each second (heard dB/fed dB/match): " + seconds.joined(separator: " "))
    return lines
}
