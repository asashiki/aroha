import Foundation
#if os(macOS)
import CoreAudio
#else
import AVFAudio
#endif

/// A microphone the user can pick. `id` is the CoreAudio UID (the port UID on iOS).
public struct VoiceDevice: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
}

struct AudioDevice: Equatable, Sendable {
    enum Transport: Equatable, Sendable { case builtIn, bluetooth, usb, hdmi, airPlay, virtual, aggregate, other }
    /// Of the output streams; of the input streams for a device that only records.
    enum Terminal: Equatable, Sendable { case headphones, speaker, microphone, unknown }

    var uid: String
    var name: String
    var transport: Transport
    var terminal: Terminal
    var hasInput: Bool
    var hasOutput: Bool
}

struct VoiceRoute: Equatable {
    /// Apple's voice processing on (speakers) or gone entirely (headphones).
    var processing: Bool
    var inputUID: String?   // nil = system default
    /// The output, while only the user can say whether it is headphones and has not yet.
    var unsure: VoiceDevice?

    /// `headphones` holds the user's answers by output UID.
    static func decide(output: AudioDevice?, inputs: [AudioDevice], defaultInput: String?, chosen: String?,
                       headphones: [String: Bool]) -> VoiceRoute {
        var route = VoiceRoute(processing: true,
                               inputUID: input(output: output, inputs: inputs, defaultInput: defaultInput, chosen: chosen))
        guard let output else { return route }
        switch output.transport {
        case .bluetooth:
            // macOS reports every Bluetooth output as headphones, loudspeakers included.
            if let answer = headphones[output.uid] {
                route.processing = !answer
            } else {
                route.unsure = VoiceDevice(id: output.uid, name: output.name)
            }
        // A virtual or aggregate device may end in loudspeakers whatever its streams claim.
        case .virtual, .aggregate:
            break
        default:
            route.processing = output.terminal != .headphones
        }
        return route
    }

    private static func input(output: AudioDevice?, inputs: [AudioDevice],
                              defaultInput: String?, chosen: String?) -> String? {
        if let chosen, inputs.contains(where: { $0.uid == chosen && $0.hasInput }) { return chosen }
        // Recording from a Bluetooth headset drops its playback to call quality.
        guard output?.transport == .bluetooth
                || inputs.contains(where: { $0.uid == defaultInput && $0.transport == .bluetooth })
        else { return nil }
        // The headphone jack's microphone is built in as well, so the real microphone goes first.
        let builtIn = inputs.filter { $0.transport == .builtIn && $0.hasInput }
        return (builtIn.first { $0.terminal == .microphone } ?? builtIn.first)?.uid
    }
}

/// What the system has right now, in the shape `VoiceRoute.decide` takes.
struct AudioSnapshot: Equatable, Sendable {
    var output: AudioDevice?
    var inputs: [AudioDevice]
    var defaultInput: String?
}

#if os(macOS)

extension AudioDevice.Transport {
    init(code: UInt32) {
        switch code {
        case kAudioDeviceTransportTypeBuiltIn: self = .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: self = .bluetooth
        case kAudioDeviceTransportTypeUSB: self = .usb
        case kAudioDeviceTransportTypeHDMI: self = .hdmi
        case kAudioDeviceTransportTypeAirPlay: self = .airPlay
        case kAudioDeviceTransportTypeVirtual: self = .virtual
        case kAudioDeviceTransportTypeAggregate: self = .aggregate
        default: self = .other
        }
    }
}

extension AudioDevice.Terminal {
    /// `code` is a stream terminal type: CoreAudio's four characters, or a raw USB Audio Class
    /// code (IOAudioTypes.h), which USB devices report.
    init(code: UInt32) {
        switch code {
        // USB headphones 0x0302, headset 0x0402. The neighbouring codes are loudspeakers.
        case kAudioStreamTerminalTypeHeadphones, 0x0302, 0x0402: self = .headphones
        case kAudioStreamTerminalTypeSpeaker, 0x0301, 0x0304, 0x0305, 0x0306: self = .speaker
        case kAudioStreamTerminalTypeMicrophone, 0x0201: self = .microphone
        default: self = .unknown
        }
    }
}

/// A device's properties as CoreAudio reports them.
struct AudioDeviceProperties: Equatable, Sendable {
    var uid: String
    var name: String
    var transport: UInt32?
    var inputTerminals: [UInt32?]   // one per stream
    var outputTerminals: [UInt32]
    var dataSource: UInt32?         // of the output

    /// Whether WebRTC lists this as a microphone (`IsInputDevice` in its audio_device_utils_mac.cc).
    /// Asked for any other device, it silently records the system default instead.
    var isMicrophone: Bool {
        if let transport, [kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeVirtual,
                           kAudioDeviceTransportTypeUnknown].contains(transport) { return false }
        // A terminal type that cannot be read counts as known.
        return inputTerminals.contains { $0 != kAudioStreamTerminalTypeUnknown }
            || (!inputTerminals.isEmpty && outputTerminals.isEmpty)
    }
}

