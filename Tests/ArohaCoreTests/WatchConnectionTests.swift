import Foundation
import Network
import Testing
@testable import ArohaCore

/// The real room server on this Mac, stopped by `stop()` or by the end of this process.
final class LocalRoomServer: @unchecked Sendable {
    static let node: String? = {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        return (path.split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin"])
            .map { $0 + "/node" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    let port: Int
    private let process = Process()
    private let lifeline = Pipe()

    init(port: Int = 0) async throws {
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // `cat` returns when this process closes the pipe or dies, so the server never outlives the tests.
        process.arguments = ["-c", #""$0" "$@" & cat > /dev/null; kill $!"#, try #require(Self.node),
                             root.appendingPathComponent("Server/watch/serve.js").path, "--port", "\(port)"]
        process.standardInput = lifeline
        process.standardOutput = output
        try process.run()
        // The server writes the line at once. A thread that waits for it is lost to every other test, and there are only
        // as many as cores.
        let line = await withCheckedContinuation { started in
            output.fileHandleForReading.readabilityHandler = { handle in
                handle.readabilityHandler = nil
                started.resume(returning: String(decoding: handle.availableData, as: UTF8.self))
            }
        }
        self.port = try #require(Int(line.split { $0 == ":" || $0.isNewline }.last ?? ""), "the server did not start")
    }

    func stop() {
        try? lifeline.fileHandleForWriting.close()
        process.waitUntilExit()
    }

    func invite() -> WatchInvite { WatchInvite(host: "127.0.0.1:\(port)")! }
}

func randomToken() -> String { (0..<32).map { _ in String(Int.random(in: 0..<16), radix: 16) }.joined() }

/// Collects what a connection reports, for tests that look at it from outside.
actor EventLog {
    private(set) var events: [WatchConnection.Event] = []

    init(_ connection: WatchConnection) {
        Task { for await event in connection.events { await self.add(event) } }
    }

    private func add(_ event: WatchConnection.Event) { events.append(event) }

    var ended: WatchEnd? { events.lazy.compactMap { if case .ended(let end) = $0 { end } else { nil } }.first }
    var links: [Int] { events.compactMap { if case .welcome(let link, _, _, _) = $0 { link } else { nil } } }
    var seats: [Int] { events.compactMap { if case .welcome(_, let seat, _, _) = $0 { seat } else { nil } } }
    var downs: Int { events.count { if case .down = $0 { true } else { false } } }
    var bodies: [String] { events.compactMap { if case .message(let envelope) = $0 { envelope.body } else { nil } } }
    var offsets: [Double] { events.compactMap { if case .offset(let offset) = $0 { offset } else { nil } } }
}

/// Polls instead of sleeping for a fixed time, so that a slow machine only makes the test slower.
func eventually(within seconds: Double = 20, isolation: isolated (any Actor)? = #isolation, _ condition: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

/// Passes connections on to the room server and can leave new ones hanging halfway, as a bad network does.
final class Relay: @unchecked Sendable {
    enum Mode {
        case pass
        /// Takes the connection and never reads from it.
        case deaf
        /// The server gets the request, but its answer never comes back.
        case mute
        /// The request reaches the server a second late, even when the client has given up by then.
        case late
    }

    private let queue = DispatchQueue(label: "relay")
    private let listener: NWListener
    private let target: NWEndpoint.Port
    private var current = Mode.pass
    private var connections: [NWConnection] = []
    private var accepted = 0

    /// For connections that come in from now on; the others stay as they are.
    var mode: Mode {
        get { queue.sync { current } }
        set { queue.sync { current = newValue } }
    }
    /// How many clients have connected so far.
    var count: Int { queue.sync { accepted } }

    init(to server: LocalRoomServer) async throws {
        target = NWEndpoint.Port(rawValue: UInt16(server.port))!
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.start(queue: queue)
        try #require(await eventually { (listener.port?.rawValue ?? 0) != 0 })
    }

    func invite(_ original: WatchInvite) -> WatchInvite {
        WatchInvite(secret: original.secret, host: "127.0.0.1:\(listener.port!.rawValue)")
    }

    /// Breaks every connection there is.
    func cut() {
        queue.sync {
            for connection in connections { connection.forceCancel() }
            connections = []
        }
    }

    func stop() {
        cut()
        listener.cancel()
    }

    private func accept(_ client: NWConnection) {
        accepted += 1
        connections.append(client)
        let mode = current
        guard mode != .deaf else { return }
        let server = NWConnection(host: "127.0.0.1", port: target, using: .tcp)
        connections.append(server)
        client.start(queue: queue)
        server.start(queue: queue)
        read(client) { [queue] data in
            queue.asyncAfter(deadline: .now() + (mode == .late ? 1 : 0)) { Self.pass(data, to: server) }
        }
        read(server) { data in
            if mode != .mute { Self.pass(data, to: client) }
        }
    }

    /// nil: the other side is done.
    private static func pass(_ data: Data?, to connection: NWConnection) {
        if let data { return connection.send(content: data, completion: .contentProcessed { _ in }) }
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func read(_ connection: NWConnection, _ body: @escaping @Sendable (Data?) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
            if let data, !data.isEmpty { body(data) }
            if isComplete || error != nil { body(nil) } else { self.read(connection, body) }
        }
    }
}

/// Says what the test wants, without a network.
final class ScriptedTransport: WatchTransport, @unchecked Sendable {
    struct Socket: WatchSocket {
        let lines: AsyncStream<String>
        let end: AsyncStream<String>.Continuation
        let hear: @Sendable (String) -> Void
        func send(_ text: String) async throws { hear(text) }
        func receive() async throws -> String {
            for await line in lines { return line }
            throw WatchSocketClosed(code: nil)
        }
        func close() { end.finish() }
    }

    private let lock = NSLock()
    private var opened: [ContinuousClock.Instant] = []
    private var last: Socket?
    private var lines: [String] = []
    private var greets: [String]?
    /// For connections from now on. nil: they fail at once.
    var greeting: [String]? {
        get { lock.withLock { greets } }
        set { lock.withLock { greets = newValue } }
    }
    var times: [ContinuousClock.Instant] { lock.withLock { opened } }
    var heard: [String] { lock.withLock { lines } }

    init(_ greeting: [String]?) { greets = greeting }

    func open(_ url: URL) -> any WatchSocket {
        let greeting = self.greeting
        let (stream, end) = AsyncStream<String>.makeStream()
        let socket = Socket(lines: stream, end: end, hear: { [self] text in lock.withLock { lines.append(text) } })
        lock.withLock {
            opened.append(.now)
            last = socket
        }
        for line in greeting ?? [] { end.yield(line) }
        if greeting == nil { end.finish() }
        return socket
    }

    func say(_ line: String) { _ = lock.withLock { last }?.end.yield(line) }
    func hangUp() { lock.withLock { last }?.close() }
}

@Suite(.enabled(if: LocalRoomServer.node != nil, "needs node to run the room server"))
struct WatchConnectionTests {
    @Test func closeCodesArriveAndEndTheConnection() async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let invite = server.invite()
        func connect(_ token: String = randomToken()) async -> (WatchConnection, EventLog) {
            let connection = WatchConnection(url: invite.socketURL(member: token))
            let log = EventLog(connection)
            await connection.start()
            return (connection, log)
        }

        let token = randomToken()
        var members = [await connect(token)]
        #expect(await eventually { await members[0].1.links.count == 1 })
        for _ in 0..<3 { members.append(await connect()) }
        for member in members { #expect(await eventually { await member.1.links.count == 1 }) }

        let fifth = await connect()
        #expect(await eventually { await fifth.1.ended == .full })

        // The seat goes to the newest connection. The other one takes it for a lost connection.
        let again = await connect(token)
        #expect(await eventually { await members[0].1.downs == 1 })
        await members[0].0.stop()
        #expect(await eventually { await again.1.seats == [1] })

        members[1].0.send("nonsense", link: 1, answered: false)
        #expect(await eventually { await members[1].1.ended == .refused })

        // Around the connection's own pacing: straight through the socket.
        let socket = WatchURLTransport().open(invite.socketURL(member: randomToken()))
        for number in 0..<61 { try? await socket.send(WatchUp.clock(number)) }
        var code: Int?
        while code == nil { do { _ = try await socket.receive() } catch { code = (error as? WatchSocketClosed)?.code } }
        #expect(code == WatchEnd.tooFast.rawValue)

        // Who was sent away did not come back.
        try await Task.sleep(for: .seconds(1.5))
        for log in [members[1].1, fifth.1] { #expect(await log.downs == 0) }
        for connection in members.map(\.0) + [again.0, fifth.0] { await connection.stop() }
    }

    @Test func messagesKeepTheirOrderAndOldOnesDieWithTheirConnection() async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let connection = WatchConnection(url: server.invite().socketURL(member: randomToken()))
        let log = EventLog(connection)
        await connection.start()
        #expect(await eventually { await log.links == [1] })
        for number in 0..<12 { connection.send(WatchUp.send("n\(number)"), link: 1, answered: true) }
        #expect(await eventually { await log.bodies == (0..<12).map { "n\($0)" } })

        await connection.reconnectNow()
        #expect(await eventually(within: 2) { await log.links == [1, 2] })
        connection.send(WatchUp.send("late"), link: 1, answered: true)
        connection.send(WatchUp.send("fresh"), link: 2, answered: true)
        #expect(await eventually { await log.bodies.last == "fresh" })
        #expect(await !log.bodies.contains("late"))
        #expect(await log.seats == [1, 1])

        // Both clocks are this Mac's, so the estimate can be checked against the truth.
        let truth = Date().timeIntervalSince1970 * 1000 - WatchClock.local()
        #expect(abs(try #require(await log.offsets.last) - truth) < 20)
        await connection.stop()
    }

    @Test func triesAgainAfterGrowingPauses() async throws {
        let transport = ScriptedTransport(nil)
        let connection = WatchConnection(url: URL(string: "ws://127.0.0.1:1")!, transport: transport)
        await connection.start()
        #expect(await eventually(within: 10) { transport.times.count >= 4 })
        await connection.stop()
        let gaps = zip(transport.times, transport.times.dropFirst()).map { $0.duration(to: $1) / .milliseconds(1) }
        // No upper limit for each: a busy Mac makes any of them longer.
        for (gap, delay) in zip(gaps, WatchConnection.delays) { #expect(gap >= delay * 0.75) }
        let count = transport.times.count
        try await Task.sleep(for: .seconds(1))
        #expect(transport.times.count == count)
    }

    @Test(arguments: [
        [], [#"{"t":"hello there"}"#, "", #"{"t":"clock","c":1,"now":5}"#],
        [#"{"t":"welcome","seat":1,"now":0,"seats":[1],"last":null}"#],
    ])
    func aServerThatFallsSilentIsLeft(after greeting: [String]) async throws {
        let transport = ScriptedTransport(greeting)
        let connection = WatchConnection(url: URL(string: "ws://127.0.0.1:1")!, transport: transport)
        await connection.start()
        try await Task.sleep(for: .seconds(9))
        #expect(transport.times.count == 1)
        #expect(await eventually(within: 4) { transport.times.count == 2 })
        await connection.stop()
    }

    actor Ending {
        private(set) var came = false
        func come() { came = true }
    }

    /// In a program linked against an older SDK, `receive` never hears that a socket was closed before it was connected;
    /// only the end of the task tells. These tests are linked against the newest one, so a task that never starts and is
    /// told by hand that it ended stands in.
    @Test func theEndOfATaskEndsReceiving() async throws {
        let task = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:1")!)
        let socket = WatchURLTransport.Socket(task)
        /// Not awaited anywhere: it would never return if this broke.
        func receive() -> Ending {
            let ending = Ending()
            Task {
                _ = try? await socket.receive()
                await ending.come()
            }
            return ending
        }
        let waiting = receive()
        try await Task.sleep(for: .milliseconds(200))
        #expect(await !waiting.came)
        socket.urlSession(.shared, task: task, didCompleteWithError: URLError(.cancelled))
        #expect(await eventually(within: 1) { await waiting.came })
        let late = receive()
        #expect(await eventually(within: 1) { await late.came })
    }

    /// With the system's own sockets, which behave differently before they are connected.
    @Test(arguments: [Relay.Mode.deaf, .mute]) func aConnectionStuckHalfwayCanBeGivenUp(_ mode: Relay.Mode) async throws {
        let server = try await LocalRoomServer()
        defer { server.stop() }
        let relay = try await Relay(to: server)
        defer { relay.stop() }
        relay.mode = mode
        let url = relay.invite(server.invite()).socketURL(member: randomToken())

        let socket = WatchURLTransport().open(url)
        let ending = Ending()
        Task {
            _ = try? await socket.receive()
            await ending.come()
        }
        #expect(await eventually { relay.count == 1 })
        try await Task.sleep(for: .seconds(1))
        #expect(await !ending.came)
        socket.close()
        // Not `await task.value`, which would never return if this broke.
        #expect(await eventually(within: 1) { await ending.came })

        // Asked to hurry, it does not wait for the ten seconds.
        var connection: WatchConnection? = WatchConnection(url: url)
        let log = EventLog(connection!)
        await connection!.start()
        #expect(await eventually { relay.count == 2 })
        try await Task.sleep(for: .seconds(1))
        relay.mode = .pass
        await connection!.reconnectNow()
        #expect(await eventually(within: 2) { await log.links.count == 1 })

        // Leaving while stuck leaves nothing behind.
        relay.mode = mode
        await connection!.reconnectNow()
        #expect(await eventually { relay.count == 4 })
        try await Task.sleep(for: .seconds(1))
        await connection!.stop()
        weak let gone = connection
        connection = nil
        #expect(await eventually(within: 2) { gone == nil })
        try await Task.sleep(for: .seconds(1))
        #expect(relay.count == 4)
    }

    @Test func whatThisMemberDoesOvertakesNotices() async throws {
        let transport = ScriptedTransport([#"{"t":"welcome","seat":1,"now":0,"seats":[1],"last":null}"#])
        let connection = WatchConnection(url: URL(string: "ws://127.0.0.1:1")!, transport: transport)
        let log = EventLog(connection)
        await connection.start()
        #expect(await eventually { await log.links == [1] })
        // More than may go at once.
        for number in 0..<20 { connection.send("m\(number)", link: 1, answered: false) }
        for number in 0..<30 { connection.send("s\(number)", link: 1, answered: false, as: .status(to: nil)) }
        connection.send("hello", link: 1, answered: false, as: .hello(to: nil))
        connection.send("last", link: 1, answered: false)
        #expect(await eventually(within: 8) { transport.heard.contains("hello") })
        // Of the notices only the newest of each kind is left, behind everything else.
        #expect(transport.heard.filter { !$0.contains("clock") } == (0..<20).map { "m\($0)" } + ["last", "s29", "hello"])
        await connection.stop()
    }

    @Test func aDumpDoesNotShowTheAddress() {
        let token = randomToken()
        var dumped = ""
        dump(WatchConnection(url: WatchInvite().socketURL(member: token)), to: &dumped)
        #expect(!dumped.contains(token) && !dumped.contains("/v1/rooms"))
    }
}
