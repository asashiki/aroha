import Foundation
import Network
import CryptoKit

// Aroha → Aroha LAN cast. Newline-delimited JSON over TCP; receivers advertise Bonjour `_aroha-cast._tcp`.
//
// Pairing: the sender says hello; the receiver shows a random 4-digit code on its screen and sends a random salt
// (challenge). The sender's user types the code; both sides derive key = HKDF-SHA256(code, salt, "aroha-cast v1"),
// the sender proves it with HMAC(key, salt ‖ "auth"), and from then on every line is AES-GCM sealed with the key
// (`{"e": base64(nonce‖ciphertext‖tag)}`). Three wrong codes close the connection. Nothing about the server travels:
// the receiver must have the same server signed in; the sender only sends serverId / itemId / position.
//
// Foundation + Network + CryptoKit only (the loopback check compiles this file standalone).

enum CastWire {
    static let serviceType = "_aroha-cast._tcp"
    static let queue = DispatchQueue(label: "win.aroha.cast")
    static let info = Data("aroha-cast v1".utf8)

    static func key(code: String, salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(code.utf8)), salt: salt, info: info, outputByteCount: 32)
    }

    static func proof(key: SymmetricKey, salt: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: salt + Data("auth".utf8), using: key))
    }

    static func randomCode() -> String { String(format: "%04d", Int.random(in: 0...9999)) }
}

/// Every message, one struct with optional fields (`t` = type).
struct CastMessage: Codable, Sendable, Equatable {
    var t: String
    var name: String?
    var salt: String?
    var mac: String?
    var serverId: String?
    var itemId: String?
    var position: Double?
    var c: String?
    var v: Double?
    var title: String?
    var subtitle: String?
    var duration: Double?
    var paused: Bool?
    var phase: String?
    var msg: String?

    init(t: String) { self.t = t }

    static func command(_ c: String, _ v: Double? = nil) -> CastMessage { var m = CastMessage(t: "cmd"); m.c = c; m.v = v; return m }
    static func error(_ msg: String) -> CastMessage { var m = CastMessage(t: "error"); m.msg = msg; return m }
}

/// One TCP connection carrying JSON lines, sealed once `key` is set.
final class CastLink: @unchecked Sendable {
    let id = UUID()
    var onMessage: (@Sendable (CastLink, CastMessage) -> Void)?
    var onClose: (@Sendable (CastLink, String?) -> Void)?
    var onReady: (@Sendable (CastLink) -> Void)?
    /// Set after pairing (on `CastWire.queue`).
    var key: SymmetricKey?

    private let connection: NWConnection
    private var buffer = Data()
    private var closed = false

    init(connection: NWConnection) { self.connection = connection }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: onReady?(self)
            case .failed(let e): close("连接失败：\(e.localizedDescription)")
            case .waiting(let e): close("连接不上：\(e.localizedDescription)")
            case .cancelled: close(nil)
            default: break
            }
        }
        connection.start(queue: CastWire.queue)
        receive()
    }

    func send(_ message: CastMessage) {
        CastWire.queue.async { [self] in
            guard !closed, var data = try? JSONEncoder().encode(message) else { return }
            if let key {
                guard let sealed = try? AES.GCM.seal(data, using: key).combined else { return }
                data = (try? JSONEncoder().encode(["e": sealed.base64EncodedString()])) ?? Data()
            }
            data.append(0x0A)
            connection.send(content: data, completion: .contentProcessed { _ in })
        }
    }

    func close(_ reason: String?) {
        CastWire.queue.async { [self] in
            guard !closed else { return }
            closed = true
            connection.cancel()
            onClose?(self, reason)
            onMessage = nil; onClose = nil; onReady = nil
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            guard let self else { return }
            if let data { buffer.append(data) }
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                handle(Data(line))
            }
            if buffer.count > 1 << 20 { return close("消息过大") }
            if complete || error != nil { close(error.map { "连接断开：\($0.localizedDescription)" }) } else { receive() }
        }
    }

    private func handle(_ line: Data) {
        var payload = line
        if let key {
            guard let wrapper = try? JSONDecoder().decode([String: String].self, from: line), let e = wrapper["e"],
                  let sealed = Data(base64Encoded: e), let box = try? AES.GCM.SealedBox(combined: sealed),
                  let opened = try? AES.GCM.open(box, using: key) else { return close("收到无法解密的消息") }
            payload = opened
        }
        guard let message = try? JSONDecoder().decode(CastMessage.self, from: payload) else { return }
        onMessage?(self, message)
    }
}