extension AudioDevice {
    init(_ properties: AudioDeviceProperties) {
        let transport = Transport(code: properties.transport ?? kAudioDeviceTransportTypeUnknown)
        let hasOutput = !properties.outputTerminals.isEmpty
        let codes = hasOutput ? properties.outputTerminals : properties.inputTerminals.map { $0 ?? 0 }
        var terminal = codes.first.map(Terminal.init(code:)) ?? .unknown
        // One loudspeaker stream is enough for an echo.
        if terminal == .headphones, !codes.allSatisfy({ Terminal(code: $0) == .headphones }) { terminal = .unknown }
        // Some Macs keep one built-in device and switch its source when the jack is used.
        // 'hdpn' is kIOAudioOutputPortSubTypeHeadphones, not the stream type 'hdph'.
        if transport == .builtIn, properties.dataSource == 0x6864_706E { terminal = .headphones }
        self.init(uid: properties.uid, name: properties.name, transport: transport, terminal: terminal,
                  hasInput: properties.isMicrophone, hasOutput: hasOutput)
    }
}

enum AudioRouteReader {
    static func read() -> AudioSnapshot {
        let defaultOutput = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
        let defaultInput = defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
        var snapshot = AudioSnapshot(output: nil, inputs: [], defaultInput: nil)
        for id in deviceIDs() {
            guard let properties = properties(of: id) else { continue }
            let device = AudioDevice(properties)
            if id == defaultOutput { snapshot.output = device }
            if id == defaultInput { snapshot.defaultInput = device.uid }
            if device.hasInput { snapshot.inputs.append(device) }
        }
        return snapshot
    }

    static func microphones() -> [VoiceDevice] {
        deviceIDs().compactMap { id in
            let input = kAudioObjectPropertyScopeInput
            guard let properties = properties(of: id), properties.isMicrophone,
                  number(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, input) != 0,
                  number(id, kAudioDevicePropertyIsHidden) != 1,
                  // The system's own stand-in while this process runs voice processing.
                  !properties.uid.hasPrefix("CADefaultDeviceAggregate")
            else { return nil }
            return VoiceDevice(id: properties.uid, name: properties.name)
        }
    }

    static func deviceIDs() -> [AudioDeviceID] {
        ids(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
    }

    /// nil when the device went away while being read.
    static func properties(of id: AudioDeviceID) -> AudioDeviceProperties? {
        guard let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
        func terminals(_ scope: AudioObjectPropertyScope) -> [UInt32?] {
            ids(id, kAudioDevicePropertyStreams, scope).map { number($0, kAudioStreamPropertyTerminalType) }
        }
        return AudioDeviceProperties(
            uid: uid,
            name: string(id, kAudioObjectPropertyName) ?? uid,
            transport: number(id, kAudioDevicePropertyTransportType),
            inputTerminals: terminals(kAudioObjectPropertyScopeInput),
            outputTerminals: terminals(kAudioObjectPropertyScopeOutput).map { $0 ?? 0 },
            dataSource: number(id, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput))
    }

    static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        let id = number(AudioObjectID(kAudioObjectSystemObject), selector)
        return id == kAudioObjectUnknown ? nil : id
    }

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                               _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32? {
        var address = address(selector, scope)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func ids(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                            _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        let stride = MemoryLayout<AudioObjectID>.stride
        return [AudioObjectID](unsafeUninitializedCapacity: Int(size) / stride) { buffer, count in
            let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, buffer.baseAddress!)
            count = status == noErr ? Int(size) / stride : 0
        }
    }

    private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

/// Calls `onChange` on `queue`, 0.2 s after the last change of the default devices, the device list
/// or the current output's data source.
final class AudioRouteWatcher: @unchecked Sendable {
    private typealias Listener = (object: AudioObjectID, address: AudioObjectPropertyAddress)

    private let queue: DispatchQueue
    private let onChange: @Sendable () -> Void
    private let lock = NSLock()
    // Guarded by `lock`.
    private var stopped = false
    private var listeners: [Listener] = []
    private var dataSource: Listener?
    private var pending: DispatchWorkItem?

    // The block variant of these listeners cannot be removed from Swift: every bridging makes a new
    // block, and removal reports success while the old one keeps firing. A function pointer can.
    // It gets a number rather than a pointer, so a late notification cannot reach a freed watcher.
    private var token = 0
    private static let registryLock = NSLock()
    nonisolated(unsafe) private static let registry = NSMapTable<NSNumber, AudioRouteWatcher>.strongToWeakObjects()
    nonisolated(unsafe) private static var lastToken = 0

    private static let listener: AudioObjectPropertyListenerProc = { _, _, _, client in
        let token = NSNumber(value: Int(bitPattern: client))
        registryLock.lock()
        let watcher = registry.object(forKey: token)
        registryLock.unlock()
        // Hop off CoreAudio's thread before taking `lock`, which is held while listeners are removed.
        watcher?.queue.async { watcher?.schedule() }
        return noErr
    }

