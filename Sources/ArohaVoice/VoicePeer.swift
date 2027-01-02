import Foundation
@preconcurrency import LiveKitWebRTC

/// One attempt to reach one person: a connection that is described once and never negotiated again.
///
/// Used on the voice queue. WebRTC calls the delegate on a thread of its own, which only passes the news on.
final class VoicePeer: NSObject, LKRTCPeerConnectionDelegate, @unchecked Sendable {
    enum Event: Sendable {
        /// My offer or answer, with the candidates found so far.
        case described(String)
        case found(VoiceSignal.Candidate)
        case transport(VoiceMesh.Transport)
    }

    /// Seconds. Candidates that are found later are sent on their own.
    private static let gathering = 0.7

    private let queue: DispatchQueue
    private let isLoopbackOnly: Bool
    private let report: @Sendable (Event) -> Void
    /// Nil once closed.
    private var connection: LKRTCPeerConnection?
    private var transceiver: LKRTCRtpTransceiver?
    /// The object has to stay: it takes its listeners along when it goes.
    private var remoteTrack: LKRTCAudioTrack?
    private var microphone: LKRTCAudioTrack?
    private var ear: VoiceEar?
    private var firstSound: FirstSound?
    private var isDescribed = false
    /// WebRTC knows no limit, and goes through all of them for every new one.
    private var candidatesLeft = 100
    /// Their candidates that came before their description was in place. Nil from then on.
    private var early: [VoiceSignal.Candidate]? = []
    private(set) var isConnected = false
    private var usesRelay = false

    init(factory: LKRTCPeerConnectionFactory, stunServers: [String], relay: VoiceRelay?, check: VoiceCheckAudio?,
         queue: DispatchQueue, report: @escaping @Sendable (Event) -> Void) {
        self.queue = queue
        self.report = report
        isLoopbackOnly = check != nil
        super.init()
        let configuration = LKRTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        configuration.bundlePolicy = .maxBundle
        configuration.rtcpMuxPolicy = .require
        configuration.tcpCandidatePolicy = .disabled
        configuration.continualGatheringPolicy = .gatherOnce
        if !stunServers.isEmpty { configuration.iceServers.append(LKRTCIceServer(urlStrings: stunServers)) }
        let direct = configuration.iceServers
        // WebRTC stops the app for a server without an address.
        if let relay, !relay.urls.isEmpty {
            configuration.iceServers.append(LKRTCIceServer(urlStrings: relay.urls, username: relay.username, credential: relay.credential))
        }
        if check?.relayOnly == true { configuration.iceTransportPolicy = .relay }
        connection = factory.peerConnection(with: configuration, constraints: Self.noConstraints, delegate: self)
        if connection == nil, relay != nil {
            // One address it does not like is enough for no connection at all.
            configuration.iceServers = direct
            connection = factory.peerConnection(with: configuration, constraints: Self.noConstraints, delegate: self)
        }
    }

    private static var noConstraints: LKRTCMediaConstraints {
        LKRTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
    }

    // MARK: Voice queue

    /// Answers the offer, or makes one.
    func start(offer: String?, microphone: LKRTCAudioTrack?) {
        self.microphone = microphone
        // A bad STUN address ends here.
        guard let connection else { return fail() }
        if let offer {
            guard let voice = Self.voice(in: offer, candidatesLeft: &candidatesLeft) else { return fail() }
            connection.setRemoteDescription(LKRTCSessionDescription(type: .offer, sdp: voice)) { [weak self] error in
                self?.next(error) { $0.answer() }
            }
        } else {
            let options = LKRTCRtpTransceiverInit()
            options.direction = .sendRecv
            adopt(connection.addTransceiver(of: .audio, init: options))
            connection.offer(for: Self.noConstraints) { [weak self] description, error in
                let sdp = description?.sdp ?? ""
                self?.next(error) { $0.describe(.offer, sdp) }
            }
        }
    }

    private func answer() {
        guard let connection else { return }
        adopt(connection.transceivers.first)
        // Without this the answer would say that I never speak.
        transceiver?.setDirection(.sendRecv, error: nil)
        takeEarlyCandidates()
        connection.answer(for: Self.noConstraints) { [weak self] description, error in
            let sdp = description?.sdp ?? ""
            self?.next(error) { $0.describe(.answer, sdp) }
        }
    }

