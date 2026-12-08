import Foundation
import Network

// 一起看 transport: newline-delimited JSON over TCP between Macs on the LAN (Bonjour `_aroha-watch._tcp`, the host
// listens, guests connect), or text frames over a WebSocket relay that forwards everything within a room
// (`<relay>?room=<code>`). Foundation + Network only (also compiled standalone by the loopback check).

enum WatchTogetherNet {
    static let serviceType = "_aroha-watch._tcp"
    static let queue = DispatchQueue(label: "win.aroha.watch-together")
}

/// One connection to a peer (LAN) or to the relay.
final class WTLink: @unchecked Sendable {
    let id = UUID()
    var onMessage: (@Sendable (WTLink, Data) -> Void)?
    var onClose: (@Sendable (WTLink, String?) -> Void)?
    var onReady: (@Sendable (WTLink) -> Void)?

    private let connection: NWConnection?
    private let socket: URLSessionWebSocketTask?
    private var buffer = Data()
    private var closed = false
    private let lock = NSLock()

    init(connection: NWConnection) { self.connection = connection; socket = nil }
    init(socket: URLSessionWebSocketTask) { self.socket = socket; connection = nil }

    func start() {
        if let connection {
            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready: self.onReady?(self)
                case .failed(let e): self.close("连接失败：\(e.localizedDescription)")
                case .cancelled: self.close(nil)
                case .waiting(let e): self.close("连接不上：\(e.localizedDescription)")
                default: break
                }
            }
            connection.start(queue: WatchTogetherNet.queue)
            receiveTCP()
        } else if let socket {
            socket.resume()
            onReady?(self)
            receiveWS()
        }
    }

    func send(_ data: Data) {
        if let connection {
            var line = data
            line.append(0x0A)
            connection.send(content: line, completion: .contentProcessed { _ in })
        } else if let socket {
            socket.send(.string(String(decoding: data, as: UTF8.self))) { [weak self] error in
                if let error { self?.close("中继发送失败：\(error.localizedDescription)") }
            }
        }
    }

    func cancel() {
        lock.lock(); let was = closed; closed = true; lock.unlock()
        guard !was else { return }
        connection?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        onClose?(self, nil)
    }

    private func close(_ reason: String?) {
        lock.lock(); let was = closed; closed = true; lock.unlock()
        guard !was else { return }
        connection?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        onClose?(self, reason)
    }

    private func receiveTCP() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                while let nl = self.buffer.firstIndex(of: 0x0A) {
                    let line = self.buffer.subdata(in: self.buffer.startIndex..<nl)
                    self.buffer.removeSubrange(self.buffer.startIndex...nl)
                    if !line.isEmpty { self.onMessage?(self, line) }
                }
                if self.buffer.count > 1 << 20 { self.close("消息过大"); return }
            }
            if complete || error != nil { self.close(error.map { "连接断开：\($0.localizedDescription)" }); return }
            self.receiveTCP()
        }
    }

    private func receiveWS() {
        socket?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(.string(let s)): self.onMessage?(self, Data(s.utf8))
            case .success(.data(let d)): self.onMessage?(self, d)
            case .success: break
            case .failure(let e): self.close("中继断开：\(e.localizedDescription)"); return
            }
            self.receiveWS()
        }
    }
}

/// The host's Bonjour listener.
final class WTListener: @unchecked Sendable {
    private var listener: NWListener?
    var onLink: (@Sendable (WTLink) -> Void)?
    var onState: (@Sendable (String?) -> Void)?

    /// Advertises `name` (the room's name and code) and hands every incoming connection over as a link.
    func start(name: String) throws {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let l = try NWListener(using: params)
        l.service = NWListener.Service(name: name, type: WatchTogetherNet.serviceType)
        l.newConnectionHandler = { [weak self] c in
            self?.onLink?(WTLink(connection: c))
        }
        l.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: self?.onState?(nil)
            case .failed(let e): self?.onState?("无法在局域网开放房间：\(e.localizedDescription)")
            default: break
            }
        }
        l.start(queue: WatchTogetherNet.queue)
        listener = l
    }

    var port: UInt16? { listener?.port?.rawValue }

    func stop() { listener?.cancel(); listener = nil }
}

/// Rooms open on the LAN.
final class WTBrowser: @unchecked Sendable {
    struct Room: Hashable, Sendable, Identifiable {
        var name: String
        var endpoint: NWEndpoint
        var id: String { name }
    }
    private var browser: NWBrowser?
    var onRooms: (@Sendable ([Room]) -> Void)?

    func start() {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let b = NWBrowser(for: .bonjour(type: WatchTogetherNet.serviceType, domain: nil), using: params)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let rooms = results.compactMap { r -> Room? in
                guard case .service(let name, _, _, _) = r.endpoint else { return nil }
                return Room(name: name, endpoint: r.endpoint)
            }
            var seen = Set<String>()
            self?.onRooms?(rooms.filter { seen.insert($0.name).inserted }.sorted { $0.name < $1.name })
        }
        b.start(queue: WatchTogetherNet.queue)
        browser = b
    }

    func stop() { browser?.cancel(); browser = nil }
}

/// What every peer sends: hello / bye / state.
struct WTMessage: Codable, Sendable {
    var t: String
    var from: String
    /// Room code (lets a relay group connections without reading the upgrade URL).
    var room: String?
    var name: String?
    var host: Bool?
    var reply: Bool?
    var media: WTMedia?
    var position: Double?
    var paused: Bool?
    var speed: Double?
    /// Sender's wall clock (seconds since 1970) when `position` was read.
    var at: Double?
    /// "sync" (host heartbeat), "play", "pause", "seek", "speed", "load".
    var action: String?

    func encoded() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }
    static func decode(_ data: Data) -> WTMessage? { try? JSONDecoder().decode(WTMessage.self, from: data) }
}

/// The item a room plays, enough for another library to find its own copy.
struct WTMedia: Codable, Hashable, Sendable {
    var serverId: String
    var itemId: String
    var kind: String
    var title: String
    var seriesTitle: String?
    var season: Int?
    var episode: Int?
    var year: Int?
    var providerIds: [String: String]?
    var key: String { "\(serverId)/\(itemId)" }
}