// MARK: - Receiver

/// Listens (Bonjour-advertised unless `advertise` is false), pairs each sender with a code shown locally, then hands
/// authenticated messages to `onMessage`. Status goes to every paired sender with `broadcast`.
final class CastReceiverServer: @unchecked Sendable {
    /// A sender asks to pair: show `code` to the user.
    var onPairingCode: (@Sendable (_ sender: String, _ code: String) -> Void)?
    var onPaired: (@Sendable (_ sender: String) -> Void)?
    var onMessage: (@Sendable (CastMessage, _ reply: @escaping @Sendable (CastMessage) -> Void) -> Void)?
    var onState: (@Sendable (String) -> Void)?
    var onSendersChanged: (@Sendable (Bool) -> Void)?

    private let name: String
    private let advertise: Bool
    private var listener: NWListener?
    private var pending: [UUID: (link: CastLink, code: String, salt: Data, sender: String, failures: Int)] = [:]
    private var paired: [UUID: CastLink] = [:]
    /// Every open connection (a link holds itself only weakly through its handlers).
    private var links: [UUID: CastLink] = [:]

    init(name: String, advertise: Bool = true) { self.name = name; self.advertise = advertise }

    /// Starts listening; `ready` gets the port.
    func start(ready: (@Sendable (UInt16) -> Void)? = nil) throws {
        let listener = try NWListener(using: .tcp)
        if advertise { listener.service = NWListener.Service(name: name, type: CastWire.serviceType) }
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: if let port = listener.port?.rawValue { ready?(port) }; self?.onState?("等待投屏")
            case .failed(let e): self?.onState?("接收投屏失败：\(e.localizedDescription)")
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.start(queue: CastWire.queue)
        self.listener = listener
    }

    func stop() {
        CastWire.queue.async { [self] in
            let hadSenders = !paired.isEmpty
            listener?.cancel()
            listener = nil
            links.values.forEach { $0.close(nil) }
            pending = [:]; paired = [:]; links = [:]
            if hadSenders { onSendersChanged?(false) }
        }
    }

    func broadcast(_ message: CastMessage) {
        CastWire.queue.async { [self] in paired.values.forEach { $0.send(message) } }
    }

    var hasSenders: Bool { CastWire.queue.sync { !paired.isEmpty } }

    private func accept(_ connection: NWConnection) {
        let link = CastLink(connection: connection)
        links[link.id] = link
        link.onMessage = { [weak self] link, message in self?.received(message, from: link) }
        link.onClose = { [weak self] link, _ in
            guard let self else { return }
            self.pending[link.id] = nil
            let removedPaired = self.paired.removeValue(forKey: link.id) != nil
            self.links[link.id] = nil
            if removedPaired && self.paired.isEmpty { self.onSendersChanged?(false) }
        }
        link.start()
    }

    /// On `CastWire.queue`.
    private func received(_ message: CastMessage, from link: CastLink) {
        if paired[link.id] != nil {
            onMessage?(message) { reply in link.send(reply) }
            return
        }
        switch message.t {
        case "hello":
            guard pending[link.id] == nil else { return }
            let code = CastWire.randomCode()
            var saltBytes = [UInt8](repeating: 0, count: 16)
            _ = SecRandomCopyBytes(kSecRandomDefault, 16, &saltBytes)
            let salt = Data(saltBytes)
            let sender = String((message.name ?? "未知设备").prefix(64))
            pending[link.id] = (link, code, salt, sender, 0)
            onPairingCode?(sender, code)
            var challenge = CastMessage(t: "challenge")
            challenge.name = name
            challenge.salt = salt.base64EncodedString()
            link.send(challenge)
        case "auth":
            guard var entry = pending[link.id], let mac = message.mac.flatMap({ Data(base64Encoded: $0) }) else { return }
            let key = CastWire.key(code: entry.code, salt: entry.salt)
            if mac == CastWire.proof(key: key, salt: entry.salt) {
                let wasEmpty = paired.isEmpty
                pending[link.id] = nil
                paired[link.id] = link
                link.send(CastMessage(t: "paired"))
                // Everything after "paired" is sealed (the send above is queued first).
                CastWire.queue.async { link.key = key }
                if wasEmpty { onSendersChanged?(true) }
                onPaired?(entry.sender)
            } else {
                entry.failures += 1
                pending[link.id] = entry
                link.send(.error(entry.failures >= 3 ? "配对码错误次数过多" : "配对码不对"))
                if entry.failures >= 3 { link.close("配对失败") }
            }
        default:
            link.send(.error("请先配对"))
        }
    }
}

