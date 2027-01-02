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
    #if os(iOS)
    private let session = PhoneSession()
    #endif

    init(check: VoiceCheckAudio?) {
        let myEar = myEar
        myTap = VoiceTap({ myEar.hear($0, rate: $1) }, cleaner: check?.cleans == false ? nil : VoiceCleaner())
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
        #if os(iOS)
        let engine = ModuleEngine(module: module, track: track, ear: myEar, check: self.check, session: session)
        #else
        let engine = ModuleEngine(module: module, track: track, ear: myEar, check: self.check)
        #endif
        toggle = AudioSwitch(engine: engine) { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
        module.duckingLevel = .min
        module.isAdvancedDuckingEnabled = false
    }

    /// Before the devices are read for a microphone that is about to open.
    func prepareRecording() {
        #if os(iOS)
        session.prepare()
        #endif
    }

    func shutDown() {
        toggle.shutDown()
        #if os(iOS)
        session.stopRecording()
        #endif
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
    #if os(iOS)
    private let session: PhoneSession

    init(module: LKRTCAudioDeviceModule, track: LKRTCAudioTrack, ear: VoiceEar, check: VoiceCheckDevice?, session: PhoneSession) {
        self.module = module
        self.track = track
        self.ear = ear
        self.check = check
        self.session = session
    }
    #else

    init(module: LKRTCAudioDeviceModule, track: LKRTCAudioTrack, ear: VoiceEar, check: VoiceCheckDevice?) {
        self.module = module
        self.track = track
        self.ear = ear
        self.check = check
    }
    #endif

    func setAvailable(input: Bool, output: Bool) -> Bool {
        var input = input
        if let check, !input {
            check.isOpen = false
            // Manual rendering crashes without an input, so it gets silence.
            input = output
        }
        #if os(iOS)
        // Before there is an engine again, which would be built for the other category.
        if output, !input { session.stopRecording() }
        #endif
        return module.setEngineAvailability(.init(isInputAvailable: ObjCBool(input), isOutputAvailable: ObjCBool(output))) == 0
    }

    func startPlayout() {
        #if os(iOS)
        session.play()
        #endif
        _ = module.initPlayout()
        _ = module.startPlayout()
    }

    func startRecording(processing: Bool, gain: Bool) -> Bool {
        #if os(iOS)
        // WebRTC refuses to record in any other category.
        guard session.record(processing: processing) else { return false }
        #endif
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
        session.select(uid)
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
