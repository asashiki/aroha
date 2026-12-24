import Foundation
import Observation
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK
import ArohaVoice

/// What `TogetherVoice` needs of the component, so that tests can put a silent one in its place.
@MainActor protocol VoiceComponent: AnyObject, Observable {
    var people: [Int: VoiceChat.Person] { get }
    var microphone: VoiceChat.Microphone { get }
    var isSpeaking: Bool { get }
    var unsureOutput: VoiceDevice? { get }
    var ducking: VoiceDucking { get set }
    var microphoneID: String? { get set }
    var automaticGain: Bool { get set }
    func joined(others: [Int])
    func personJoined(_ seat: Int)
    func personLeft(_ seat: Int)
    func roomLost()
    func receive(_ signal: String, from seat: Int)
    func setMicrophone(_ on: Bool)
    func setOutput(_ id: String, isHeadphones: Bool)
    func setVolume(_ volume: Double, for seat: Int)
    func close()
}

extension VoiceChat: VoiceComponent {}

/// Talking in a room. The only file of the app that knows the voice component.
@MainActor @Observable
final class TogetherVoice {
    enum Microphone: Equatable { case off, asking, on, denied, failed }
    enum Link: Equatable { case connecting, connected, unreachable }
    /// `volume` is 0...2, 1 = unchanged.
    struct Person: Equatable { var link: Link; var isSpeaking: Bool; var volume: Double }
    enum Ducking: String, CaseIterable { case off, light, strong }
    struct Device: Identifiable, Equatable { let id: String; let name: String }
    /// A Bluetooth output the viewer has told us about.
    struct Output: Codable, Identifiable, Equatable { let id: String; let name: String; var isHeadphones: Bool }

    /// Makes the component out of the three ways it reaches the outside.
    typealias Factory = @MainActor (_ send: @escaping @Sendable (_ signal: String, _ seat: Int) -> Void,
                                    _ relay: @escaping @Sendable () async -> VoiceRelay?,
                                    _ duck: @escaping @Sendable (_ decibels: Double) -> Void) -> any VoiceComponent

    /// Only the app declares what the microphone is for. A test process or a command line tool does not.
    static var mayRecord: Bool { Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil }

    /// The real component. It opens the microphone, so tests pass their own to `init`, and outside the app it stops.
    static func component(send: @escaping @Sendable (_ signal: String, _ seat: Int) -> Void,
                          relay: @escaping @Sendable () async -> VoiceRelay?,
                          duck: @escaping @Sendable (_ decibels: Double) -> Void) -> any VoiceComponent {
        precondition(mayRecord, "No real voice outside the app: set TogetherRoom.makeVoice")
        return VoiceChat(send: send, relay: relay, duck: duck)
    }

    @ObservationIgnored private let chat: any VoiceComponent
    @ObservationIgnored private weak var party: WatchParty?
    /// What the viewer set, by seat. The component tells it back late, and a slider must not jump meanwhile.
    private var volumes: [Int: Double] = [:]
    private(set) var isClosed = false

    /// Before the party joins, or the first `joined` is missed.
    init(party: WatchParty, component: Factory) {
        self.party = party
        // Both come from the voice queue; the main queue keeps their order, which a task for each would not.
        chat = component(
            { [weak party] signal, seat in
                DispatchQueue.main.async { MainActor.assumeIsolated { party?.send(signal: signal, to: seat) } }
            },
            { [weak party] in
                await party?.relay().map { VoiceRelay(urls: $0.urls, username: $0.username, credential: $0.credential, expires: $0.expires) }
            },
            { decibels in
                DispatchQueue.main.async { MainActor.assumeIsolated { PlayerModel.shared.duck(by: decibels) } }
            })
        for output in Self.outputs { chat.setOutput(output.id, isHeadphones: output.isHeadphones) }
        party.onVoice = { [weak self] in self?.pass($0) }
        follow()
    }

    /// Unchanged: whether it is the same person as before is for the component to find out.
    private func pass(_ event: WatchVoiceEvent) {
        switch event {
        case .joined(let others):
            volumes = [:]
            chat.joined(others: others)
        case .personJoined(let seat):
            volumes[seat] = nil
            chat.personJoined(seat)
        case .personLeft(let seat):
            volumes[seat] = nil
            chat.personLeft(seat)
        case .roomLost: chat.roomLost()
        case .signal(let signal, let seat): chat.receive(signal, from: seat)
        }
    }