    func accept(answer: String) {
        guard let voice = Self.voice(in: answer, candidatesLeft: &candidatesLeft) else { return fail() }
        connection?.setRemoteDescription(LKRTCSessionDescription(type: .answer, sdp: voice)) { [weak self] error in
            self?.next(error) { $0.takeEarlyCandidates() }
        }
    }

    func add(_ candidates: [VoiceSignal.Candidate]) {
        let accepted = candidates.prefix(candidatesLeft)
        candidatesLeft -= accepted.count
        if early != nil { early! += accepted } else { pass(on: accepted) }
    }

    private func pass(on candidates: some Sequence<VoiceSignal.Candidate>) {
        for candidate in candidates {
            // A candidate that makes no sense is one way less to connect, nothing more.
            connection?.add(LKRTCIceCandidate(sdp: candidate.sdp, sdpMLineIndex: Int32(candidate.line), sdpMid: candidate.mid)) { _ in }
        }
    }

    /// The numbers about the sound that arrives, under WebRTC's own names.
    func readStatistics(_ done: @escaping @Sendable ([String: Double]) -> Void) {
        guard let connection else { return done([:]) }
        connection.statistics { report in
            let sound = report.statistics.values.first { $0.type == "inbound-rtp" && $0.values["kind"] as? String == "audio" }
            done(sound?.values.compactMapValues { ($0 as? NSNumber)?.doubleValue } ?? [:])
        }
    }

    func setMicrophone(_ track: LKRTCAudioTrack?) {
        microphone = track
        transceiver?.sender.track = track
    }

    /// Until now the connection was silent, because an older one may still have been playing.
    func play(into ear: VoiceEar, volume: Double) {
        self.ear = ear
        remoteTrack?.add(ear)
        setVolume(volume)
        stopWaiting()
    }

    /// Without playing it.
    func waitForSound() {
        let sound = FirstSound()
        firstSound = sound
        remoteTrack?.add(sound)
    }

    /// Since `waitForSound`.
    var hasSound: Bool { firstSound?.isHeard ?? false }

    private func stopWaiting() {
        if let firstSound { remoteTrack?.remove(firstSound) }
        firstSound = nil
    }

    /// Goes on sending.
    func silence() {
        setVolume(0)
        // After that: what is played is always listened to as well.
        if let ear { remoteTrack?.remove(ear) }
        ear = nil
    }

    func setVolume(_ volume: Double) { remoteTrack?.source.volume = volume }

    func close() {
        connection?.delegate = nil
        connection?.close()
        // Again only after it.
        if let ear { remoteTrack?.remove(ear) }
        stopWaiting()
        connection = nil
        transceiver = nil
        remoteTrack = nil
        microphone = nil
        ear = nil
    }

    private func adopt(_ transceiver: LKRTCRtpTransceiver?) {
        guard let transceiver, let track = transceiver.receiver.track as? LKRTCAudioTrack else { return fail() }
        self.transceiver = transceiver
        remoteTrack = track
        track.source.volume = 0
        transceiver.sender.track = microphone
    }

    private func describe(_ type: LKRTCSdpType, _ sdp: String) {
        connection?.setLocalDescription(LKRTCSessionDescription(type: type, sdp: sdp)) { [weak self] error in
            self?.next(error) { peer in
                peer.queue.asyncAfter(deadline: .now() + Self.gathering) { [weak peer] in peer?.sendDescription() }
                if peer.connection?.iceGatheringState == .complete { peer.sendDescription() }
            }
        }
    }

    private func sendDescription() {
        guard !isDescribed, let sdp = connection?.localDescription?.sdp else { return }
        isDescribed = true
        report(.described(Self.inFullQuality(isLoopbackOnly ? Self.loopbackOnly(sdp) : sdp)))
    }

    private func takeEarlyCandidates() {
        let candidates = early ?? []
        early = nil
        pass(on: candidates)
    }

    private func fail() { report(.transport(.failed)) }

    /// Goes on with the work on the voice queue, unless the step before it failed or the connection was closed meanwhile.
    private func next(_ error: (any Error)?, _ work: @escaping @Sendable (VoicePeer) -> Void) {
        let failed = error != nil
        queue.async { [weak self] in
            guard let self, self.connection != nil else { return }
            if failed { self.fail() } else { work(self) }
        }
    }

    // MARK: Descriptions

