import AVFAudio
@preconcurrency import LiveKitWebRTC
import os

/// Stands in for the devices in tests: with it nothing opens a microphone or a loudspeaker, asks for permission or
/// connects beyond this Mac.
@_spi(Check) public struct VoiceCheckAudio: Sendable {
    /// Fill with 48 kHz mono samples (-1...1). Called about every 10 ms, only while the microphone is open.
    public var microphone: @Sendable (_ samples: UnsafeMutableBufferPointer<Float>, _ hostTime: UInt64) -> Void
    /// What arrived from one person, mono, before that person's volume.
    public var received: @Sendable (_ seat: Int, _ samples: UnsafeBufferPointer<Float>, _ rate: Double, _ hostTime: UInt64) -> Void
    /// The mix that would go to the loudspeakers, after volumes.
    public var played: @Sendable (_ samples: UnsafeBufferPointer<Float>, _ rate: Double, _ hostTime: UInt64) -> Void
    /// The answer to the permission question.
    public var permission: @Sendable () async -> Bool
    /// Connect only through relays.
    public var relayOnly: Bool
    /// Takes noise out of the microphone as in the app. A test's tone would count as noise.
    public var cleans: Bool

    public init(
        microphone: @escaping @Sendable (_ samples: UnsafeMutableBufferPointer<Float>, _ hostTime: UInt64) -> Void,
        received: @escaping @Sendable (_ seat: Int, _ samples: UnsafeBufferPointer<Float>, _ rate: Double, _ hostTime: UInt64) -> Void,
        played: @escaping @Sendable (_ samples: UnsafeBufferPointer<Float>, _ rate: Double, _ hostTime: UInt64) -> Void,
        permission: @escaping @Sendable () async -> Bool,
        relayOnly: Bool = false,
        cleans: Bool = false
    ) {
        self.microphone = microphone
        self.received = received
        self.played = played
        self.permission = permission
        self.relayOnly = relayOnly
        self.cleans = cleans
    }
}

@_spi(Check) extension VoiceChat {
    public convenience init(check: VoiceCheckAudio,
                            send: @escaping @Sendable (_ signal: String, _ seat: Int) -> Void,
                            relay: @escaping @Sendable () async -> VoiceRelay?,
                            duck: @escaping @Sendable (_ decibels: Double) -> Void) {
        // Headphones, so that the sound passes untouched.
        let output = AudioDevice(uid: "check", name: "check", transport: .builtIn, terminal: .headphones, hasInput: false, hasOutput: true)
        self.init(outside: .init(stunServers: [], check: check,
                                 devices: { AudioSnapshot(output: output, inputs: [], defaultInput: nil) },
                                 send: send, relay: relay, duck: duck))
    }

    /// WebRTC is recording right now.
    public var capturing: Bool { get async { await core.isCapturing } }

    /// WebRTC's numbers about the voice from this seat (inbound-rtp), since its connection began. Empty without one.
    public func statistics(of seat: Int) async -> [String: Double] { await core.statistics(of: seat) }
}

/// Feeds the test's samples into the audio module, which must be in manual rendering mode.
final class VoiceCheckDevice: NSObject, LKRTCAudioDeviceModuleDelegate, @unchecked Sendable {
    private let microphone: @Sendable (UnsafeMutableBufferPointer<Float>, UInt64) -> Void
    private let opened = OSAllocatedUnfairLock(initialState: false)
    private let refusing = OSAllocatedUnfairLock(initialState: false)
    private let created = OSAllocatedUnfairLock(initialState: 0)

    /// How many times WebRTC built its engine.
    var enginesBuilt: Int { created.withLock { $0 } }

    init(microphone: @escaping @Sendable (UnsafeMutableBufferPointer<Float>, UInt64) -> Void) {
        self.microphone = microphone
    }

    var isOpen: Bool {
        get { opened.withLock { $0 } }
        set { opened.withLock { $0 = newValue } }
    }

    /// Like a microphone that another program has taken: the engine does not start with it.
    var refusesMicrophone: Bool {
        get { refusing.withLock { $0 } }
        set { refusing.withLock { $0 = newValue } }
    }

    func audioDeviceModule(_ module: LKRTCAudioDeviceModule, engine: AVAudioEngine, configureInputFromSource source: AVAudioNode?,
                           toDestination destination: AVAudioNode, format: AVAudioFormat, context: [AnyHashable: Any]) -> Int {
        guard engine.isInManualRenderingMode, let mono = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1) else { return -1 }
        let node = AVAudioSourceNode(format: mono) { [microphone, opened] _, _, count, list in
            let samples = UnsafeMutableBufferPointer<Float>(UnsafeMutableAudioBufferListPointer(list)[0])
            samples.update(repeating: 0)
            if opened.withLock({ $0 }) { microphone(samples, mach_absolute_time()) }
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: destination, format: mono)
        return 0
    }

    func audioDeviceModule(_ module: LKRTCAudioDeviceModule, didReceiveSpeechActivityEvent event: LKRTCSpeechActivityEvent) {}
    func audioDeviceModule(_ module: LKRTCAudioDeviceModule, didCreateEngine engine: AVAudioEngine) -> Int {
        created.withLock { $0 += 1 }
        return 0
    }
    func audioDeviceModule(_ module: LKRTCAudioDeviceModule, willEnableEngine engine: AVAudioEngine, isPlayoutEnabled: Bool,
                           isRecordingEnabled: Bool, isVoiceProcessingEnabled: Bool) -> Int { 0 }
    func audioDeviceModule(_ module: LKRTCAudioDeviceModule, willStartEngine engine: AVAudioEngine, isPlayoutEnabled: Bool,
                           isRecordingEnabled: Bool) -> Int { isOpen && refusesMicrophone ? -1 : 0 }
    func audioDeviceModule(_ module: LKRTCAudioDeviceModule, didStopEngine engine: AVAudioEngine, isPlayoutEnabled: Bool,
                           isRecordingEnabled: Bool) -> Int { 0 }
    func audioDeviceModule(_ module: LKRTCAudioDeviceModule, didDisableEngine engine: AVAudioEngine, isPlayoutEnabled: Bool,
                           isRecordingEnabled: Bool) -> Int { 0 }
    func audioDeviceModule(_ module: LKRTCAudioDeviceModule, willReleaseEngine engine: AVAudioEngine) -> Int { 0 }
    func audioDeviceModule(_ module: LKRTCAudioDeviceModule, engine: AVAudioEngine, configureOutputFromSource source: AVAudioNode,
                           toDestination destination: AVAudioNode?, format: AVAudioFormat, context: [AnyHashable: Any]) -> Int { 0 }
    func audioDeviceModuleDidUpdateDevices(_ module: LKRTCAudioDeviceModule) {}
}
