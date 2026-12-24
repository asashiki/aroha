import Testing
@testable import ArohaCore

@Suite struct WatchClockTests {
    @Test func theQuickestAnswerDecides() {
        var clock = WatchClock()
        #expect(clock.offset == nil)
        // The server is 5000 ms ahead. A slow way back shifts the estimate by half of the difference.
        let slow = clock.ask(at: 100), quick = clock.ask(at: 300)
        clock.answer(slow, now: 5_110, at: 510)
        #expect(clock.offset == 4_805)
        clock.answer(quick, now: 5_310, at: 320)
        #expect(clock.offset == 5_000)
        // Unknown and repeated answers change nothing.
        clock.answer(quick, now: 9_000, at: 321)
        clock.answer(99, now: 9_000, at: 321)
        #expect(clock.offset == 5_000)
    }

    @Test func oldSamplesGiveWay() {
        var clock = WatchClock()
        clock.add(sent: 0, now: 1_000, received: 0)
        for _ in 0..<9 { clock.add(sent: 0, now: 2_010, received: 20) }
        #expect(clock.offset == 1_000)
        clock.add(sent: 0, now: 2_010, received: 20)
        #expect(clock.offset == 2_000)
    }

    /// Real sleep cannot be had in a test; that waiting is not taken for it can.
    @Test func timeSpentAwakeIsNoSleep() async throws {
        let local = WatchClock.local(), slept = WatchClock.slept()
        try await Task.sleep(for: .milliseconds(300))
        #expect(WatchClock.local() - local >= 299)
        #expect(abs(WatchClock.slept() - slept) < 100)
    }

    @Test func neverComesNearTheServersLimit() {
        // The server closes at more than 60 messages in 10 seconds, counted on arrival.
        var pace = WatchPace(), now = 0.0, sent: [Double] = []
        while now < 120_000 {
            let wait = pace.take(at: now)
            if wait == 0 { sent.append(now) } else { now += wait }
        }
        for (index, start) in sent.enumerated() {
            #expect(sent[index...].prefix { $0 < start + 10_000 }.count <= 45)
            #expect(sent[index...].prefix { $0 < start + 15_000 }.count <= 60)
        }
        #expect(sent.count > 360)
    }
}
