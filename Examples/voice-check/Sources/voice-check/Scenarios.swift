// The scenarios. Each drives a room of its own, then judges what the people recorded.
import Foundation

/// What one person wrote down.
struct Record: Sendable {
    var name: String
    var sent: [Chunk]
    var received: [Chunk]
    var played: [Chunk]
    var ducks: [(time: Double, decibels: Double)]

    init(name: String, folder: URL) throws {
        self.name = name
        sent = try ChunkFile.read(folder.appendingPathComponent("sent"))
        received = try ChunkFile.read(folder.appendingPathComponent("received"))
        played = try ChunkFile.read(folder.appendingPathComponent("played"))
        ducks = try ChunkFile.read(folder.appendingPathComponent("ducks")).map { ($0.time, Double($0.samples.first ?? 0)) }
    }
}

/// The records of one room and the seats people had. People are told apart by process (folder name): a restarted
/// person is someone new, and the dead one's connection may still be rendering on its old seat.
struct Evidence: Sendable {
    var records: [String: Record]                // by process
    var seats: [(time: Double, seat: Int, process: String)]
    var sentences: [String: Sentence]

    /// What `listener` received from the process `speaker`, whatever seat that was then.
    func chunks(_ listener: String, from speaker: String) -> [Chunk] {
        (records[listener]?.received ?? []).filter { Room.owner($0.seat, at: $0.time, in: seats) == speaker }
    }

    func heard(_ listener: String, from speaker: String) -> Timeline { Timeline(chunks(listener, from: speaker)) }
    func said(_ process: String) -> Timeline { Timeline(records[process]?.sent ?? []) }

    /// First time after `after` that real sound from `speaker` reached `listener`.
    func firstSound(_ listener: String, from speaker: String, after: Double) -> Double? {
        chunks(listener, from: speaker).filter { $0.time >= after && decibels($0.samples) > -50 }.map(\.time).min()
    }

    /// How much audio arrived in how much time, for a failure line.
    func arrival(_ listener: String, from speaker: String, _ from: Double, _ to: Double) -> String {
        let inside = chunks(listener, from: speaker).filter { $0.time >= from && $0.time < to }
        let audio = inside.reduce(0.0) { $0 + Double($1.samples.count) / $1.rate }
        return String(format: "%d chunks, %.2f s of audio in %.2f s, seats %@", inside.count, audio, to - from,
                      Set(inside.map(\.seat)).sorted().map(String.init).joined(separator: "+"))
    }
}

/// Lines and failures of one scenario.
struct Verdict: Sendable {
    let name: String
    var lines: [String] = []
    var failures: [String] = []

    mutating func note(_ line: String) { lines.append(line) }
    mutating func require(_ passed: Bool, _ pair: String, _ numbers: String) {
        lines.append("\(passed ? "ok  " : "FAIL") \(pair): \(numbers)")
        if !passed { failures.append("\(name) \(pair): \(numbers)") }
    }
}

private func ms(_ seconds: Double) -> String { "\(Int((seconds * 1000).rounded())) ms" }
private func two(_ value: Double) -> String { String(format: "%.2f", value) }
private func db(_ value: Double) -> String { String(format: "%.1f dB", value) }
private func pause(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }

@MainActor struct Scenarios {
    static let names = ["hear", "mic-off", "no-mic", "restart", "room-lost", "blocked", "volume"]
    /// Run only when named.
    static let extra = ["busy"]

    let voices: [String: Voice]
    let work: URL

    func run(_ name: String) async -> Verdict {
        var verdict = Verdict(name: name)
        do {
            switch name {
            case "hear":
                try await hear(["A", "B"], &verdict)
                try await hear(["A", "B", "C", "D"], &verdict)
            case "mic-off": try await microphoneOff(&verdict)
            case "no-mic": try await noMicrophone(&verdict)
            case "restart":
                try await restart(sameSeat: true, &verdict)
                try await restart(sameSeat: false, &verdict)
            case "room-lost": try await roomLost(&verdict)
            case "blocked": try await blocked(&verdict)
            case "volume": try await volume(&verdict)
            case "busy": try await busy(&verdict)
            default: verdict.require(false, name, "no such scenario")
            }
        } catch {
            verdict.require(false, "-", "\(error)")
        }
        if !verdict.failures.isEmpty { keep(&verdict) }
        return verdict
    }

