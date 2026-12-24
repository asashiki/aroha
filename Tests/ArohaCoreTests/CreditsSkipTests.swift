import Testing
import ArohaCore

// A 24 minute episode. Its credits start at 85 % and the 90 % line is at 1296.
private let length = 1440.0
private let credits = 1224.0

/// Normal playback in the player's quarter-second batches. True when the 90 % rule was met on the way.
@discardableResult
private func play(_ gate: inout WatchGate, _ stretch: ClosedRange<Double>, speed: Double = 1,
                  duration: Double = length) -> Bool {
    var met = false
    var position = stretch.lowerBound
    while position < stretch.upperBound {
        let next = min(stretch.upperBound, position + 0.25 * speed)
        if gate.played(from: position, to: next, wall: (next - position) / speed, duration: duration) { met = true }
        position = next
    }
    return met
}

private func watched(bySkipping start: Double = credits, after stretches: ClosedRange<Double>..., speed: Double = 1,
                     duration: Double = length) -> Bool {
    var gate = WatchGate()
    for stretch in stretches { play(&gate, stretch, speed: speed, duration: duration) }
    return gate.skippedCredits(start: start, duration: duration)
}

@Test func skippingCreditsThatWerePlayedIntoCountsOnce() {
    var gate = WatchGate()
    let early = play(&gate, 0...1230)
    let first = gate.skippedCredits(start: credits, duration: length)
    let second = gate.skippedCredits(start: credits, duration: length)
    let later = play(&gate, 1296...length)
    #expect(!early)
    #expect(first)
    #expect(gate.passed)
    #expect(!second)
    #expect(!later)
}

@Test func draggingIntoTheCreditsDoesNotCountButTheLastTenthStillDoes() {
    var gate = WatchGate()
    play(&gate, 0...300)
    play(&gate, 1230...1240)
    let skipped = gate.skippedCredits(start: credits, duration: length)
    #expect(!skipped)
    #expect(!gate.passed)
    let finished = play(&gate, 1290...1310)
    #expect(finished)
}

@Test(arguments: [(2.0, false), (4.75, false), (5.0, true), (6.0, true)])
func theSecondsBeforeTheCreditsMustBePlayed(lead: Double, counts: Bool) {
    let result = watched(after: 0...300, (credits - lead)...1230)
    #expect(result == counts)
}

@Test func pausesAndHopsInsideTheCreditsKeepTheResult() {
    let paused = watched(after: 1000...1226, 1226...1228)
    let hopped = watched(after: 1000...1226, 1260...1262)
    let stalledJustBefore = watched(after: 1000...1222, 1222.5...1226)
    #expect(paused)
    #expect(hopped)
    #expect(stalledJustBefore)
}

@Test func jumpingOverTheLastSecondsBeforeTheCreditsDoesNotCount() {
    let landedBefore = watched(after: 1000...1220, 1223...1226)
    let landedInside = watched(after: 1000...1223, 1240...1244)
    #expect(!landedBefore)
    #expect(!landedInside)
}

@Test func creditsRuleCountsMediaSecondsAtAnySpeed() {
    let played = watched(after: 1000...1230, speed: 2)
    let dragged = watched(after: 1222...1230, speed: 2)
    #expect(played)
    #expect(!dragged)
}

@Test func creditsInTheFirstHalfBelongToAnotherEpisode() {
    let firstOfTwo = watched(bySkipping: 600, after: 0...606)
    let fromTheMiddle = watched(bySkipping: 720, after: 0...726)
    #expect(!firstOfTwo)
    #expect(fromTheMiddle)
}

@Test func skippingAfterTheLastTenthRuleReportsNothingNew() {
    var gate = WatchGate()
    let finished = play(&gate, 1200...1310)
    let skipped = gate.skippedCredits(start: 1300, duration: length)
    #expect(finished)
    #expect(!skipped)
}

@Test func playbackBeforeTheDurationIsKnownIsRemembered() {
    var gate = WatchGate()
    play(&gate, 1000...1230, duration: 0)
    let unknown = gate.skippedCredits(start: credits, duration: 0)
    let known = gate.skippedCredits(start: credits, duration: length)
    #expect(!unknown)
    #expect(known)
}

@Test func creditsNearTheStartOfAClipNeedItsBeginning() {
    let fromTheStart = watched(bySkipping: 4, after: 0.1...4.5, duration: 8)
    let dragged = watched(bySkipping: 4, after: 3...4.5, duration: 8)
    #expect(fromTheStart)
    #expect(!dragged)
}