    init(queue: DispatchQueue, onChange: @escaping @Sendable () -> Void) {
        self.queue = queue
        self.onChange = onChange
        Self.registryLock.lock()
        Self.lastToken += 1
        token = Self.lastToken
        Self.registry.setObject(self, forKey: NSNumber(value: token))
        Self.registryLock.unlock()
        lock.lock()
        defer { lock.unlock() }
        for selector in [kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyDefaultInputDevice,
                         kAudioHardwarePropertyDevices] {
            if let listener = add(AudioObjectID(kAudioObjectSystemObject), AudioRouteReader.address(selector)) {
                listeners.append(listener)
            }
        }
        followOutput()
    }

    deinit { stop() }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        stopped = true
        pending?.cancel()
        pending = nil
        listeners.forEach(remove)
        listeners = []
        dataSource.map(remove)
        dataSource = nil
        Self.registryLock.lock()
        Self.registry.removeObject(forKey: NSNumber(value: token))
        Self.registryLock.unlock()
    }

    private func schedule() {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.fire() }
        pending = work
        queue.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    private func fire() {
        lock.lock()
        let running = !stopped
        if running { followOutput() }
        lock.unlock()
        if running { onChange() }
    }

    private func followOutput() {
        let output = AudioRouteReader.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
        guard output != dataSource?.object else { return }
        dataSource.map(remove)
        dataSource = output.flatMap {
            add($0, AudioRouteReader.address(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput))
        }
    }

    private var client: UnsafeMutableRawPointer? { UnsafeMutableRawPointer(bitPattern: token) }

    private func add(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Listener? {
        var address = address
        guard AudioObjectAddPropertyListener(object, &address, Self.listener, client) == noErr else { return nil }
        return (object, address)
    }

    private func remove(_ listener: Listener) {
        var address = listener.address
        // Fails harmlessly for a device that is already gone.
        AudioObjectRemovePropertyListener(listener.object, &address, Self.listener, client)
    }
}

#else

enum AudioRouteReader {
    static func read() -> AudioSnapshot {
        let session = AVAudioSession.sharedInstance()
        let route = session.currentRoute
        var output = route.outputs.first.map { device($0, input: false) }
        // One loudspeaker among several outputs is enough for an echo.
        if route.outputs.contains(where: { $0.portType != .headphones }), output?.terminal == .headphones {
            output?.terminal = .unknown
        }
        return AudioSnapshot(output: output,
                             inputs: (session.availableInputs ?? route.inputs).map { device($0, input: true) },
                             defaultInput: route.inputs.first.map(id(of:)))
    }

    static func microphones() -> [VoiceDevice] {
        (AVAudioSession.sharedInstance().availableInputs ?? []).map { VoiceDevice(id: id(of: $0), name: $0.portName) }
    }

    /// Bluetooth headphones are one device to the user, and two to the system: one that plays well, and one for calls. An
    /// answer about one counts for both, or each would bring back the question, and the other one.
    static func id(of port: AVAudioSessionPortDescription) -> String {
        for end in ["-tacl", "-tsco"] where port.uid.hasSuffix(end) { return String(port.uid.dropLast(end.count)) }
        return port.uid
    }

    private static func device(_ port: AVAudioSessionPortDescription, input: Bool) -> AudioDevice {
        let transport: AudioDevice.Transport = switch port.portType {
        case .builtInMic, .builtInSpeaker, .builtInReceiver, .headphones, .headsetMic: .builtIn
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: .bluetooth
        case .usbAudio: .usb
        case .HDMI: .hdmi
        case .airPlay: .airPlay
        case .virtual: .virtual
        default: .other
        }
        let terminal: AudioDevice.Terminal = switch port.portType {
        case .headphones: .headphones
        case .builtInSpeaker, .builtInReceiver: .speaker
        case .builtInMic: .microphone
        default: .unknown
        }
        return AudioDevice(uid: id(of: port), name: port.portName, transport: transport, terminal: terminal,
                           hasInput: input, hasOutput: !input)
    }
}

/// Calls `onChange` on `queue`, 0.2 s after the last route change.
final class AudioRouteWatcher: @unchecked Sendable {
    private let queue: DispatchQueue
    private let onChange: @Sendable () -> Void
    private let lock = NSLock()
    // Guarded by `lock`.
    private var observer: (any NSObjectProtocol)?     // nil once stopped
    private var pending: DispatchWorkItem?

    init(queue: DispatchQueue, onChange: @escaping @Sendable () -> Void) {
        self.queue = queue
        self.onChange = onChange
        lock.lock()
        defer { lock.unlock() }
        observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
        ) { [weak self] _ in self?.changed() }
    }

    deinit { stop() }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        pending?.cancel()
        pending = nil
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
    }

    private func changed() {
        lock.lock()
        defer { lock.unlock() }
        guard observer != nil else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.fire() }
        pending = work
        queue.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    private func fire() {
        lock.lock()
        let running = observer != nil
        lock.unlock()
        if running { onChange() }
    }
}

#endif
