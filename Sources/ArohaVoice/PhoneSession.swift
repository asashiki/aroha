#if os(iOS)
import AVFoundation
import LiveKitWebRTC
import UIKit

/// The phone's one audio session, which the film uses as well. A microphone needs another category than playing, and the
/// film goes on in either. Voice queue only.
final class PhoneSession {
    private let session = AVAudioSession.sharedInstance()
    private var isRecording = false
    private var input: String?

    /// WebRTC ends the session after an interruption, and whenever the app comes back, unless it was told that the session
    /// is in use. It does so for as long as the app runs, and the film would fall silent, so this is never taken back.
    private static let isInUse: Void = LKRTCAudioSession.sharedInstance().audioSessionDidActivate(.sharedInstance())

    init() { _ = Self.isInUse }

    /// For what friends say.
    func play() { try? session.setActive(true) }

    /// The inputs are only known in a category that records.
    func prepare() {
        if session.category != .playAndRecord { _ = record(processing: false) }
    }

    /// Bluetooth headphones keep the quality they play with: the microphone is the phone's own then.
    func record(processing: Bool) -> Bool {
        let mode = processing ? AVAudioSession.Mode.voiceChat : .default
        do {
            if session.category != .playAndRecord || session.mode != mode {
                try session.setCategory(.playAndRecord, mode: mode, options: [.defaultToSpeaker, .allowBluetoothA2DP, .allowAirPlay])
            }
            isRecording = true
            try session.setActive(true)
            select(input)
            return true
        } catch {
            return false
        }
    }

    /// Nil leaves it to the system.
    func select(_ id: String?) {
        input = id
        guard isRecording else { return }
        let port = id.flatMap { id in session.availableInputs?.first { AudioRouteReader.id(of: $0) == id } }
        if session.preferredInput?.uid != port?.uid { try? session.setPreferredInput(port) }
    }

    /// Back to what a film plays with.
    func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        try? session.setCategory(.playback, mode: .moviePlayback)
    }
}

/// Tells on `queue` when something takes the sound away, and when it is back.
final class InterruptionWatcher: @unchecked Sendable {
    private let observers: [any NSObjectProtocol]

    init(queue: DispatchQueue, onChange: @escaping @Sendable (VoiceCore.Interruption) -> Void) {
        func watch(_ name: Notification.Name, _ event: @escaping @Sendable (Notification) -> VoiceCore.Interruption) -> any NSObjectProtocol {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
                let event = event(note)
                queue.async { onChange(event) }
            }
        }
        observers = [
            watch(AVAudioSession.interruptionNotification) { note in
                let kind = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
                return kind == .began ? .began : .ended
            },
            watch(AVAudioSession.mediaServicesWereResetNotification) { _ in .reset },
            // The end of an interruption is not always told.
            watch(UIApplication.didBecomeActiveNotification) { _ in .ended },
        ]
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }
}
#endif