    /// Shuts the microphone and ends every connection. `roomLost` does not: it means that the line may come back.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        party?.onVoice = nil
        chat.close()
    }

    /// Settings go to the component, and the switch of the microphone to the others, whenever one of them changes.
    private func follow() {
        guard !isClosed else { return }
        withObservationTracking {
            let ducking = VoiceDucking(rawValue: Self.ducking.rawValue) ?? .light
            if chat.ducking != ducking { chat.ducking = ducking }
            let microphone = Self.microphoneID
            if chat.microphoneID != microphone { chat.microphoneID = microphone }
            // Not in the interface: for finding out by ear which of the two sounds better.
            let gain = Self.settings.bool("automaticGain", default: true)
            if chat.automaticGain != gain { chat.automaticGain = gain }
            let muted = chat.microphone != .on
            if let party, party.muted != muted { party.muted = muted }
        } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
    }

    // MARK: For the views

    /// By seat, without this member.
    var people: [Int: Person] {
        var people: [Int: Person] = [:]
        for (seat, person) in chat.people {
            let link: Link = switch person.link {
            case .connecting: .connecting
            case .connected: .connected
            case .unreachable: .unreachable
            }
            people[seat] = Person(link: link, isSpeaking: person.isSpeaking, volume: volumes[seat] ?? person.volume)
        }
        return people
    }

    var microphone: Microphone {
        switch chat.microphone {
        case .off: .off
        case .asking: .asking
        case .on: .on
        case .denied: .denied
        case .failed: .failed
        }
    }

    /// This member is speaking.
    var isSpeaking: Bool { chat.isSpeaking }

    /// "“AirPods” 是耳机吗？" From the press of the microphone on, over a device macOS cannot tell and nobody answered for.
    var asksAboutOutput: Device? {
        guard [.on, .asking].contains(chat.microphone), let output = chat.unsureOutput else { return nil }
        return Device(id: output.id, name: output.name)
    }

    func toggleMicrophone() { chat.setMicrophone(![.on, .asking].contains(chat.microphone)) }

    /// Back to off from a refused or broken microphone, so that the card about it goes away.
    func dismissProblem() {
        if [.denied, .failed].contains(chat.microphone) { chat.setMicrophone(false) }
    }

    func answerOutput(isHeadphones: Bool) {
        guard let output = chat.unsureOutput else { return }
        Self.outputs = Self.outputs.filter { $0.id != output.id } + [Output(id: output.id, name: output.name, isHeadphones: isHeadphones)]
        chat.setOutput(output.id, isHeadphones: isHeadphones)
    }

    func setVolume(_ volume: Double, for seat: Int) {
        let volume = min(max(volume, 0), 2)
        volumes[seat] = volume
        chat.setVolume(volume, for: seat)
    }

    // MARK: Settings, also while in no room

    private static let settings = PluginSettings(pluginId: TogetherRoom.pluginID)

    static var ducking: Ducking {
        get { settings.string("ducking").flatMap(Ducking.init) ?? .light }
        set { settings.set("ducking", newValue.rawValue) }
    }

    /// nil = automatic. A device that is not among `microphones()` counts as nil.
    static var microphoneID: String? {
        get { settings.string("microphone").flatMap { $0.isEmpty ? nil : $0 } }
        set { settings.set("microphone", newValue) }
    }

    static func microphones() -> [Device] { VoiceChat.microphones().map { Device(id: $0.id, name: $0.name) } }

    /// Every answer to "是耳机吗？" so far. Devices belong to this Mac: `SettingsBackup` takes only `SettingKey` along.
    private(set) static var outputs: [Output] {
        get { settings.string("outputs").flatMap { try? JSONDecoder().decode([Output].self, from: Data($0.utf8)) } ?? [] }
        set { settings.set("outputs", (try? JSONEncoder().encode(newValue)).map { String(decoding: $0, as: UTF8.self) }) }
    }

    static func setOutput(_ id: String, isHeadphones: Bool) {
        outputs = outputs.map { $0.id == id ? Output(id: id, name: $0.name, isHeadphones: isHeadphones) : $0 }
        TogetherRoom.shared.voice?.chat.setOutput(id, isHeadphones: isHeadphones)
    }
}
