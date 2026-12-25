// The room: person processes on pipes, seats and signal passing as the watch server does it
// (docs/WATCH_PROTOCOL.md section 3).
import Darwin
import Foundation

/// Process ids of every child, killed when the parent is interrupted. Children also exit on their own when their
/// stdin closes, which covers a parent that is killed outright.
enum Children {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var ids: Set<pid_t> = []
    nonisolated(unsafe) private static var sources: [any DispatchSourceSignal] = []

    static func add(_ id: pid_t) { lock.withLock { _ = ids.insert(id) } }
    static func remove(_ id: pid_t) { lock.withLock { _ = ids.remove(id) } }

    static func guardAgainstInterrupts() {
        signal(SIGPIPE, SIG_IGN)
        for number in [SIGINT, SIGTERM, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler {
                lock.withLock { for id in ids { kill(id, SIGKILL) } }
                _exit(128 + number)
            }
            source.resume()
            sources.append(source)
        }
    }
}

/// Writes one JSON line at a time, from any thread.
final class LineWriter: Sendable {
    private let descriptor: Int32
    private let lock = NSLock()
    init(_ descriptor: Int32) { self.descriptor = descriptor }

    func write(_ value: some Encodable) {
        guard var data = try? JSONEncoder().encode(value) else { return }
        data.append(10)
        lock.withLock {
            data.withUnsafeBytes { bytes in
                var sent = 0
                while sent < bytes.count {
                    let count = Darwin.write(descriptor, bytes.baseAddress! + sent, bytes.count - sent)
                    if count <= 0 { return }
                    sent += count
                }
            }
        }
    }
}

/// Reads JSON lines on a thread of its own; `end` when the other side is gone.
func readLines<Value: Decodable & Sendable>(
    _ descriptor: Int32, as type: Value.Type,
    each: @escaping @Sendable (Value) -> Void, end: @escaping @Sendable () -> Void
) {
    Thread.detachNewThread {
        var pending = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            if count <= 0 { break }
            pending.append(contentsOf: buffer[0 ..< count])
            while let newline = pending.firstIndex(of: 10) {
                if let value = try? JSONDecoder().decode(Value.self, from: pending[pending.startIndex ..< newline]) {
                    each(value)
                }
                pending.removeSubrange(pending.startIndex ... newline)
            }
        }
        end()
    }
}

/// One person process as the room sees it.
@MainActor final class Person {
    let name: String
    let token: String
    let folder: URL
    let started: Double
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let writer: LineWriter
    private(set) var seat: Int?
    private(set) var ready = false
    private(set) var gone = false
    private(set) var links: [Int: String] = [:]
    private(set) var microphone = "off"
    private(set) var capturing = false
    private(set) var everCaptured = false
    /// When a relay was asked for.
    private(set) var relayAsks: [Double] = []
    private(set) var flushes = 0
    /// WebRTC's counters for whoever is heard on a seat, as last asked for.
    private(set) var statistics: [Int: [String: Double]] = [:]
    fileprivate weak var room: Room?
    var pid: pid_t { process.processIdentifier }

    fileprivate init(name: String, token: String, folder: URL, voice: URL) throws {
        self.name = name
        self.token = token
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        process.executableURL = Bundle.main.executableURL
        process.arguments = ["person", voice.path, folder.path]
        process.standardInput = input
        process.standardOutput = output
        let log = folder.appendingPathComponent("stderr.log")
        _ = FileManager.default.createFile(atPath: log.path, contents: nil)
        process.standardError = try FileHandle(forWritingTo: log)
        writer = LineWriter(input.fileHandleForWriting.fileDescriptor)
        started = HostClock.now
        try process.run()
        Children.add(process.processIdentifier)

        // One stream per person keeps the order of what it says.
        let (stream, continuation) = AsyncStream.makeStream(of: Report.self)
        readLines(output.fileHandleForReading.fileDescriptor, as: Report.self,
                  each: { continuation.yield($0) }, end: { continuation.finish() })
        Task { [weak self] in
            for await report in stream { self?.handle(report) }
            self?.gone = true
        }
    }

