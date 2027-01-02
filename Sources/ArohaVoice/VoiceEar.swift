import Accelerate
import AVFAudio
import Foundation
@preconcurrency import LiveKitWebRTC
import os

/// Listens to one voice on WebRTC's audio thread and remembers whether it is talking.
final class VoiceEar: NSObject, LKRTCAudioRenderer, @unchecked Sendable {
    typealias Received = @Sendable (_ seat: Int, _ samples: UnsafeBufferPointer<Float>, _ rate: Double, _ hostTime: UInt64) -> Void

    private struct State {
        var detector = SpeechDetector()
        var seat = 0
        var heardAt: UInt64 = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let received: Received?
    /// Audio thread only.
    private let scratch = FloatScratch()

    init(received: Received? = nil) { self.received = received }

    /// The last seat this person had.
    var seat: Int {
        get { state.withLock { $0.seat } }
        set { state.withLock { $0.seat = newValue } }
    }

    var talk: (isSpeaking: Bool, isSustained: Bool) {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        return state.withLock {
            // No sound at all, not even silence: the engine stands still, and the flags with it.
            guard now < $0.heardAt + 500_000_000 else { return (false, false) }
            return ($0.detector.isSpeaking, $0.detector.isSustained)
        }
    }

    func reset() { state.withLock { $0.detector.reset() } }

    func hear(_ samples: UnsafeBufferPointer<Float>, rate: Double) {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let seat = state.withLockUnchecked {
            $0.detector.process(samples, rate: rate)
            $0.heardAt = now
            return $0.seat
        }
        received?(seat, samples, rate, mach_absolute_time())
    }

    func render(pcmBuffer: AVAudioPCMBuffer) {
        guard let samples = pcmBuffer.int16ChannelData?[0] else { return }
        let rate = pcmBuffer.format.sampleRate
        scratch.convert(count: Int(pcmBuffer.frameLength)) { target, offset, count in
            vDSP_vflt16(samples + offset * pcmBuffer.stride, pcmBuffer.stride, target, 1, vDSP_Length(count))
        } each: {
            hear($0, rate: rate)
        }
    }
}

/// Waits until a connection that is not played yet delivers something. Before the first packet WebRTC gives exact zeros;
/// what a muted friend sends is not quite zero, and counts: the connection works.
final class FirstSound: NSObject, LKRTCAudioRenderer, @unchecked Sendable {
    private let heard = OSAllocatedUnfairLock(initialState: false)

    var isHeard: Bool { heard.withLock { $0 } }

    func render(pcmBuffer: AVAudioPCMBuffer) {
        guard !isHeard, let samples = pcmBuffer.int16ChannelData?[0] else { return }
        let stride = pcmBuffer.stride
        guard (0..<Int(pcmBuffer.frameLength)).contains(where: { samples[$0 * stride] != 0 }) else { return }
        heard.withLock { $0 = true }
    }
}

/// Sits in WebRTC's audio processing, where my own voice or the mix for the loudspeakers passes through.
final class VoiceTap: NSObject, LKRTCAudioCustomProcessingDelegate, @unchecked Sendable {
    typealias Sink = @Sendable (_ samples: UnsafeBufferPointer<Float>, _ rate: Double) -> Void

    private let sink: Sink?
    private let cleaner: VoiceCleaner?
    private let called = OSAllocatedUnfairLock(initialState: UInt64(0))
    /// Audio thread only.
    private let scratch = FloatScratch()
    private var rate = 48000.0

    /// Without a sink it only notes the time. What `cleaner` leaves is what goes on from here.
    init(_ sink: Sink?, cleaner: VoiceCleaner? = nil) {
        self.sink = sink
        self.cleaner = cleaner
    }

    /// In seconds of uptime: when something last passed through, be it silence.
    var calledAt: Double { Double(called.withLock { $0 }) / 1e9 }

    func audioProcessingInitialize(sampleRate: Int, channels: Int) { rate = Double(sampleRate) }

    func audioProcessingProcess(audioBuffer: LKRTCAudioBuffer) {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        called.withLock { $0 = now }
        let samples = audioBuffer.rawBuffer(forChannel: 0)
        if let cleaner, rate == VoiceCleaner.rate { cleaner.clean(samples, count: Int(audioBuffer.frames)) }
        guard let sink else { return }
        scratch.convert(count: Int(audioBuffer.frames)) { target, offset, count in
            target.update(from: samples + offset, count: count)
        } each: {
            sink($0, rate)
        }
    }

    func audioProcessingRelease() {}
}

/// Turns samples in the range of 16-bit integers into -1...1 without allocating.
private final class FloatScratch {
    private let buffer = UnsafeMutableBufferPointer<Float>.allocate(capacity: 4800)

    deinit { buffer.deallocate() }

    func convert(count: Int, fill: (_ target: UnsafeMutablePointer<Float>, _ offset: Int, _ count: Int) -> Void,
                 each: (UnsafeBufferPointer<Float>) -> Void) {
        let base = buffer.baseAddress!
        var offset = 0
        while offset < count {
            let part = min(buffer.count, count - offset)
            fill(base, offset, part)
            var scale: Float = 1 / 32768
            vDSP_vsmul(base, 1, &scale, base, 1, vDSP_Length(part))
            each(UnsafeBufferPointer(start: base, count: part))
            offset += part
        }
    }
}