    /// The next run replaces the work folder, so what failed is copied aside, with its lines.
    private func keep(_ verdict: inout Verdict) {
        let failed = URL(fileURLWithPath: "/tmp/aroha-voice/check-failed/\(Int(Date().timeIntervalSince1970))-\(verdict.name)")
        let files = FileManager.default
        do {
            try files.createDirectory(at: failed, withIntermediateDirectories: true)
            for room in try files.contentsOfDirectory(atPath: work.path) where room.hasPrefix(verdict.name) {
                try files.copyItem(at: work.appendingPathComponent(room), to: failed.appendingPathComponent(room))
            }
            try verdict.lines.joined(separator: "\n")
                .write(to: failed.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
            verdict.note("recordings kept in \(failed.path)")
        } catch {
            verdict.note("recordings not kept: \(error)")
        }
    }

    // MARK: - Helpers

    private func withRoom(_ label: String, _ body: (Room) async throws -> Void) async throws {
        let room = Room(folder: work.appendingPathComponent(label), voices: voices)
        do {
            try await body(room)
        } catch {
            await room.close()
            throw error
        }
        await room.close()
    }

    /// People in seats 1, 2, … in the order given, all connected.
    private func gather(_ room: Room, _ names: [String], microphones on: [String]) async throws -> [Person] {
        var people: [Person] = []
        for name in names { people.append(try await room.start(name)) }
        for person in people { room.connect(person) }
        for person in people where on.contains(person.name) { person.setMicrophone(true) }
        try await room.waitConnected(people, within: 12)
        return people
    }

    private func evidence(_ room: Room) async throws -> Evidence {
        try await room.flush()
        let processes = room.all.filter { !$0.gone }.map { (key: $0.folder.lastPathComponent, name: $0.name, folder: $0.folder) }
        return try await load(processes, seats: room.history)
    }

    nonisolated private func load(_ processes: [(key: String, name: String, folder: URL)],
                                  seats: [(time: Double, seat: Int, process: String)]) async throws -> Evidence {
        var records: [String: Record] = [:]
        for process in processes { records[process.key] = try Record(name: process.name, folder: process.folder) }
        return Evidence(records: records, seats: seats, sentences: voices.mapValues(\.sentence))
    }

    private func key(_ person: Person) -> String { person.folder.lastPathComponent }

    /// Right sentence and, when `delays`, how long it takes.
    nonisolated private func judgePair(_ evidence: Evidence, listener: (key: String, name: String),
                                       speaker: (key: String, name: String), from: Double, to: Double,
                                       delays: Bool, label: String, into verdict: inout Verdict) {
        let pair = "\(label) \(listener.name)<-\(speaker.name)"
        let heard = evidence.heard(listener.key, from: speaker.key)
        let features = Features(heard)
        let identity = Identity(heard, features, from: from, to: to, speaker: speaker.name, sentences: evidence.sentences)
        var numbers = "match \(two(identity.own)), best other sentence \(two(identity.other)), \(db(decibels(heard.slice(from, to))))"
        var passed = identity.passes
        if delays {
            if let delay = Delay(sentFeatures: Features(evidence.said(speaker.key)), received: heard, features: features,
                                 from: from, to: to) {
                numbers += ", delay median \(ms(delay.median)) worst \(ms(delay.worst))"
            } else {
                numbers += ", delay not measurable"
                passed = false
            }
        }
        if !passed { numbers += " [\(evidence.arrival(listener.key, from: speaker.key, from, to))]" }
        verdict.require(passed, pair, numbers)
        if !passed { explain(evidence, listener: listener.key, speaker: speaker, from: from, to: to, into: &verdict) }
    }

    nonisolated private func explain(_ evidence: Evidence, listener: String, speaker: (key: String, name: String),
                                     from: Double, to: Double, into verdict: inout Verdict) {
        guard let sentence = evidence.sentences[speaker.name] else { return }
        for line in diagnosis(received: evidence.chunks(listener, from: speaker.key),
                              said: evidence.records[speaker.key]?.sent ?? [], speaker: sentence, from: from, to: to) {
            verdict.note(line)
        }
    }

    nonisolated private func judge(_ evidence: Evidence, pairs: [((key: String, name: String), (key: String, name: String))],
                                   from: Double, to: Double, delays: Bool, label: String,
                                   _ verdict: Verdict) async -> Verdict {
        var verdict = verdict
        for (listener, speaker) in pairs {
            judgePair(evidence, listener: listener, speaker: speaker, from: from, to: to, delays: delays,
                      label: label, into: &verdict)
        }
        return verdict
    }

    private func pairs(_ people: [Person]) -> [((key: String, name: String), (key: String, name: String))] {
        people.flatMap { listener in
            people.filter { $0 !== listener }.map { ((key(listener), listener.name), (key($0), $0.name)) }
        }
    }

    // MARK: - 1

    private func hear(_ names: [String], _ verdict: inout Verdict) async throws {
        try await withRoom("hear-\(names.count)") { room in
            let before = Probe.defaultDevicesRunning()
            let started = HostClock.now
            let people = try await gather(room, names, microphones: names)
            try await pause(1)
            let atStart = try await room.statistics(people)
            let from = HostClock.now
            let used = people.map { Probe.cpuSeconds($0.pid) }
            var opened: Set<pid_t> = []
            var during = (input: false, output: false)
            var known = true
            for _ in 0 ..< 5 {
                try await pause(1)
                if let open = Probe.withOpenAudio(Set(people.map(\.pid))) { opened.formUnion(open) } else { known = false }
                let running = Probe.defaultDevicesRunning()
                during = (during.input || running.input, during.output || running.output)
            }
            let to = HostClock.now
            let cpu = zip(people, used).map { (Probe.cpuSeconds($0.pid) - $1) / (to - from) * 100 }
            let atEnd = try await room.statistics(people)
            let evidence = try await evidence(room)
            verdict = await judge(evidence, pairs: pairs(people), from: from, to: to, delays: true,
                                  label: "\(names.count) people", verdict)
            judgeCounters(atStart, atEnd, label: "\(names.count) people", &verdict)
            let first = pairs(people).compactMap { listener, speaker in
                evidence.firstSound(listener.key, from: speaker.key, after: started)
            }.max()
            let label = "\(names.count) people"
            let heardAfter = first.map { ms($0 - started) } ?? "-"
            verdict.note("\(label): every pair heard \(heardAfter) after the first process started")
            let shares = zip(people, cpu).map { "\($0.name) \(String(format: "%.1f%%", $1))" }.joined(separator: ", ")
            verdict.note("\(label): CPU of one core per process \(shares)")
            let count = known ? "\(opened.count)" : "unknown number of"
            let devices = "before \(before.input)/\(before.output), during \(during.input)/\(during.output)"
            verdict.require(known && opened.isEmpty, "\(label), real audio devices",
                            "\(count) person processes with audio running; default input/output running for anyone: \(devices)")
        }
    }

    /// Missing sound that WebRTC filled in, its jitter buffer and lost packets, over one stretch for every pair.
    /// The concealed share is only judged while the Mac is not overloaded (more runnable threads than cores).
    private func judgeCounters(_ start: [String: [String: Double]], _ end: [String: [String: Double]], label: String,
                               _ verdict: inout Verdict) {
        var loads = [0.0]
        getloadavg(&loads, 1)
        let overloaded = loads[0] > Double(ProcessInfo.processInfo.activeProcessorCount)
        for (pair, last) in end.sorted(by: { $0.key < $1.key }) {
            let first = start[pair] ?? [:]
            func grown(_ name: String) -> Double { (last[name] ?? 0) - (first[name] ?? 0) }
            let total = grown("totalSamplesReceived")
            guard total > 0 else {
                verdict.require(false, "\(label) \(pair) counters", "none, or no sound received")
                continue
            }
            let concealed = (grown("concealedSamples") - grown("silentConcealedSamples")) / total
            let buffered = grown("jitterBufferDelay") / max(1, grown("jitterBufferEmittedCount"))
            var numbers = String(format: "concealed %.2f%% (silent concealment aside), stretched %.2f%%, squeezed %.2f%%, ",
                                 concealed * 100, grown("insertedSamplesForDeceleration") / total * 100,
                                 grown("removedSamplesForAcceleration") / total * 100)
            numbers += "\(Int(grown("concealmentEvents"))) concealments, jitter buffer \(ms(buffered)), "
            numbers += "lost \(Int(grown("packetsLost"))) of \(Int(grown("packetsReceived") + grown("packetsLost"))) packets, "
            numbers += "load \(two(loads[0]))"
            if overloaded {
                verdict.note("    \(label) \(pair) counters, not judged, Mac overloaded: \(numbers)")
            } else {
                verdict.require(concealed < 0.01, "\(label) \(pair) counters", numbers)
            }
        }
    }

    // MARK: - busy (only when named)

    /// Damaged speech or damaged measurement: two people talk for 20 s while this program keeps four threads of the
    /// Mac busy. Read the match of each 5 s against WebRTC's own counters and the audio threads' waits.
    private func busy(_ verdict: inout Verdict) async throws {
        try await withRoom("busy") { room in
            let people = try await gather(room, ["A", "B"], microphones: ["A", "B"])
            try await pause(1)
            let atStart = try await room.statistics(people)
            let from = HostClock.now
            let until = from + 20
            // Normal priority, no memory, over by themselves.
            for _ in 0 ..< 4 { Thread.detachNewThread { while HostClock.now < until {} } }
            try await pause(20)
            let to = HostClock.now
            let atEnd = try await room.statistics(people)
            let evidence = try await evidence(room)
            judgeCounters(atStart, atEnd, label: "busy", &verdict)
            for part in 0 ..< 4 {
                let start = from + Double(part) * 5
                verdict = await judge(evidence, pairs: pairs(people), from: start, to: start + 5, delays: true,
                                      label: "busy \(part * 5)-\(part * 5 + 5) s", verdict)
            }
            for (listener, speaker) in pairs(people) {
                verdict.note("busy \(listener.name)<-\(speaker.name), all 20 s:")
                explain(evidence, listener: listener.key, speaker: speaker, from: from, to: to, into: &verdict)
            }
        }
    }

    // MARK: - 2

    private func microphoneOff(_ verdict: inout Verdict) async throws {
        try await withRoom("mic-off") { room in
            let people = try await gather(room, ["A", "B", "C"], microphones: ["A", "B", "C"])
            let a = people[0], b = people[1], c = people[2]
            try await pause(2)
            let off = HostClock.now
            a.setMicrophone(false)
            try await pause(0.5)
            let capturing = a.capturing
            try await pause(3)
            let on = HostClock.now
            verdict.require(!capturing && !a.capturing, "A off", "capturing \(capturing) after 0.5 s, \(a.capturing) after 3.5 s")
            a.setMicrophone(true)
            try await pause(4.5)
            let end = HostClock.now
            let evidence = try await evidence(room)
            for listener in [b, c] {
                let chunks = evidence.chunks(key(listener), from: key(a))
                let silent = chunks.filter { $0.time >= off + 0.5 && $0.time < on }.map { decibels($0.samples) }.max() ?? -200
                let last = chunks.filter { $0.time >= off && $0.time < on && decibels($0.samples) > -70 }.map(\.time).max()
                verdict.require(silent < -70, "off \(listener.name)<-A",
                                "last sound \(ms((last ?? off) - off)) after off, loudest after 0.5 s \(db(silent))")
                if let first = evidence.firstSound(key(listener), from: key(a), after: on) {
                    verdict.require(first - on <= 3, "on again \(listener.name)<-A", "heard after \(ms(first - on))")
                } else {
                    verdict.require(false, "on again \(listener.name)<-A", "not heard again in \(ms(end - on))")
                }
            }
            let others = pairs([b, c])
            verdict = await judge(evidence, pairs: others, from: off + 0.5, to: on, delays: false, label: "while A off", verdict)
            let back = [b, c].map { ((key($0), $0.name), (key(a), a.name)) }
            verdict = await judge(evidence, pairs: back, from: on + 1, to: end, delays: false, label: "A on again", verdict)
        }
    }

    // MARK: - 3

    private func noMicrophone(_ verdict: inout Verdict) async throws {
        try await withRoom("no-mic") { room in
            let people = try await gather(room, ["A", "B", "C"], microphones: [])
            try await pause(3)
            let evidence = try await evidence(room)
            for person in people {
                let record = evidence.records[key(person)]
                let pulls = record?.sent.count ?? 0
                let loudest = record?.received.map { decibels($0.samples) }.max() ?? -200
                verdict.require(!person.everCaptured && pulls == 0 && loudest < -70, person.name,
                                "capturing ever \(person.everCaptured), microphone pulls \(pulls), loudest received \(db(loudest))")
            }
        }
    }

    // MARK: - 4

    private func restart(sameSeat: Bool, _ verdict: inout Verdict) async throws {
        let label = sameSeat ? "same seat" : "other seat"
        try await withRoom(sameSeat ? "restart-same" : "restart-other") { room in
            let people = try await gather(room, ["A", "B", "C"], microphones: ["A", "B", "C"])
            let a = people[0], b = people[1], c = people[2]
            try await pause(2.5)
            let killed = HostClock.now
            let oldSeat = c.seat
            c.kill9()
            // Same token and a room that has not noticed the death yet: `join` without `leave`.
            // Otherwise the room notices, keeps the seat for the old token, and the newcomer gets another.
            if !sameSeat { room.disconnect(c) }
            try await pause(3)
            let again = try await room.start("C", token: sameSeat ? c.token : nil)
            room.connect(again)
            again.setMicrophone(true)
            verdict.require((again.seat == oldSeat) == sameSeat, "\(label) seat", "was \(oldSeat ?? 0), now \(again.seat ?? 0)")
            try await room.waitConnected([a, b, again], within: 15)
            try await pause(5)
            let end = HostClock.now
            let evidence = try await evidence(room)
            let started = again.started
            for (listener, speaker) in [(a, again), (b, again), (again, a), (again, b)] {
                let pair = "\(label) \(listener.name)<-\(speaker.name)"
                if let first = evidence.firstSound(key(listener), from: key(speaker),
                                                   after: speaker === again || listener === again ? started : killed) {
                    verdict.require(first - started <= 10, pair, "heard \(ms(first - started)) after the new start")
                } else {
                    verdict.require(false, pair, "not heard in \(ms(end - started)) after the new start")
                }
            }
            verdict = await judge(evidence, pairs: pairs([a, b, again]), from: end - 4, to: end, delays: false,
                                  label: "\(label), at the end", verdict)
            verdict = await unbroken(evidence, pairs: pairs([a, b]), from: killed - 1, to: end, label: label, verdict)
        }
    }

    nonisolated private func unbroken(_ evidence: Evidence, pairs: [((key: String, name: String), (key: String, name: String))],
                                      from: Double, to: Double, label: String, _ verdict: Verdict) async -> Verdict {
        var verdict = verdict
        for (listener, speaker) in pairs {
            let pair = "\(label) \(listener.name)<-\(speaker.name)"
            let heard = evidence.heard(listener.key, from: speaker.key)
            let said = evidence.said(speaker.key)
            // The delay just before the trouble says when each word was due.
            guard let delay = Delay(sentFeatures: Features(said), received: heard, features: Features(heard),
                                    from: from - 1.5, to: from + 1.5) else {
                verdict.require(false, pair, "not heard before the break, nothing to measure")
                explain(evidence, listener: listener.key, speaker: speaker, from: from - 1.5, to: to, into: &verdict)
                continue
            }
            let gap = breaks(received: heard, sent: said, delay: delay.median, from: from, to: to - 0.1).longest
            verdict.require(gap <= 0.2, pair, "longest break \(ms(gap)) in \(two(to - from)) s")
            if gap > 0.2 { explain(evidence, listener: listener.key, speaker: speaker, from: from, to: to, into: &verdict) }
        }
        return verdict
    }

    // MARK: - 5

    private func roomLost(_ verdict: inout Verdict) async throws {
        try await withRoom("room-lost") { room in
            let people = try await gather(room, ["A", "B", "C"], microphones: ["A", "B", "C"])
            let a = people[0]
            try await pause(3)
            let lost = HostClock.now
            room.disconnect(a)
            try await pause(5)
            room.connect(a, seat: 4)
            try await room.waitConnected(people, within: 10)
            try await pause(3)
            let end = HostClock.now
            let evidence = try await evidence(room)
            verdict.note("A was off the room for 5 s, back on seat \(a.seat ?? 0)")
            verdict = await unbroken(evidence, pairs: pairs(people), from: lost - 0.5, to: end, label: "room lost", verdict)
        }
    }

    // MARK: - 6

    private func blocked(_ verdict: inout Verdict) async throws {
        try await allSignalsLost(&verdict)
        try await answersLost(&verdict)
    }

    /// Three people, one pair whose signals the room throws away from the start.
    private func blockedRoom(_ room: Room, drop: Room.Drop) async throws -> [Person] {
        room.drop = drop
        var people: [Person] = []
        for name in ["A", "B", "C"] { people.append(try await room.start(name)) }
        for person in people { room.connect(person) }
        for person in people { person.setMicrophone(true) }
        return people
    }

    private func shows(_ person: Person, _ other: Person) -> String { other.seat.flatMap { person.links[$0] } ?? "nothing" }

    private func unreachable(_ a: Person, _ b: Person) -> Bool {
        shows(a, b) == "unreachable" && shows(b, a) == "unreachable"
    }

    /// Allowed again, the pair must find each other by itself and hear each other.
    private func recovers(_ room: Room, _ a: Person, _ b: Person, label: String, _ verdict: inout Verdict) async throws {
        room.drop = nil
        let allowed = HostClock.now
        try await room.waitUntil(40, "A-B not connected 40 s after signals were allowed: \(room.states)") {
            room.connected([a, b])
        }
        verdict.note("\(label): A-B connected \(two(HostClock.now - allowed)) s after signals were allowed")
        try await pause(1)
        let again = HostClock.now
        try await pause(3.5)
        let end = HostClock.now
        let after = try await evidence(room)
        verdict = await judge(after, pairs: pairs([a, b]), from: again, to: end, delays: false,
                              label: "\(label), allowed again", verdict)
    }

    /// Nothing gets through, so there is no attempt that could fail: no relay is asked for.
    private func allSignalsLost(_ verdict: inout Verdict) async throws {
        try await withRoom("blocked-all") { room in
            let people = try await blockedRoom(room, drop: .init(pair: ["A", "B"], answersOnly: false))
            let a = people[0], b = people[1], c = people[2]
            let began = HostClock.now
            try await room.waitUntil(20, "A-B not unreachable after 20 s: \(room.states)") { unreachable(a, b) }
            verdict.note("all lost: A-B unreachable after \(two(HostClock.now - began)) s")
            try await room.waitConnected([a, c], within: 5)
            try await room.waitConnected([b, c], within: 5)
            let from = HostClock.now
            try await pause(4)
            let to = HostClock.now
            let asks = people.map(\.relayAsks.count)
            verdict.require(asks == [0, 0, 0], "all lost, relay requests", "A \(asks[0]), B \(asks[1]), C \(asks[2]) (0 each)")
            verdict.require(unreachable(a, b), "all lost, A-B while blocked",
                            "A shows \(shows(a, b)), B shows \(shows(b, a))")
            let during = try await evidence(room)
            verdict = await judge(during, pairs: pairs([a, c]) + pairs([b, c]), from: from, to: to, delays: false,
                                  label: "all lost, others", verdict)
            try await recovers(room, a, b, label: "all lost", &verdict)
        }
    }

    /// Offers arrive but no answer does: the direct attempt fails, each side asks for a relay once, is refused and
    /// asks no more for 60 s although attempts go on.
    private func answersLost(_ verdict: inout Verdict) async throws {
        try await withRoom("blocked-answers") { room in
            let people = try await blockedRoom(room, drop: .init(pair: ["A", "B"], answersOnly: true))
            let a = people[0], b = people[1], c = people[2]
            try await room.waitUntil(10, "no offer between A and B") { !room.offers.isEmpty }
            let offered = room.offers[0].time
            try await room.waitUntil(20, "A-B not unreachable after 20 s: \(room.states)") { unreachable(a, b) }
            let shown = HostClock.now - offered
            verdict.require(shown <= 8 + 5 + 0.5, "answers lost, unreachable",
                            "\(two(shown)) s after the first offer (at most 8 + 5)")
            try await room.waitConnected([a, c], within: 5)
            try await room.waitConnected([b, c], within: 5)
            guard let refused = (a.relayAsks + b.relayAsks).max() else {
                verdict.require(false, "answers lost, relay requests", "none at all")
                return
            }
            // Retries come 15 s and then 30 s after giving up. Signals are allowed again only once the second one is out.
            @MainActor func retries() -> Set<Int> { Set(room.offers.filter { $0.time > refused }.map(\.attempt)) }
            try await room.waitUntil(65, "no second retry within 65 s of the refusal: \(retries().count) seen") {
                retries().count >= 2
            }
            let attempts = retries().count
            let waited = HostClock.now - refused
            try await recovers(room, a, b, label: "answers lost", &verdict)
            try await room.waitUntil(65, "") { HostClock.now - refused >= 60 }
            let within = people.map { person in person.relayAsks.filter { $0 <= refused + 60 }.count }
            verdict.require(within == [1, 1, 0], "answers lost, relay requests within 60 s of the refusal",
                            "A \(within[0]), B \(within[1]) (1 each), C \(within[2]) (0); "
                                + "\(attempts) further attempts in the first \(two(waited)) s")
        }
    }

    // MARK: - 7

    private func volume(_ verdict: inout Verdict) async throws {
        guard let voice = voices["A"] else { return }
        try await withRoom("volume") { room in
            // Only A speaks, so B's mix is A alone.
            let people = try await gather(room, ["A", "B"], microphones: ["A"])
            let a = people[0], b = people[1]
            try await pause(1.5)
            var windows: [(volume: Double, from: Double, to: Double)] = []
            for volume in [1.0, 0, 2] {
                b.send(Command(c: .volume, seat: a.seat, volume: volume))
                try await pause(0.4)
                let from = HostClock.now
                // One whole loop: the same words in every window. A Timeline may place sound up to 50 ms before it was
                // rendered (see its init), so the window ends that long before the next volume is sent.
                try await pause(voice.period + 0.05)
                windows.append((volume, from, HostClock.now - 0.05))
            }
            let off = HostClock.now
            a.setMicrophone(false)
            try await pause(2.5)
            let evidence = try await evidence(room)
            guard let listener = evidence.records[key(b)], let speaker = evidence.records[key(a)] else { return }
            let heard = evidence.heard(key(b), from: key(a))
            let mix = Timeline(listener.played)
            let levels = windows.map { window in
                (volume: window.volume, received: decibels(heard.slice(window.from, window.to)),
                 played: decibels(mix.slice(window.from, window.to)))
            }
            let unit = levels[0].played - levels[0].received
            for level in levels {
                let gain = level.played - level.received
                let numbers = "received \(db(level.received)), played \(db(level.played))"
                let passed: Bool = switch level.volume {
                case 0: level.played < -70
                case 1: abs(gain) <= 3
                default: abs(gain - unit - 6) <= 2
                }
                verdict.require(passed && level.received > -40, "volume \(Int(level.volume)) B<-A", numbers)
            }
            // Volume 0 is digital silence. Anything else says where in its window it is: an edge or a leak.
            let muted = mix.slice(windows[1].from, windows[1].to)
            if let first = muted.firstIndex(where: { $0 != 0 }), let last = muted.lastIndex(where: { $0 != 0 }) {
                verdict.note("    volume 0: sound from \(ms(Double(first - muted.startIndex) / sampleRate)) "
                    + "to \(ms(Double(last - muted.startIndex) / sampleRate)) of a \(ms(windows[1].to - windows[1].from)) window")
            }
            let spread = (levels.map(\.received).max() ?? 0) - (levels.map(\.received).min() ?? 0)
            verdict.require(spread <= 3, "received unchanged", "spread \(db(spread))")

            let start = windows[0].from
            let lowest = listener.ducks.filter { $0.time >= start && $0.time < off }.map(\.decibels).min() ?? 0
            let before = listener.ducks.last { $0.time < off }?.decibels ?? 0
            verdict.require(min(lowest, before) <= -5, "duck while A speaks", "B reached \(db(min(lowest, before)))")
            let final = listener.ducks.last
            verdict.require(final?.decibels == 0, "duck after A stopped",
                            "last call \(db(final?.decibels ?? .nan)), \(ms((final?.time ?? off) - off)) after off")
            let own = speaker.ducks.map(\.decibels).min() ?? 0
            verdict.require(own == 0, "own voice", "A's lowest duck call \(db(own))")
        }
    }
}
