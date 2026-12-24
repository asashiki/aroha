import Foundation

/// Why a room ended for good. Everything else is a lost connection and is retried.
public enum WatchEnd: Int, Sendable {
    /// Four people are already here.
    case full = 4001
    /// The server found this client sending too much.
    case tooFast = 4008
    /// The server did not understand this client.
    case refused = 4010
}

/// One WebSocket. `receive` throws `WatchSocketClosed` once it is over; `close` may be called at any time and more than once.
protocol WatchSocket: Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> String
    func close()
}

struct WatchSocketClosed: Error { var code: Int? }

protocol WatchTransport: Sendable {
    /// Returns at once; a failure to connect shows up in `receive`.
    func open(_ url: URL) -> any WatchSocket
}

struct WatchURLTransport: WatchTransport {
    private static let session = URLSession(configuration: .ephemeral)

    final class Socket: NSObject, WatchSocket, URLSessionTaskDelegate, @unchecked Sendable {
        let task: URLSessionWebSocketTask
        private let lock = NSLock()
        private var waiting: CheckedContinuation<String, any Error>?
        private var isOver = false

        init(_ task: URLSessionWebSocketTask) {
            self.task = task
            super.init()
            task.delegate = self
        }

        func send(_ text: String) async throws { try await task.send(.string(text)) }

        func receive() async throws -> String {
            try await withCheckedThrowingContinuation { continuation in
                let isOver = lock.withLock {
                    if !self.isOver { waiting = continuation }
                    return self.isOver
                }
                if isOver { return continuation.resume(throwing: closed) }
                task.receive { result in
                    switch result {
                    case .success(.string(let text)): self.answer(.success(text))
                    case .success: self.answer(.success(""))
                    case .failure: self.answer(.failure(self.closed))
                    }
                }
            }
        }

        func close() { task.cancel(with: .normalClosure, reason: nil) }

        /// Depending on the SDK a program is linked against, a task cancelled before the connection stands never calls back
        /// `receive`; then only this tells that it is over.
        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            lock.withLock { isOver = true }
            answer(.failure(closed))
        }

        private var closed: WatchSocketClosed { WatchSocketClosed(code: task.closeCode.rawValue) }

        private func answer(_ result: Result<String, any Error>) {
            let waiting = lock.withLock {
                defer { self.waiting = nil }
                return self.waiting
            }
            waiting?.resume(with: result)
        }
    }

    func open(_ url: URL) -> any WatchSocket {
        let task = Self.session.webSocketTask(with: url)
        task.maximumMessageSize = 64 * 1024
        let socket = Socket(task)
        task.resume()
        return socket
    }
}

/// Allows bursts of 15 and 3 messages a second after that: at most 45 in 10 seconds here, and still below the server's
/// 60 when a network hiccup delivers several seconds of messages at once. Of these, voice signals get bursts of 10 and 2
/// a second, at most 30 in 10 seconds, and always leave 5 for what the viewer does.
struct WatchPace: Sendable {
    private var tokens = 15.0
    private var signals = 10.0
    private var last: Double?

    /// Milliseconds to wait before the next message may go; 0 also takes its turn.
    mutating func take(at now: Double, signal: Bool = false) -> Double {
        let passed = now - (last ?? now)
        tokens = min(15, tokens + passed * 0.003)
        signals = min(10, signals + passed * 0.002)
        last = now
        let wait = signal ? max((6 - tokens) / 0.003, (1 - signals) / 0.002) : (1 - tokens) / 0.003
        // Whole milliseconds: a rounding error's worth of waiting would never end.
        guard wait <= 0 else { return wait.rounded(.up) }
        tokens -= 1
        if signal { signals -= 1 }
        return 0
    }
}

