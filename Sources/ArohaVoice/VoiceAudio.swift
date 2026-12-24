import AVFoundation
@preconcurrency import LiveKitWebRTC

/// WebRTC's audio side. Voice queue only.
final class VoiceAudio {
    let factory: LKRTCPeerConnectionFactory
    let myEar = VoiceEar()
    let toggle: AudioSwitch
    let check: VoiceCheckDevice?

    private let module: LKRTCAudioDeviceModule
    private let track: LKRTCAudioTrack
    // WebRTC holds these weakly.
    private let myTap: VoiceTap
    private let mixTap: VoiceTap

    init(check: VoiceCheckAudio?) {
        let myEar = myEar
        myTap = VoiceTap { myEar.hear($0, rate: $1) }
        var played: VoiceTap.Sink?
        if let check { played = { check.played($0, $1, mach_absolute_time()) } }
        mixTap = VoiceTap(played)
        let processing = LKRTCDefaultAudioProcessingModule(config: nil, capturePostProcessingDelegate: nil, renderPreProcessingDelegate: nil)
        // The initializer would forget them.
        processing.capturePostProcessingDelegate = myTap
        processing.renderPreProcessingDelegate = mixTap
        factory = LKRTCPeerConnectionFactory(audioDeviceModuleType: .audioEngine, bypassVoiceProcessing: false,
                                             encoderFactory: nil, decoderFactory: nil, audioProcessingModule: processing)
        module = factory.audioDeviceModule
        track = factory.audioTrack(with: factory.audioSource(with: nil), trackId: "voice")
        self.check = check.map { VoiceCheckDevice(microphone: $0.microphone) }
        if let device = self.check {
            precondition(module.setManualRenderingMode(true) == 0 && module.isManualRenderingMode)
            module.observer = device
            let options = LKRTCPeerConnectionFactoryOptions()
            options.ignoreLoopbackNetworkAdapter = false
            factory.setOptions(options)
        }
        // Closes the input, before there is any connection.
        toggle = AudioSwitch(engine: ModuleEngine(module: module, track: track, ear: myEar, check: self.check)) {
            Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9
        }
        module.duckingLevel = .min
        module.isAdvancedDuckingEnabled = false
    }

    /// What connections send, nil while the microphone is closed.
    var microphone: LKRTCAudioTrack? { toggle.setting == nil ? nil : track }

    var isRecording: Bool { toggle.setting != nil && module.isRecording }

    /// In seconds of uptime: when WebRTC last fetched the mix of what friends say, even if there was nothing in it.
    var fetchedAt: Double { mixTap.calledAt }

    var isProcessing: Bool { module.platformAudioProcessingState.isVoiceProcessingEnabledRequested }
}

private final class ModuleEngine: AudioEngine {
    private let module: LKRTCAudioDeviceModule
    private let track: LKRTCAudioTrack
    private let ear: VoiceEar
    private let check: VoiceCheckDevice?

    init(module: LKRTCAudioDeviceModule, track: LKRTCAudioTrack, ear: VoiceEar, check: VoiceCheckDevice?) {
        self.module = module
        self.track = track
        self.ear = ear
        self.check = check
    }

    func setAvailable(input: Bool, output: Bool) -> Bool {
        var input = input
        if let check, !input {
            check.isOpen = false
            // Manual rendering crashes without an input, so it gets silence.
            input = output
        }
        return module.setEngineAvailability(.init(isInputAvailable: ObjCBool(input), isOutputAvailable: ObjCBool(output))) == 0
    }

    func startPlayout() {
        _ = module.initPlayout()
        _ = module.startPlayout()
    }

    func startRecording(processing: Bool, gain: Bool) -> Bool {
        // The high-pass filter would be WebRTC's own.
        let options = LKRTCAudioProcessingOptions(echoCancellation: processing, noiseSuppression: processing,
                                                  autoGainControl: gain, highPassFilter: false)
        _ = track.setAudioProcessingOptions(options)
        ear.reset()
        check?.isOpen = true
        return module.initAndStartRecording(audioProcessingOptions: options) == 0
    }

    /// Not known in manual rendering.
    var isRunning: Bool { check != nil || module.isEngineRunning }

    func selectInput(_ uid: String?) {
        guard check == nil else { return }
        #if os(macOS)
        // Neither the result nor `module.inputDevice` tells what happened. Nil is the system's default.
        _ = module.trySetInputDevice(uid.flatMap { uid in module.inputDevices.first { $0.deviceId == uid } })
        #else
        // Compiles, but is not ready for use. Missing: an AVAudioSession with playAndRecord, voiceChat, defaultToSpeaker
        // and Bluetooth, active before the microphone opens (WebRTC refuses it otherwise) and given back afterwards;
        // no `watch` during an interruption, a new engine after it and after a media services reset.
        let session = AVAudioSession.sharedInstance()
        try? session.setPreferredInput(uid.flatMap { uid in session.availableInputs?.first { $0.uid == uid } })
        #endif
    }
}

/// The system's permission to use the microphone.
enum MicrophonePermission {
    case granted, refused, unasked

    static var current: MicrophonePermission {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .unasked
        default: .refused
        }
    }

    static func ask() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }
}