    private func handle(_ report: Report) {
        switch report.e {
        case .ready: ready = true
        case .signal:
            if let to = report.seat, let text = report.text { room?.pass(text, from: self, to: to) }
        case .state:
            links = Dictionary(uniqueKeysWithValues: (report.people ?? [:]).compactMap { key, value in
                Int(key).map { ($0, value) }
            })
            microphone = report.mic ?? microphone
            capturing = report.capturing ?? capturing
            if capturing { everCaptured = true }
        case .relay: relayAsks.append(HostClock.now)
        case .stats: report.seat.map { statistics[$0] = report.values ?? [:] }
        case .flushed: flushes += 1
        }
    }

    func send(_ command: Command) {
        if !gone { writer.write(command) }
    }

    func askStatistics(of seat: Int) {
        statistics[seat] = nil
        send(Command(c: .stats, seat: seat))
    }

    fileprivate func take(_ seat: Int?) { self.seat = seat }

    func setMicrophone(_ on: Bool) { send(Command(c: .mic, on: on)) }

    /// kill -9. The room does not learn of it here.
    func kill9() {
        kill(process.processIdentifier, SIGKILL)
        process.waitUntilExit()
        Children.remove(process.processIdentifier)
        gone = true
    }

    func stop() async {
        send(Command(c: .quit))
        for _ in 0 ..< 100 where process.isRunning { try? await Task.sleep(for: .milliseconds(20)) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
        Children.remove(process.processIdentifier)
    }
}

@MainActor final class Room {
    static let hold = 60.0
    private struct Seat {
        var token: String
        var person: Person?                      // nil: gone, the seat is held
        var leftAt = 0.0
    }
    private var seats: [Int: Seat] = [:]
    private(set) var all: [Person] = []
    /// Signals of this pair of names are thrown away: all of them, or only the answers.
    struct Drop {
        var pair: Set<String>
        var answersOnly: Bool
    }
    var drop: Drop?
    /// Offers the pair under `drop` sent, with their attempt numbers.
    private(set) var offers: [(time: Double, attempt: Int)] = []
    /// Which process sat on a seat from when on.
    private(set) var history: [(time: Double, seat: Int, process: String)] = []
    let folder: URL
    private let voices: [String: Voice]

    init(folder: URL, voices: [String: Voice]) {
        self.folder = folder
        self.voices = voices
    }

    /// Starts a process for `name` and waits until it listens. `token` as before means the same member again.
    func start(_ name: String, token: String? = nil) async throws -> Person {
        guard let voice = voices[name] else { throw CheckError("no voice for \(name)") }
        let token = token ?? UUID().uuidString
        let person = try Person(name: name, token: token,
                                folder: folder.appendingPathComponent("\(name)-\(all.count)"), voice: voice.file)
        person.room = self
        all.append(person)
        try await waitUntil(10, "\(name) never got ready (see \(person.folder.path)/stderr.log)") {
            person.ready || person.gone
        }
        guard !person.gone else { throw CheckError("\(name) died at start (see \(person.folder.path)/stderr.log)") }
        return person
    }

    /// Gives `person` a seat: the one its token holds, else the smallest free one, else the one left longest.
    /// `seat` forces another one, as when someone else took the old one meanwhile.
    func connect(_ person: Person, seat forced: Int? = nil) {
        let now = HostClock.now
        let held = seats.first { $0.value.token == person.token }?.key
        let free = (1 ... 4).first { seats[$0].map { $0.person == nil && now - $0.leftAt >= Self.hold } ?? true }
        let oldest = seats.filter { $0.value.person == nil }.min { $0.value.leftAt < $1.value.leftAt }?.key
        guard let seat = forced ?? held ?? free ?? oldest else { return }
        if let held, held != seat { seats[held] = nil }
        // The same token again replaces the old connection: the others hear `join` without `leave`.
        seats[seat]?.person?.take(nil)
        seats[seat] = Seat(token: person.token, person: person)
        person.take(seat)
        history.append((now, seat, person.folder.lastPathComponent))
        let others = seats.compactMap { $0.key != seat && $0.value.person != nil ? $0.key : nil }.sorted()
        person.send(Command(c: .joined, others: others))
        for other in others { seats[other]?.person?.send(Command(c: .join, seat: seat)) }
    }