/// Keeps one member connected to a room: reconnects until told to stop, keeps the clock in sync, paces what goes out.
actor WatchConnection {
    enum Event: Sendable {
        /// `link` numbers the connections; what is sent for an earlier one is thrown away.
        case welcome(link: Int, seat: Int, seats: [Int], last: WatchEnvelope?)
        case join(Int), leave(Int)
        case message(WatchEnvelope)
        /// Server time minus local time, in milliseconds.
        case offset(Double)
        case relay(WatchRelayOffer?)
        case down
        case ended(WatchEnd)
    }

    /// What only counts in its newest version, per receiver (nil: everyone).
    enum Notice: Hashable, Sendable { case clock, hello(to: Int?), status(to: Int?) }

    private struct Outgoing: Sendable {
        let link: Int
        /// nil: a clock question, written only when it leaves, so that waiting here does not count as travel.
        let text: String?
        /// The server sends something back.
        let isAnswered: Bool
        let notice: Notice?
        /// A voice signal for this seat; without a text, those still waiting for it are thrown away.
        var signalTo: Int?
    }

    static let delays: [Double] = [500, 1000, 2000, 4000, 8000, 15000]
    private static let silence = 10_000.0

    nonisolated let events: AsyncStream<Event>
    private let emit: AsyncStream<Event>.Continuation
    private nonisolated let outbox: AsyncStream<Outgoing>.Continuation
    private let outgoing: AsyncStream<Outgoing>

    private let url: URL
    private let transport: any WatchTransport
    private let now: @Sendable () -> Double

    private var link = 0
    private var socket: (any WatchSocket)?
    private var clock = WatchClock()
    private var isSynced = false
    /// Runs while the server owes an answer.
    private var watchdog: Task<Void, Never>?
    private var pause: Task<Void, Never>?
    private var isHurrying = false
    private var welcomed: Double?
    private var tasks: [Task<Void, Never>] = []

    /// States and chat, all of them and in order. They leave before any notice, so that answering others never holds up
    /// what this member does.
    private var messages: [Outgoing] = []
    private var notices: [Outgoing] = []
    /// Last of all, and slower: see `WatchPace`.
    private var signals: [Outgoing] = []
    /// The sender's wait for its turn. Over at once for anything but a signal, which may go earlier.
    private var nap: Task<Void, Never>?
    private var isSending = false
    private var pace = WatchPace()

    init(url: URL, transport: any WatchTransport = WatchURLTransport(), now: @escaping @Sendable () -> Double = WatchClock.local) {
        self.url = url
        self.transport = transport
        self.now = now
        (events, emit) = AsyncStream.makeStream()
        (outgoing, outbox) = AsyncStream.makeStream()
    }

    func start() {
        tasks = [Task { await self.run() }, Task { await self.collect() }]
    }

    func stop() {
        for task in tasks { task.cancel() }
        pause?.cancel()
        link += 1
        socket?.close()
        socket = nil
        answered()
        outbox.finish()
        emit.finish()
    }

    /// After sleep: the connection is probably dead and the clock has drifted, so neither is worth waiting for.
    func reconnectNow() {
        isHurrying = true
        isSynced = false
        pause?.cancel()
        socket?.close()
    }

    /// A state or chat line, which leaves in the order of the calls, or a notice, which replaces a waiting one of its kind.
    nonisolated func send(_ text: String, link: Int, answered: Bool, as notice: Notice? = nil) {
        outbox.yield(Outgoing(link: link, text: text, isAnswered: answered, notice: notice))
    }

    nonisolated func send(signal text: String, to seat: Int, link: Int) {
        outbox.yield(Outgoing(link: link, text: text, isAnswered: false, notice: nil, signalTo: seat))
    }

    /// Somebody else may have this seat by now.
    nonisolated func forgetSignals(to seat: Int, link: Int) {
        outbox.yield(Outgoing(link: link, text: nil, isAnswered: false, notice: nil, signalTo: seat))
    }

    // MARK: Connecting

    private func run() async {
        var attempt = 0
        while !Task.isCancelled {
            let code = await live(from: now())
            if Task.isCancelled { return }
            if let end = code.flatMap(WatchEnd.init) {
                emit.yield(.ended(end))
                return
            }
            // Also 4002: only this member knows the token, so an attempt given up earlier has reached the server late.
            emit.yield(.down)
            if let welcomed, now() - welcomed > 10_000 { attempt = 0 }
            if !isHurrying {
                let delay = Self.delays[min(attempt, Self.delays.count - 1)] * .random(in: 0.75...1.25)
                pause = Task { try? await Task.sleep(for: .milliseconds(delay)) }
                await pause?.value
            }
            attempt = isHurrying ? 0 : attempt + 1
            isHurrying = false
        }
    }

    /// One connection from opening to its end; returns the server's close code.
    private func live(from begun: Double) async -> Int? {
        link += 1
        let link = link
        let socket = transport.open(url)
        self.socket = socket
        clock = WatchClock()
        answered()
        welcomed = nil
        messages = []
        notices = []
        signals = []
        expectAnswer(on: socket)
        var probes: Task<Void, Never>?
        defer {
            probes?.cancel()
            socket.close()
            answered()
            if link == self.link { self.socket = nil }
        }
        while true {
            let text: String
            do { text = try await socket.receive() } catch { return (error as? WatchSocketClosed)?.code }
            let received = now()
            guard link == self.link else { return nil }
            let down = WatchDown(text)
            if welcomed == nil {
                // Nothing counts before the welcome, whatever kind of server this is.
                guard case .welcome(let seat, let now, let seats, let last) = down else { continue }
                if !isSynced {
                    // Too long a round trip to be exact, but any real answer replaces it.
                    clock.add(sent: begun, now: now, received: received)
                    tellOffset()
                }
                welcomed = received
                emit.yield(.welcome(link: link, seat: seat, seats: seats, last: last))
                probes = Task { await self.probe(link) }
            }
            answered()
            switch down {
            case .join(let seat): emit.yield(.join(seat))
            case .leave(let seat): emit.yield(.leave(seat))
            case .message(let envelope): emit.yield(.message(envelope))
            case .clock(let number, let now):
                clock.answer(number, now: now, at: received)
                tellOffset()
            case .relay(let offer): emit.yield(.relay(offer))
            case .welcome, nil: break
            }
        }
    }

    private func tellOffset() {
        guard let offset = clock.offset else { return }
        isSynced = true
        emit.yield(.offset(offset))
    }

    private func probe(_ link: Int) async {
        var count = 0
        while !Task.isCancelled {
            outbox.yield(Outgoing(link: link, text: nil, isAnswered: true, notice: .clock))
            count += 1
            try? await Task.sleep(for: .milliseconds(count < 5 ? 200 : 30_000))
        }
    }

    /// Closes the socket when nothing at all arrives for ten seconds after something that asks for an answer.
    private func expectAnswer(on socket: any WatchSocket) {
        guard watchdog == nil else { return }
        watchdog = Task {
            try? await Task.sleep(for: .milliseconds(Self.silence))
            if !Task.isCancelled { socket.close() }
        }
    }

    private func answered() {
        watchdog?.cancel()
        watchdog = nil
    }

    // MARK: Sending

    private func collect() async {
        for await item in outgoing where item.link == link {
            if let seat = item.signalTo {
                if item.text == nil { signals.removeAll { $0.signalTo == seat } } else { signals.append(item) }
            } else if item.notice == nil {
                messages.append(item)
            } else if let waiting = notices.firstIndex(where: { $0.notice == item.notice }) {
                notices[waiting] = item
            } else {
                notices.append(item)
            }
            if item.signalTo == nil { nap?.cancel() }
            if !isSending {
                isSending = true
                Task { await self.deliver() }
            }
        }
    }

    /// Runs until nothing waits. What goes next is decided only when it may go.
    private func deliver() async {
        defer { isSending = false }
        while let socket, !messages.isEmpty || !notices.isEmpty || !signals.isEmpty {
            let isSignal = messages.isEmpty && notices.isEmpty
            let wait = pace.take(at: now(), signal: isSignal)
            guard wait == 0 else {
                nap = Task { try? await Task.sleep(for: .milliseconds(wait)) }
                await nap?.value
                continue
            }
            let item = isSignal ? signals.removeFirst() : messages.isEmpty ? notices.removeFirst() : messages.removeFirst()
            if item.isAnswered { expectAnswer(on: socket) }
            try? await socket.send(item.text ?? WatchUp.clock(clock.ask(at: now())))
        }
    }
}

// The address holds the room number and the token, which together are enough to take over the seat.
extension WatchConnection: CustomReflectable {
    nonisolated var customMirror: Mirror { Mirror(self, children: []) }
}
