#if os(macOS)
import AVFoundation
import CoreAudio

/// The microphone for spoken commands, apart from the one friends hear in a room. Over loudspeakers the system takes out
/// what this Mac plays; the microphone and that choice follow the devices as `VoiceRoute` says.
public final class CommandMicrophone: @unchecked Sendable {
    public enum State: Sendable, Equatable { case off, on, denied, failed }

    private struct Opened: Equatable {
        var processing: Bool
        var inputUID: String?
        var outputUID: String?
    }

    private let queue = DispatchQueue(label: "aroha.command-microphone")
    private let onState: @Sendable (State) -> Void
    private let onUtterance: @Sendable (Utterance, _ overSpeakers: Bool) -> Void

    // All below: queue only.
    private var isWanted = false
    private var headphones: [String: Bool] = [:]
    private var engine: AVAudioEngine?
    private var opened: Opened?
    private var watcher: AudioRouteWatcher?
    private var changes: (any NSObjectProtocol)?
    private var cutter = UtteranceCutter()
    /// Counts the engines, so that sound from an earlier one is left out.
    private var number = 0
    /// In a row, without sound for a while in between.
    private var restarts = 0
    private var heard = 0

    /// Both are called on a queue of their own.
    public init(onState: @escaping @Sendable (State) -> Void, onUtterance: @escaping @Sendable (Utterance, _ overSpeakers: Bool) -> Void) {
        self.onState = onState
        self.onUtterance = onUtterance
    }

    /// Asks for the permission when nobody has yet. `headphones`: the user's answers by output UID, for the outputs macOS
    /// can't tell.
    public func start(headphones: [String: Bool]) {
        queue.async { [self] in
            self.headphones = headphones
            guard !isWanted else { return refresh() }
            isWanted = true
            switch MicrophonePermission.current {
            case .granted: begin()
            case .refused: onState(.denied)
            case .unasked:
                Task {
                    let isGranted = await MicrophonePermission.ask()
                    queue.async { [self] in
                        guard isWanted, engine == nil else { return }
                        if isGranted { begin() } else { onState(.denied) }
                    }
                }
            }
        }
    }

    public func stop() {
        queue.async { [self] in
            guard isWanted else { return }
            isWanted = false
            watcher?.stop()
            watcher = nil
            close()
            onState(.off)
        }
    }

    private func begin() {
        restarts = 0
        watcher = AudioRouteWatcher(queue: queue) { [weak self] in self?.refresh() }
        refresh()
    }

    private func refresh() {
        guard isWanted, watcher != nil else { return }
        let devices = AudioRouteReader.read()
        let route = VoiceRoute.decide(output: devices.output, inputs: devices.inputs, defaultInput: devices.defaultInput,
                                      chosen: nil, headphones: headphones)
        let wanted = Opened(processing: route.processing, inputUID: route.inputUID, outputUID: devices.output?.uid)
        // Opening it changes the devices too.
        if engine?.isRunning == true, opened == wanted { return }
        close()
        restarts += 1
        guard restarts <= 5, open(wanted) else {
            watcher?.stop()
            watcher = nil
            isWanted = false
            close()
            onState(.failed)
            return
        }
        onState(.on)
    }

    private func open(_ wanted: Opened) -> Bool {
        let engine = AVAudioEngine(), input = engine.inputNode
        do {
            if wanted.processing {
                try input.setVoiceProcessingEnabled(true)
                // The film stays as loud as it is.
                input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            }
            if let uid = wanted.inputUID { select(uid, input, isProcessing: wanted.processing) }
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0,
                  let mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1),
                  let target = AVAudioFormat(standardFormatWithSampleRate: Double(UtteranceCutter.rate), channels: 1),
                  let converter = AVAudioConverter(from: mono, to: target) else { return false }
            number += 1
            let number = number
            // Voice processing hands out several channels, the first of which is the voice.
            input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 10), format: format) { [weak self] buffer, _ in
                guard let samples = Self.convert(buffer, mono, target, converter), let self else { return }
                queue.async { self.take(samples, number) }
            }
            changes = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
                guard let self else { return }
                queue.asyncAfter(deadline: .now() + 0.2) { self.refresh() }
            }
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            return false
        }
        self.engine = engine
        opened = wanted
        cutter = UtteranceCutter()
        heard = 0
        return true
    }

    private func close() {
        changes.map(NotificationCenter.default.removeObserver)
        changes = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        opened = nil
    }

    private func take(_ samples: [Float], _ number: Int) {
        guard engine != nil, number == self.number, let opened else { return }
        heard += samples.count
        if heard > UtteranceCutter.rate * 3 { restarts = 0 }
        for utterance in cutter.take(samples) { onUtterance(utterance, opened.processing) }
    }

    /// Without it, the system's default is used, which does no harm.
    private func select(_ uid: String, _ input: AVAudioInputNode, isProcessing: Bool) {
        guard let unit = input.audioUnit, var device = AudioRouteReader.deviceIDs().first(where: { AudioRouteReader.properties(of: $0)?.uid == uid }) else { return }
        // With voice processing, element 1 is the microphone and 0 the output.
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, isProcessing ? 1 : 0, &device,
                             UInt32(MemoryLayout<AudioDeviceID>.size))
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, _ mono: AVAudioFormat, _ target: AVAudioFormat, _ converter: AVAudioConverter) -> [Float]? {
        guard let source = buffer.floatChannelData, buffer.frameLength > 0,
              let first = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength) else { return nil }
        first.frameLength = buffer.frameLength
        first.floatChannelData![0].update(from: source[0], count: Int(buffer.frameLength))
        let room = AVAudioFrameCount(Double(buffer.frameLength) * target.sampleRate / mono.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: room) else { return nil }
        nonisolated(unsafe) var isGiven = false
        nonisolated(unsafe) let given = first
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            status.pointee = isGiven ? .noDataNow : .haveData
            defer { isGiven = true }
            return isGiven ? nil : given
        }
        guard error == nil, out.frameLength > 0 else { return nil }
        return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
    }
}
#endif
