// `voice-check person <voice.f32> <folder>`: one VoiceChat driven over stdin/stdout through the test hooks.
@_spi(Check) import ArohaVoice
import Foundation

/// What the hooks saw, from whatever thread calls them.
private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private let loop: [Float]
    private var position = 0
    private var sent: [Chunk] = []
    private var received: [Chunk] = []
    private var played: [Chunk] = []
    private var ducks: [Chunk] = []

    init(loop: [Float]) { self.loop = loop }

    /// The loop never starts over: a late audio thread must not cut a sentence in two, and the comparison finds any
    /// place in the loop.
    func pull(_ buffer: UnsafeMutableBufferPointer<Float>, at time: Double) {
        lock.withLock {
            for index in buffer.indices {
                buffer[index] = loop[position]
                position = position + 1 == loop.count ? 0 : position + 1
            }
            sent.append(Chunk(time: time, seat: 0, rate: sampleRate, samples: Array(buffer)))
        }
    }

    func receive(_ seat: Int, _ samples: UnsafeBufferPointer<Float>, _ rate: Double, _ time: Double) {
        let chunk = Chunk(time: time, seat: seat, rate: rate, samples: Array(samples))
        lock.withLock { received.append(chunk) }
    }

    func play(_ samples: UnsafeBufferPointer<Float>, _ rate: Double, _ time: Double) {
        let chunk = Chunk(time: time, seat: 0, rate: rate, samples: Array(samples))
        lock.withLock { played.append(chunk) }
    }

    /// A duck call is kept as a chunk of one sample: the decibels.
    func duck(_ decibels: Double) {
        let chunk = Chunk(time: HostClock.now, seat: 0, rate: 0, samples: [Float(decibels)])
        lock.withLock { ducks.append(chunk) }
    }

    func write(to folder: URL) throws {
        let all = lock.withLock { [("sent", sent), ("received", received), ("played", played), ("ducks", ducks)] }
        for (name, chunks) in all { try ChunkFile.write(chunks, to: folder.appendingPathComponent(name)) }
    }
}

@MainActor func runPerson(voice: URL, folder: URL) async throws {
    let recorder = Recorder(loop: try RawAudio.read(voice))
    let out = LineWriter(STDOUT_FILENO)
    let audio = VoiceCheckAudio(
        microphone: { recorder.pull($0, at: HostClock.seconds($1)) },
        received: { recorder.receive($0, $1, $2, HostClock.seconds($3)) },
        played: { recorder.play($0, $1, HostClock.seconds($2)) },
        permission: { true },
        relayOnly: false)
    let chat = VoiceChat(
        check: audio,
        send: { out.write(Report(e: .signal, seat: $1, text: $0)) },
        relay: {
            out.write(Report(e: .relay))
            return nil
        },
        duck: { recorder.duck($0) })

    let (commands, continuation) = AsyncStream.makeStream(of: Command.self)
    // A closed stdin means the room is gone; leave at once even if the main thread is stuck.
    readLines(STDIN_FILENO, as: Command.self, each: { continuation.yield($0) }, end: { _exit(0) })

    let watcher = Task {
        var last = ""
        while !Task.isCancelled {
            let people = Dictionary(uniqueKeysWithValues: chat.people.map { (String($0.key), "\($0.value.link)") })
            let capturing = await chat.capturing
            let report = Report(e: .state, people: people, mic: "\(chat.microphone)", capturing: capturing)
            let key = "\(people.sorted { $0.key < $1.key }) \(report.mic ?? "") \(capturing)"
            if key != last {
                last = key
                out.write(report)
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
    out.write(Report(e: .ready))

    for await command in commands {
        switch command.c {
        case .joined: chat.joined(others: command.others ?? [])
        case .join: command.seat.map { chat.personJoined($0) }
        case .leave: command.seat.map { chat.personLeft($0) }
        case .roomLost: chat.roomLost()
        case .signal:
            if let seat = command.seat, let text = command.text { chat.receive(text, from: seat) }
        case .mic: chat.setMicrophone(command.on ?? false)
        case .volume:
            if let seat = command.seat, let volume = command.volume { chat.setVolume(volume, for: seat) }
        case .stats:
            if let seat = command.seat {
                out.write(Report(e: .stats, seat: seat, values: await chat.statistics(of: seat)))
            }
        case .flush:
            try recorder.write(to: folder)
            out.write(Report(e: .flushed))
        case .quit:
            watcher.cancel()
            chat.close()
            return
        }
    }
}