    /// Their description without the candidates that are not usable or too many. Nil unless it has exactly one section,
    /// for sound: anything else is not from this module.
    static func voice(in sdp: String, candidatesLeft: inout Int) -> String? {
        var voice = "", sections = 0
        for row in sdp.split(whereSeparator: \.isNewline) {
            if row.utf8.first == UInt8(ascii: "m") {
                guard sections == 0, row.hasPrefix("m=audio ") else { return nil }
                sections = 1
            } else if row.hasPrefix("a=candidate") {
                guard candidatesLeft > 0, VoiceSignal.Candidate.isUsable(String(row.dropFirst(2))) else { continue }
                candidatesLeft -= 1
            }
            voice += row + "\r\n"
        }
        return sections == 1 ? inFullQuality(voice) : nil
    }

    /// Asks whoever reads it to send 64 kbit/s. WebRTC would take about half of that for one voice, and it sounds dull.
    /// Done to what is sent and to what arrives, so that it also works with a friend whose app does not ask.
    private static func inFullQuality(_ sdp: String) -> String {
        let rows = sdp.components(separatedBy: "\r\n")
        guard let opus = rows.first(where: { $0.hasPrefix("a=rtpmap:") && $0.contains(" opus/") }) else { return sdp }
        let format = "a=fmtp:" + opus.dropFirst("a=rtpmap:".count).prefix { $0 != " " } + " "
        return rows.map { $0.hasPrefix(format) && !$0.contains("maxaveragebitrate") ? $0 + ";maxaveragebitrate=64000" : $0 }
            .joined(separator: "\r\n")
    }

    private static func loopbackOnly(_ sdp: String) -> String {
        sdp.components(separatedBy: "\r\n").filter { !$0.hasPrefix("a=candidate:") || isLoopback($0) }.joined(separator: "\r\n")
    }

    private static func isLoopback(_ candidate: String) -> Bool {
        let fields = candidate.split(separator: " ")
        return fields.count > 4 && fields[4] == "127.0.0.1"
    }

    // MARK: WebRTC's thread

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didAdd rtpReceiver: LKRTCRtpReceiver, streams: [LKRTCMediaStream]) {
        // Before the first packet can arrive.
        (rtpReceiver.track as? LKRTCAudioTrack)?.source.volume = 0
    }

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didGenerate candidate: LKRTCIceCandidate) {
        guard !isLoopbackOnly || Self.isLoopback(candidate.sdp) else { return }
        let found = VoiceSignal.Candidate(mid: candidate.sdpMid ?? "", line: Int(candidate.sdpMLineIndex), sdp: candidate.sdp)
        next(nil) { peer in
            // Earlier ones are part of the description.
            if peer.isDescribed { peer.report(.found(found)) }
        }
    }

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didChange newState: LKRTCIceGatheringState) {
        if newState == .complete { next(nil) { $0.sendDescription() } }
    }

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didChangeLocalCandidate local: LKRTCIceCandidate,
                        remoteCandidate remote: LKRTCIceCandidate, lastReceivedMs: Int32, changeReason reason: String) {
        let usesRelay = local.sdp.contains(" typ relay")
        next(nil) { peer in
            guard peer.usesRelay != usesRelay else { return }
            peer.usesRelay = usesRelay
            if peer.isConnected { peer.report(.transport(.connected(myRelay: usesRelay))) }
        }
    }

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didChange newState: LKRTCPeerConnectionState) {
        next(nil) { peer in
            peer.isConnected = newState == .connected
            switch newState {
            case .connected: peer.report(.transport(.connected(myRelay: peer.usesRelay)))
            case .disconnected: peer.report(.transport(.disconnected))
            case .failed: peer.report(.transport(.failed))
            default: break
            }
        }
    }

    func peerConnection(_ peerConnection: LKRTCPeerConnection, didChange stateChanged: LKRTCSignalingState) {}
    func peerConnection(_ peerConnection: LKRTCPeerConnection, didAdd stream: LKRTCMediaStream) {}
    func peerConnection(_ peerConnection: LKRTCPeerConnection, didRemove stream: LKRTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: LKRTCPeerConnection) {}
    func peerConnection(_ peerConnection: LKRTCPeerConnection, didChange newState: LKRTCIceConnectionState) {}
    func peerConnection(_ peerConnection: LKRTCPeerConnection, didRemove candidates: [LKRTCIceCandidate]) {}
    func peerConnection(_ peerConnection: LKRTCPeerConnection, didOpen dataChannel: LKRTCDataChannel) {}
}