    /// The room connection of `person` breaks (the process may live on).
    func disconnect(_ person: Person) {
        guard let seat = person.seat else { return }
        seats[seat]?.person = nil
        seats[seat]?.leftAt = HostClock.now
        person.take(nil)
        person.send(Command(c: .roomLost))
        for other in seats.values { other.person?.send(Command(c: .leave, seat: seat)) }
    }

    /// Passed only between two connected members; a message to an empty seat is dropped.
    fileprivate func pass(_ text: String, from sender: Person, to seat: Int) {
        guard let from = sender.seat, let receiver = seats[seat]?.person else { return }
        if let drop, drop.pair == [sender.name, receiver.name] {
            struct Signal: Decodable { var t: String; var n: Int? }
            let signal = try? JSONDecoder().decode(Signal.self, from: Data(text.utf8))
            if signal?.t == "offer", let attempt = signal?.n { offers.append((HostClock.now, attempt)) }
            if !drop.answersOnly || signal?.t == "answer" { return }
        }
        receiver.send(Command(c: .signal, seat: from, text: text))
    }

    /// Which process was last to sit on `seat` at `time`.
    nonisolated static func owner(_ seat: Int, at time: Double,
                                  in history: [(time: Double, seat: Int, process: String)]) -> String? {
        history.last { $0.seat == seat && $0.time <= time }?.process
    }

    func waitUntil(_ timeout: Double, _ failure: @autoclosure () -> String, _ condition: () -> Bool) async throws {
        let deadline = HostClock.now + timeout
        while !condition() {
            guard HostClock.now < deadline else { throw CheckError(failure()) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Every one of `people` shows each of the others as connected.
    func connected(_ people: [Person]) -> Bool {
        people.allSatisfy { person in
            people.allSatisfy { other in
                other === person || other.seat.map { person.links[$0] == "connected" } == true
            }
        }
    }

    var states: String {
        all.filter { !$0.gone }.map { "\($0.name)(seat \($0.seat ?? 0), mic \($0.microphone)): \($0.links.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))" }
            .joined(separator: "; ")
    }

    func waitConnected(_ people: [Person], within timeout: Double) async throws {
        try await waitUntil(timeout, "not connected after \(Int(timeout)) s: \(states)") { connected(people) }
    }

    /// Makes every living person write down what it recorded.
    func flush() async throws {
        let alive = all.filter { !$0.gone }
        let wanted = alive.map { $0.flushes + 1 }
        for person in alive { person.send(Command(c: .flush)) }
        try await waitUntil(10, "a person did not write its files") {
            zip(alive, wanted).allSatisfy { $0.flushes >= $1 || $0.gone }
        }
    }

    /// WebRTC's counters of every pair among `people`, by listener and speaker name ("A<-B").
    func statistics(_ people: [Person]) async throws -> [String: [String: Double]] {
        let pairs = people.flatMap { listener in
            people.compactMap { speaker in
                speaker === listener ? nil : speaker.seat.map { (listener: listener, speaker: speaker.name, seat: $0) }
            }
        }
        for pair in pairs { pair.listener.askStatistics(of: pair.seat) }
        try await waitUntil(5, "a person did not give its counters") {
            pairs.allSatisfy { $0.listener.statistics[$0.seat] != nil }
        }
        return Dictionary(uniqueKeysWithValues: pairs.map {
            ("\($0.listener.name)<-\($0.speaker)", $0.listener.statistics[$0.seat] ?? [:])
        })
    }

    /// Everybody writes down what it has and leaves; who sat where goes next to the recordings.
    func close() async {
        try? await flush()
        let taken = history.map { "\($0.time) seat \($0.seat) \($0.process)" }.joined(separator: "\n")
        try? taken.write(to: folder.appendingPathComponent("seats.txt"), atomically: true, encoding: .utf8)
        for person in all where !person.gone { await person.stop() }
    }
}
