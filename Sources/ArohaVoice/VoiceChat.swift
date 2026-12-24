import Foundation
import Observation

/// Voice between up to four people who watch together. Knows nothing of the room, the player or the interface:
/// the room carries its signals, the player follows `duck`, the interface reads the state.
///
/// Make one per stay in a room, tell it who comes and goes, and `close` it at the end.
@MainActor @Observable public final class VoiceChat {
    public struct Person: Sendable, Equatable {
        public var link: VoiceLink
        public var isSpeaking: Bool
        /// 0...2, where 1 changes nothing.
        public var volume: Double
    }

    public enum Microphone: Sendable, Equatable {
        case off
        /// The system is asking the user for permission.
        case asking
        /// On. The device itself is only opened while somebody is connected.
        case on
        /// The user has to allow it in System Settings.
        case denied
        /// The device could not be opened. Switching it on again tries again.
        case failed
    }

    /// Reachable from mainland China as well as elsewhere.
    public nonisolated static let defaultStunServers = [
        "stun:stun.miwifi.com:3478", "stun:stun.qq.com:3478", "stun:stun.cloudflare.com:3478",
    ]

    /// The other people in the room, by seat.
    public private(set) var people: [Int: Person] = [:]
    public private(set) var microphone = Microphone.off
    /// Whether I am talking.
    public private(set) var isSpeaking = false
    /// The current output, while only the user can say whether it is headphones and has not yet: macOS reports every
    /// Bluetooth output as headphones. Until `setOutput` it counts as loudspeakers.
    public private(set) var unsureOutput: VoiceDevice?

    /// How far `duck` turns the film down while others talk.
    public var ducking = VoiceDucking.light {
        didSet { core.run { [ducking] in $0.setDucking(ducking) } }
    }

    /// One of `microphones()`, or nil to let the module choose. A device that is not there counts as nil.
    public var microphoneID: String? {
        didSet { core.run { [microphoneID] in $0.chooseMicrophone(microphoneID) } }
    }

    /// The gain control in Apple's voice processing, for comparing how it sounds. Not for the interface.
    public var automaticGain = true {
        didSet { core.run { [automaticGain] in $0.setAutomaticGain(automaticGain) } }
    }

    @ObservationIgnored let core: VoiceCore
    @ObservationIgnored private var isClosed = false

    /// `send` and `duck` are called on the module's own queue, one at a time, and must return quickly.
    /// - Parameters:
    ///   - send: Pass the text on to this seat, encrypted. At most 8 KB. Keep the order, with one queue or stream: a
    ///     task per signal does not.
    ///   - relay: Ask the server for a relay; nil when there is none. Called on no particular queue when two people
    ///     cannot connect directly, and again before the credentials expire. No answer within 5 s counts as nil.
    ///   - duck: Set the film's gain to this many decibels, 0 or less. About 50 times a second while it changes.
    public convenience init(stunServers: [String] = VoiceChat.defaultStunServers,
                            send: @escaping @Sendable (_ signal: String, _ seat: Int) -> Void,
                            relay: @escaping @Sendable () async -> VoiceRelay?,
                            duck: @escaping @Sendable (_ decibels: Double) -> Void) {
        self.init(outside: .init(stunServers: stunServers, check: nil, send: send, relay: relay, duck: duck))
    }

    init(outside: VoiceCore.Outside) {
        let target = Target()
        core = VoiceCore(outside: outside) { snapshot in
            DispatchQueue.main.async { MainActor.assumeIsolated { target.chat?.show(snapshot) } }
        }
        target.chat = self
        core.run { $0.watchDevices() }
    }

    deinit { core.run { $0.close() } }

    /// The microphones to choose from.
    public nonisolated static func microphones() -> [VoiceDevice] { AudioRouteReader.microphones() }

    /// I am in the room, with these seats taken by others. Also after every reconnection to the room.
    public func joined(others: [Int]) { core.run { $0.handle(.joined(others)) } }

    /// Somebody connected to the room, or connected again.
    public func personJoined(_ seat: Int) { core.run { $0.handle(.personJoined(seat)) } }

    /// Somebody's connection to the room ended. The voice goes on for a while, in case it was only the room.
    public func personLeft(_ seat: Int) { core.run { $0.handle(.personLeft(seat)) } }

    /// My connection to the room broke and may come back. The voices go on for up to a minute, and an open microphone
    /// with them. So after leaving, or when the room has ended, call `close` instead.
    public func roomLost() { core.run { $0.handle(.roomLost) } }

    /// What another person's `send` was given for me, in the same order. `seat` is the sender's. Dropped when nobody
    /// has been announced there by `joined` or `personJoined`.
    public func receive(_ signal: String, from seat: Int) { core.run { $0.receive(signal, from: seat) } }

    /// Asks for permission the first time.
    public func setMicrophone(_ on: Bool) { core.run { $0.setMicrophone(on) } }

    /// The user's answer for an output, connected or not. Remembered by this object only, so repeat it for the next one.
    public func setOutput(_ id: String, isHeadphones: Bool) { core.run { $0.setOutput(id, isHeadphones: isHeadphones) } }

    /// 0...2, for me only. Stays with the person while this object lives. `people` follows a moment later, so a slider
    /// shows its own value while it is dragged.
    public func setVolume(_ volume: Double, for seat: Int) { core.run { $0.setVolume(volume, for: seat) } }

    /// Ends everything. `duck(0)` is the last call to a closure.
    public func close() {
        guard !isClosed else { return }
        isClosed = true
        people = [:]
        microphone = .off
        isSpeaking = false
        unsureOutput = nil
        core.run { $0.close() }
    }

    private func show(_ snapshot: VoiceCore.Snapshot) {
        guard !isClosed else { return }
        // Only what changed, so that views do not update for nothing.
        if people != snapshot.people { people = snapshot.people }
        if microphone != snapshot.microphone { microphone = snapshot.microphone }
        if isSpeaking != snapshot.isSpeaking { isSpeaking = snapshot.isSpeaking }
        if unsureOutput != snapshot.unsureOutput { unsureOutput = snapshot.unsureOutput }
    }

    /// Lets the core reach an object that did not exist when the core was made.
    @MainActor private final class Target {
        weak var chat: VoiceChat?
        nonisolated init() {}
    }
}
