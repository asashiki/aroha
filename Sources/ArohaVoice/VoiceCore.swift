import Foundation

/// Everything behind `VoiceChat`, on a queue of its own: calls into WebRTC can block for a second.
actor VoiceCore {
    struct Outside: Sendable {
        var stunServers: [String]
        var check: VoiceCheckAudio?
        var devices: @Sendable () -> AudioSnapshot = { AudioRouteReader.read() }
        var send: @Sendable (_ signal: String, _ seat: Int) -> Void
        var relay: @Sendable () async -> VoiceRelay?
        var duck: @Sendable (_ decibels: Double) -> Void
    }

    struct Snapshot: Equatable, Sendable {
        var people: [Int: VoiceChat.Person] = [:]
        var microphone = VoiceChat.Microphone.off
        var isSpeaking = false
        var unsureOutput: VoiceDevice?
    }

    enum Interruption: Sendable { case began, ended, reset }

    /// Someone who is heard.
    private struct Voice {
        var connection: VoiceMesh.Connection?
        /// A newer connection that has not brought any sound yet, and how long to wait for it.
        var next: (connection: VoiceMesh.Connection, until: Double)?
        let ear: VoiceEar
    }

    /// Seconds.
    private enum Wait {
        static let relay = 5.0
        static let pulse = 0.02
        /// For the first sound through a connection that replaces another. An app that sends nothing while it is muted
        /// brings none, and the mesh closes the older one after 2 s.
        static let handover = 1.5
    }

    private nonisolated let queue = DispatchSerialQueue(label: "aroha.voice", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let outside: Outside
    private let publish: @Sendable (Snapshot) -> Void
    private var isClosed = false

    private var mesh = VoiceMesh(id: UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased())
    private var peers: [VoiceMesh.Connection: VoicePeer] = [:]
    /// By instance id: a person keeps it when the seat or the connection changes.
    private var voices: [String: Voice] = [:]
    private var volumes: [String: Double] = [:]
    /// Set for a seat before it was known who sits there.
    private var seatVolumes: [Int: Double] = [:]
    private var relayRequest = 0
    private var relayTask: Task<Void, Never>?

    /// Made with the first connection.
    private(set) var audio: VoiceAudio?
    private var routeWatcher: AudioRouteWatcher?
    #if os(iOS)
    private var interruptionWatcher: InterruptionWatcher?
    #endif
    private var isInterrupted = false
    private var microphone = VoiceChat.Microphone.off
    private var isAsking = false
    private var chosenMicrophone: String?
    private var automaticGain = true
    private var devices = AudioSnapshot(output: nil, inputs: [], defaultInput: nil)
    /// The user's answers, by output.
    private var headphones: [String: Bool] = [:]
    /// Follows from the four above.
    private var route = VoiceRoute(processing: true)

    private var ducker = Ducker()
    private var decibels = 0.0
    private var published = Snapshot()
    private var alarm: (at: Double, work: DispatchWorkItem)?
    /// Runs while somebody is heard or the film is still coming back.
    private var pulse: (any DispatchSourceTimer)?

    init(outside: Outside, publish: @escaping @Sendable (Snapshot) -> Void) {
        self.outside = outside
        self.publish = publish
    }

    /// In the order of the calls. Nothing runs after `close`.
    nonisolated func run(_ work: @escaping @Sendable (isolated VoiceCore) -> Void) {
        queue.async {
            self.assumeIsolated { core in
                if !core.isClosed { work(core) }
            }
        }
    }

    /// Goes on during sleep, as the other people's clocks do.
    private static var now: Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

    // MARK: Room

    func handle(_ event: VoiceMesh.Event) {
        switch event {
        case .joined, .roomLost: seatVolumes = [:]
        case .personJoined(let seat), .personLeft(let seat): seatVolumes[seat] = nil
        default: break
        }
        for effect in mesh.handle(event, at: Self.now, wallClock: Date()) { perform(effect) }
        refresh()
    }

    func receive(_ text: String, from seat: Int) {
        if let signal = VoiceSignal(text: text) { handle(.signal(signal, from: seat)) }
    }

    private func perform(_ effect: VoiceMesh.Effect) {
        switch effect {
        case .send(let signal, let seat): outside.send(signal.text, seat)
        case .open(let connection, let offer, let relay): open(connection, offer: offer, relay: relay)
        case .accept(let connection, let answer): peers[connection]?.accept(answer: answer)
        case .add(let connection, let candidates): peers[connection]?.add(candidates)
        case .close(let connection): close(connection)
        case .requestRelay: requestRelay()
        }
    }

    private func open(_ connection: VoiceMesh.Connection, offer: String?, relay: VoiceRelay?) {
        let audio = audio ?? VoiceAudio(check: outside.check)
        self.audio = audio
        let peer = VoicePeer(factory: audio.factory, stunServers: outside.stunServers, relay: relay, check: outside.check, queue: queue) { [weak self] event in
            self?.run { core in
                // News of a closed connection.
                guard core.peers[connection] != nil else { return }
                switch event {
                case .described(let sdp): core.handle(.described(connection, sdp: sdp))
                case .found(let candidate): core.handle(.candidates(connection, [candidate]))
                case .transport(let transport): core.handle(.transport(connection, transport))
                }
            }
        }
        peers[connection] = peer
        peer.start(offer: offer, microphone: audio.microphone)
    }

    private func close(_ connection: VoiceMesh.Connection) {
        peers.removeValue(forKey: connection)?.close()
        for (id, voice) in voices {
            if voice.connection == connection { voices[id]?.connection = nil }
            if voice.next?.connection == connection { voices[id]?.next = nil }
        }
    }

    /// Of two connections to one person exactly one is heard: the older, until sound comes through the newer. The older
    /// goes on sending, since the other side may still be listening to it.
    private func hear(_ connection: VoiceMesh.Connection) {
        guard let peer = peers[connection], let id = mesh.person(of: connection) else { return }
        let voice = voices[id] ?? Voice(ear: VoiceEar(received: outside.check?.received))
        guard voice.connection != connection else { return }
        if let old = voice.connection.flatMap({ peers[$0] }) {
            if old.isConnected {
                guard let next = voice.next, next.connection == connection else {
                    peer.waitForSound()
                    voices[id]?.next = (connection, Self.now + Wait.handover)
                    return
                }
                if !peer.hasSound, Self.now < next.until { return }
            }
            old.silence()
        }
        voices[id] = Voice(connection: connection, ear: voice.ear)
        if let seat = mesh.seat(of: connection) { voice.ear.seat = seat }
        peer.play(into: voice.ear, volume: volumes[id] ?? 1)
    }

    private func requestRelay() {
        relayRequest += 1
        let request = relayRequest
        queue.asyncAfter(deadline: .now() + Wait.relay) { [weak self] in
            self?.run { $0.relayAnswered(request, nil) }
        }
        relayTask?.cancel()
        relayTask = Task { [weak self, relay = outside.relay] in
            // Closed before this had its turn.
            if Task.isCancelled { return }
            let answer = await relay()
            self?.run { $0.relayAnswered(request, answer) }
        }
    }

    private func relayAnswered(_ request: Int, _ answer: VoiceRelay?) {
        // The first answer counts. A relay that comes too late is still good to have.
        if request == relayRequest {
            relayRequest += 1
        } else if answer == nil {
            return
        }
        handle(.relay(answer))
    }

    // MARK: Microphone

    func setMicrophone(_ on: Bool) {
        guard on else {
            microphone = .off
            return refresh()
        }
        guard microphone != .on else { return }
        if isAsking {
            microphone = .asking
            return refresh()
        }
        switch outside.check == nil ? MicrophonePermission.current : .unasked {
        case .granted: microphone = .on
        case .refused: microphone = .denied
        case .unasked:
            microphone = .asking
            isAsking = true
            Task { [weak self, permission = outside.check?.permission] in
                let granted = if let permission { await permission() } else { await MicrophonePermission.ask() }
                self?.run { $0.permissionAnswered(granted) }
            }
        }
        refresh()
    }

    private func permissionAnswered(_ granted: Bool) {
        isAsking = false
        // Switched off while the question was open.
        guard microphone == .asking else { return }
        microphone = granted ? .on : .denied
        refresh()
    }

    func chooseMicrophone(_ id: String?) {
        chosenMicrophone = id
        decideRoute()
        refresh()
    }

    func setAutomaticGain(_ on: Bool) {
        automaticGain = on
        refresh()
    }

    var isCapturing: Bool { audio?.isRecording ?? false }
    /// Zero without `check`.
    var enginesBuilt: Int { audio?.check?.enginesBuilt ?? 0 }
    /// Apple's voice processing, as WebRTC was last told.
    var isProcessing: Bool { audio?.isProcessing ?? false }

    private var isAnyoneThere: Bool { voices.values.contains { $0.connection != nil } }

    /// Opens the microphone while it is on and somebody can hear it.
    private func switchMicrophone() {
        guard let audio, !isInterrupted else { return }
        let isNeeded = isAnyoneThere
        guard microphone == .on, isNeeded else {
            if audio.microphone != nil {
                for peer in peers.values { peer.setMicrophone(nil) }
            }
            _ = audio.toggle.update(nil, isNeeded: isNeeded)
            return
        }
        // The watcher tells of a change a little late.
        if audio.toggle.setting == nil {
            audio.prepareRecording()
            readDevices()
        }
        let wanted = AudioSwitch.Setting(processing: route.processing, gain: route.processing && automaticGain,
                                         inputUID: route.inputUID, outputUID: devices.output?.uid)
        follow(audio) { $0.update(wanted, isNeeded: true) }
    }

    /// What is sent and shown follows what became of the microphone.
    private func follow(_ audio: VoiceAudio, _ work: (AudioSwitch) -> Bool) {
        let wasOpen = audio.microphone != nil
        if !work(audio.toggle) { microphone = .failed }
        guard wasOpen != (audio.microphone != nil) else { return }
        for peer in peers.values { peer.setMicrophone(audio.microphone) }
    }

    // MARK: Devices

    /// Before anything else.
    func watchDevices() {
        if outside.check == nil {
            routeWatcher = AudioRouteWatcher(queue: queue) { [weak self] in self?.run { $0.devicesChanged() } }
            #if os(iOS)
            interruptionWatcher = InterruptionWatcher(queue: queue) { [weak self] event in self?.run { $0.interrupted(event) } }
            #endif
        }
        readDevices()
        refresh()
    }

    /// The user's answer for an output that macOS cannot tell apart.
    func setOutput(_ id: String, isHeadphones: Bool) {
        headphones[id] = isHeadphones
        decideRoute()
        refresh()
    }

    private func readDevices() {
        devices = outside.devices()
        decideRoute()
    }

    private func decideRoute() {
        route = VoiceRoute.decide(output: devices.output, inputs: devices.inputs, defaultInput: devices.defaultInput,
                                  chosen: chosenMicrophone, headphones: headphones)
    }

    func devicesChanged() {
        readDevices()
        refresh()
        audio?.toggle.selectInputAgain()
    }

    /// A phone call and the like. What is built meanwhile fails, or takes the sound back from it.
    func interrupted(_ event: Interruption) {
        if event == .began { return isInterrupted = true }
        guard isInterrupted || event == .reset else { return }
        isInterrupted = false
        refresh()
        if let audio { follow(audio) { $0.restart() } }
        beat()
    }

    // MARK: Volume

    func setVolume(_ volume: Double, for seat: Int) {
        let volume = min(max(volume, 0), 2)
        if let id = mesh.person(at: seat) {
            setVolume(volume, ofPerson: id)
        } else if mesh.people[seat] != nil {
            seatVolumes[seat] = volume
        }
        refresh()
    }

    private func setVolume(_ volume: Double, ofPerson id: String) {
        volumes[id] = volume == 1 ? nil : volume
        if let connection = voices[id]?.connection { peers[connection]?.setVolume(volume) }
    }

    func setDucking(_ ducking: VoiceDucking) {
        ducker.strength = ducking
        beat()
    }

    // MARK: State

    /// After every event: brings everything in line with who is there.
    private func refresh() {
        for connection in peers.keys where mesh.isHeard(connection) { hear(connection) }
        for (seat, volume) in seatVolumes {
            guard let id = mesh.person(at: seat) else { continue }
            seatVolumes[seat] = nil
            setVolume(volume, ofPerson: id)
        }
        for (id, voice) in voices {
            if let connection = voice.connection {
                if let seat = mesh.seat(of: connection) { voice.ear.seat = seat }
            } else {
                voices[id] = nil
            }
        }
        switchMicrophone()
        setAlarm()
        beat()
    }

    private func setAlarm() {
        let next = mesh.nextDeadline
        guard next != alarm?.at else { return }
        alarm?.work.cancel()
        alarm = nil
        guard let next else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.run { core in
                core.alarm = nil
                core.handle(.tick)
            }
        }
        alarm = (next, work)
        // Wall time also passes during sleep.
        queue.asyncAfter(wallDeadline: .now() + max(0, next - Self.now), execute: work)
    }

    /// Who is talking, and what that means for the film.
    private func beat() {
        let now = Self.now
        var snapshot = Snapshot(microphone: microphone, unsureOutput: route.unsure)
        var isSpeaking = false, isSustained = false
        var talking: Set<String> = []
        for (id, voice) in voices {
            let talk = voice.ear.talk
            if talk.isSpeaking { talking.insert(id) }
            // Nobody turns the film down for a voice they have silenced.
            guard volumes[id] != 0 else { continue }
            isSpeaking = isSpeaking || talk.isSpeaking
            isSustained = isSustained || talk.isSustained
        }
        ducker.update(sustained: isSustained, speaking: isSpeaking, at: now)
        let gain = ducker.gain(at: now)
        if gain != decibels {
            decibels = gain
            outside.duck(gain)
        }

        for (seat, link) in mesh.people {
            let id = mesh.person(at: seat)
            snapshot.people[seat] = VoiceChat.Person(link: link, isSpeaking: id.map(talking.contains) ?? false,
                                                     volume: id.flatMap { volumes[$0] } ?? seatVolumes[seat] ?? 1)
        }
        if let audio, audio.microphone != nil { snapshot.isSpeaking = audio.myEar.talk.isSpeaking }
        if snapshot != published {
            published = snapshot
            publish(snapshot)
        }
        setPulse(isAnyoneThere || !ducker.isSettled(at: now))
    }

    /// The one that is heard. Nil without one.
    func connection(at seat: Int) -> VoiceMesh.Connection? { mesh.person(at: seat).flatMap { voices[$0]?.connection } }

    /// Empty when nobody is heard there.
    func statistics(of seat: Int) async -> [String: Double] {
        guard let connection = connection(at: seat), let peer = peers[connection] else { return [:] }
        return await withCheckedContinuation { result in peer.readStatistics { result.resume(returning: $0) } }
    }

    private func setPulse(_ on: Bool) {
        guard on != (pulse != nil) else { return }
        pulse?.cancel()
        pulse = nil
        guard on else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Wait.pulse, repeating: Wait.pulse, leeway: .milliseconds(4))
        timer.setEventHandler { [weak self] in
            self?.assumeIsolated { core in
                if core.isClosed { return }
                if let audio = core.audio, !core.isInterrupted { core.follow(audio) { $0.watch(lastFetch: audio.fetchedAt) } }
                for voice in core.voices.values { if let next = voice.next { core.hear(next.connection) } }
                core.beat()
            }
        }
        timer.activate()
        pulse = timer
    }

    func close() {
        isClosed = true
        alarm?.work.cancel()
        alarm = nil
        pulse?.cancel()
        pulse = nil
        relayTask?.cancel()
        relayTask = nil
        routeWatcher?.stop()
        routeWatcher = nil
        #if os(iOS)
        interruptionWatcher = nil
        #endif
        for peer in peers.values { peer.close() }
        peers = [:]
        voices = [:]
        audio?.shutDown()
        audio = nil
        outside.duck(0)
    }
}