// MARK: - Sender

/// Connects to a receiver, pairs (asking `codeProvider` for the code shown on the receiver), then sends commands and
/// reports the receiver's status.
final class CastSenderClient: @unchecked Sendable {
    /// Ask the user for the code; call the completion with nil to cancel. Called on `CastWire.queue`.
    var codeProvider: (@Sendable (_ receiver: String, _ wrong: Bool, _ completion: @escaping @Sendable (String?) -> Void) -> Void)?
    var onPaired: (@Sendable () -> Void)?
    var onStatus: (@Sendable (CastMessage) -> Void)?
    var onError: (@Sendable (String) -> Void)?
    var onClose: (@Sendable (String?) -> Void)?

    private let link: CastLink
    private let name: String
    private var salt: Data?
    private var receiverName = ""
    private var candidate: SymmetricKey?
    private var queued: [CastMessage] = []
    private(set) var isPaired = false

    init(endpoint: NWEndpoint, name: String) {
        link = CastLink(connection: NWConnection(to: endpoint, using: .tcp))
        self.name = name
    }

    func connect() {
        link.onReady = { [weak self] link in
            guard let self else { return }
            var hello = CastMessage(t: "hello")
            hello.name = name
            link.send(hello)
        }
        link.onMessage = { [weak self] _, message in self?.received(message) }
        link.onClose = { [weak self] _, reason in self?.onClose?(reason) }
        link.start()
    }

    /// Sent now if paired, else once pairing succeeds.
    func send(_ message: CastMessage) {
        CastWire.queue.async { [self] in
            if isPaired { link.send(message) } else { queued.append(message) }
        }
    }

    func close() { link.close(nil) }

    private func askCode(wrong: Bool) {
        guard let salt else { return }
        codeProvider?(receiverName, wrong) { [weak self] code in
            guard let self else { return }
            CastWire.queue.async { self.answer(code, salt: salt) }
        }
    }

    /// On `CastWire.queue`.
    private func answer(_ code: String?, salt: Data) {
        guard let code, !code.isEmpty else { return link.close("已取消配对") }
        let key = CastWire.key(code: code.trimmingCharacters(in: .whitespaces), salt: salt)
        candidate = key
        var auth = CastMessage(t: "auth")
        auth.mac = CastWire.proof(key: key, salt: salt).base64EncodedString()
        link.send(auth)
    }

    private func received(_ message: CastMessage) {
        switch message.t {
        case "challenge":
            salt = message.salt.flatMap { Data(base64Encoded: $0) }
            receiverName = message.name ?? "接收端"
            askCode(wrong: false)
        case "paired":
            link.key = candidate
            isPaired = true
            onPaired?()
            queued.forEach { link.send($0) }
            queued = []
        case "error":
            if !isPaired, message.msg == "配对码不对" { askCode(wrong: true) } else { onError?(message.msg ?? "出错了") }
        case "status":
            onStatus?(message)
        default:
            break
        }
    }
}

// MARK: - Discovery

/// Bonjour browser for receivers.
final class CastBrowser: @unchecked Sendable {
    struct Receiver: Sendable, Hashable, Identifiable {
        var name: String
        var endpoint: NWEndpoint
        var id: String { name }
    }

    var onChange: (@Sendable ([Receiver]) -> Void)?
    private var browser: NWBrowser?

    func start(excluding ownName: String) {
        let browser = NWBrowser(for: .bonjour(type: CastWire.serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let receivers = results.compactMap { result -> Receiver? in
                guard case .service(let name, _, _, _) = result.endpoint, name != ownName else { return nil }
                return Receiver(name: name, endpoint: result.endpoint)
            }
            self?.onChange?(receivers.sorted { $0.name < $1.name })
        }
        browser.start(queue: CastWire.queue)
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
    }
}
