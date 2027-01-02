import Foundation
import os
import Testing
@_spi(Check) @testable import ArohaVoice

/// Whole VoiceChats in one process, connected over 127.0.0.1. No device is opened: `VoiceCheckAudio` stands in.
@Suite(.serialized) @MainActor struct VoiceChatTests {
    @Test func friendsHearEachOtherOnlyWhileTheMicrophoneIsOn() async throws {
        let room = Room()
        let anna = room.enter(1, tone: 440), ben = room.enter(2, tone: 660)
        try await until { anna.link(2) == .connected && ben.link(1) == .connected }
        try await pause(0.3)
        #expect(await !anna.chat.capturing)
        #expect(ben.sound.level(from: 1) < 0.001)

        anna.chat.setMicrophone(true)
        try await until { ben.sound.hears(440, from: 1) }
        #expect(anna.chat.microphone == .on)
        #expect(await anna.chat.capturing)
        try await until { ben.chat.people[1]?.isSpeaking == true && anna.chat.isSpeaking }
        try await until { ben.sound.decibels == -6 }
        #expect(anna.sound.decibels == 0, "my own voice does not turn my film down")
        #expect(await !ben.chat.capturing)

        anna.chat.setMicrophone(false)
        try await until { ben.sound.level(from: 1) < 0.001 }
        #expect(await !anna.chat.capturing)
        let pulled = anna.sound.pulled
        try await until { ben.chat.people[1]?.isSpeaking == false && ben.sound.decibels == 0 }
        #expect(anna.sound.pulled == pulled, "nothing is read from a closed microphone")
        #expect(anna.chat.microphone == .off && !anna.chat.isSpeaking)

        anna.chat.setMicrophone(true)
        ben.chat.setMicrophone(true)
        try await until { ben.sound.hears(440, from: 1) && anna.sound.hears(660, from: 2) }
        room.close()
    }

    /// Ben hears the same hiss from a microphone that is cleaned and from one that is not.
    @Test func theNoiseOfTheRoomStaysThere() async throws {
        let room = Room()
        let anna = room.enter(1, tone: nil, cleans: true), ben = room.enter(2, tone: 660), cleo = room.enter(3, tone: nil)
        anna.chat.setMicrophone(true)
        cleo.chat.setMicrophone(true)
        try await until { ben.sound.level(from: 3) > 0.0015 && anna.sound.pulled > 3 * 48000 }
        #expect(ben.link(1) == .connected)
        #expect(ben.sound.level(from: 1) < 0.0003)
        room.close()
    }

    @Test func threeFriendsAndTheirSeats() async throws {
        let room = Room()
        let anna = room.enter(1, tone: 440), ben = room.enter(2, tone: 660), cleo = room.enter(3, tone: 880)
        let all = [anna, ben, cleo]
        for person in all { person.chat.setMicrophone(true) }
        try await until { all.allSatisfy { me in all.allSatisfy { $0.seat == me.seat || me.sound.hears($0.tone, from: $0.seat) } } }

        // Ben's room connection breaks and he gets another seat. The voices do not stop for that.
        anna.chat.setVolume(0.5, for: 2)
        try await until { anna.chat.people[2]?.volume == 0.5 }
        room.leave(ben)
        try await until { anna.chat.people[2] == nil }
        try await pause(0.3)
        #expect(anna.sound.hears(660, from: 2), "heard on, under the last seat")
        room.enter(ben, at: 4)
        try await until { anna.link(4) == .connected && anna.sound.hears(660, from: 4) && ben.link(1) == .connected }
        #expect(anna.chat.people[4]?.volume == 0.5)

        // Somebody else on Cleo's seat starts afresh.
        anna.chat.setVolume(2, for: 3)
        try await until { anna.chat.people[3]?.volume == 2 }
        room.leave(cleo)
        cleo.chat.close()
        let dora = room.enter(3, tone: 1100)
        dora.chat.setMicrophone(true)
        try await until { anna.sound.hears(1100, from: 3) }
        #expect(anna.chat.people[3]?.volume == 1)
        room.close()
    }

    @Test func volumeChangesWhatIsPlayed() async throws {
        let room = Room()
        let anna = room.enter(1, tone: 440), ben = room.enter(2, tone: 660)
        ben.chat.setVolume(0, for: 1)
        anna.chat.setMicrophone(true)
        try await until { ben.sound.hears(440, from: 1) && ben.chat.people[1]?.isSpeaking == true }
        try await pause(0.5)
        #expect(ben.chat.people[1]?.volume == 0, "set before it was known who sits there")
        #expect(ben.sound.mix < 0.001)
        #expect(ben.sound.decibels == 0, "a silenced friend does not turn the film down")
        ben.chat.setVolume(1, for: 1)
        try await until { ben.sound.mix > 0.1 && ben.sound.decibels == -6 }
        try await pause(0.5)
        let normal = ben.sound.mix
        ben.chat.setVolume(2, for: 1)
        try await until { ben.sound.mix > normal * 1.8 }
        ben.chat.setVolume(7, for: 1)
        try await until { ben.chat.people[1]?.volume == 2 }
        room.close()
    }

    @Test func permission() async throws {
        let room = Room()
        let anna = room.enter(1, tone: 440), ben = room.enter(2, tone: 660)
        try await until { anna.link(2) == .connected && ben.link(1) == .connected }

        anna.sound.allowed = false
        anna.chat.setMicrophone(true)
        try await until { anna.chat.microphone == .denied }
        #expect(await !anna.chat.capturing)

        // Off while the question is open: the answer changes nothing.
        anna.sound.allowed = nil
        anna.chat.setMicrophone(true)
        try await until { anna.chat.microphone == .asking }
        anna.chat.setMicrophone(false)
        anna.sound.allowed = true
        try await pause(0.2)
        #expect(anna.chat.microphone == .off)
        #expect(await !anna.chat.capturing)

        // Off and on again while it is open: one question, and the last wish wins.
        anna.sound.allowed = nil
        let asked = anna.sound.asked
        for on in [true, false, true] { anna.chat.setMicrophone(on) }
        try await until { anna.sound.asked == asked + 1 }
        anna.sound.allowed = true
        try await until { anna.chat.microphone == .on && ben.sound.hears(440, from: 1) }
        #expect(anna.sound.asked == asked + 1)

        for on in [false, true, false, true, false] { anna.chat.setMicrophone(on) }
        try await until { ben.sound.level(from: 1) < 0.001 }
        #expect(anna.chat.microphone == .off)
        #expect(await !anna.chat.capturing)

        // Closed while the question is open.
        anna.sound.allowed = nil
        anna.chat.setMicrophone(true)
        try await until { anna.chat.microphone == .asking }
        anna.chat.close()
        anna.sound.allowed = true
        try await pause(0.2)
        #expect(anna.chat.microphone == .off)
        #expect(await !anna.chat.capturing)
        room.close()
    }

    @Test func theMicrophoneIsOnlyOpenWhileSomebodyIsThere() async throws {
        let room = Room()
        let anna = room.enter(1, tone: 440)
        anna.chat.setMicrophone(true)
        try await until { anna.chat.microphone == .on }
        #expect(await !anna.chat.capturing)
        let ben = room.enter(2, tone: 660)
        try await until { ben.sound.hears(440, from: 1) }
        #expect(await anna.chat.capturing)

        // Ben's app starts anew and does not get through.
        room.passesOnlyHellos = true
        room.leave(ben, silently: true)
        let again = room.enter(2, tone: 660)
        try await until { await !anna.chat.capturing }
        #expect(anna.chat.microphone == .on)
        room.passesOnlyHellos = false
        try await until { again.sound.hears(440, from: 1) }
        #expect(await anna.chat.capturing)
        room.close()
    }

    @Test func theOutputDecidesAboutVoiceProcessing() async throws {
        let speakers = AudioDevice(uid: "speakers", name: "Speakers", transport: .builtIn, terminal: .speaker, hasInput: false, hasOutput: true)
        var jack = speakers, pods = speakers
        (jack.uid, jack.terminal) = ("jack", .headphones)
        (pods.uid, pods.name, pods.transport, pods.terminal) = ("pods", "Pods", .bluetooth, .headphones)
        let output = OSAllocatedUnfairLock(initialState: pods)
        let room = Room()
        let anna = room.enter(1, tone: 440, output: output), ben = room.enter(2, tone: 660)
        func plug(_ device: AudioDevice) {
            output.withLock { $0 = device }
            anna.chat.core.run { $0.devicesChanged() }
        }

        try await until { anna.chat.unsureOutput == VoiceDevice(id: "pods", name: "Pods") }
        anna.chat.setMicrophone(true)
        try await until { ben.sound.hears(440, from: 1) }
        #expect(await anna.chat.core.isProcessing, "unanswered counts as loudspeakers")

        anna.chat.setOutput("pods", isHeadphones: true)
        try await until { await !anna.chat.core.isProcessing }
        try await until { anna.chat.unsureOutput == nil }
        anna.chat.setOutput("pods", isHeadphones: false)
        try await until { await anna.chat.core.isProcessing }

        plug(jack)
        try await until { await !anna.chat.core.isProcessing }
        plug(speakers)
        try await until { await anna.chat.core.isProcessing }
        #expect(anna.chat.unsureOutput == nil)

        // The answer is remembered, and what changes while the microphone is off counts at the next opening.
        anna.chat.setMicrophone(false)
        anna.chat.setOutput("pods", isHeadphones: true)
        plug(pods)
        try await until { anna.chat.microphone == .off }
        #expect(await anna.chat.core.isProcessing, "nothing is rebuilt for a closed microphone")
        anna.chat.setMicrophone(true)
        try await until { await !anna.chat.core.isProcessing }
        #expect(anna.chat.unsureOutput == nil)
        try await until { ben.sound.hears(440, from: 1) }
        room.close()
    }

    @Test func aMicrophoneThatDoesNotOpen() async throws {
        let room = Room()
        let anna = room.enter(1, tone: 440), ben = room.enter(2, tone: 660)
        ben.chat.setMicrophone(true)
        try await until { anna.sound.hears(660, from: 2) }

        anna.chat.core.run { $0.audio?.check?.refusesMicrophone = true }
        anna.chat.setMicrophone(true)
        try await until { anna.chat.microphone == .failed }
        #expect(await !anna.chat.capturing)
        let cycles = anna.sound.cycles
        try await until { anna.sound.cycles > cycles + 20 && anna.sound.hears(660, from: 2) }
        #expect(ben.sound.level(from: 1) < 0.001)

        anna.chat.core.run { $0.audio?.check?.refusesMicrophone = false }
        anna.chat.setMicrophone(true)
        try await until { ben.sound.hears(440, from: 1) }
        #expect(anna.chat.microphone == .on)
        room.close()
    }

    @Test func aNewerConnectionTakesOverUnheard() async throws {
        let room = Room()
        let anna = room.enter(1, tone: 440), ben = room.enter(2, tone: 660)
        for person in [anna, ben] { person.chat.setMicrophone(true) }
        try await until { ben.sound.hears(440, from: 1) && anna.sound.hears(660, from: 2) }
        ben.chat.setVolume(0.5, for: 1)
        try await pause(0.2)

        // Whoever answers asks for a new attempt, as when a relay is about to expire.
        let ids = room.ids
        let (offering, answering) = ids[1]! < ids[2]! ? (anna, ben) : (ben, anna)
        let answers = room.answers
        for person in [anna, ben] { person.sound.startWatching() }
        offering.chat.receive(VoiceSignal(id: ids[answering.seat]!, to: ids[offering.seat]!, kind: .again(1)).text, from: answering.seat)
        try await until { room.answers > answers }
        // Switched after the change, while the replaced connection is still open.
        try await pause(1.1)
        anna.chat.setMicrophone(false)
        try await until { ben.sound.level(from: 1) < 0.001 }
        #expect(ben.sound.longestSilence < 10, "in turns of 10 ms, before that")
        anna.chat.setMicrophone(true)
        try await until { await anna.chat.capturing }
        // Long enough for it to be closed.
        for _ in 0..<25 {
            try await pause(0.1)
            #expect(anna.link(2) == .connected && ben.link(1) == .connected)
            #expect(await anna.chat.capturing)
        }
        #expect(ben.sound.hears(440, from: 1) && anna.sound.hears(660, from: 2))
        #expect(anna.sound.longestSilence < 10)
        #expect(ben.chat.people[1]?.volume == 0.5)
        for (person, volume) in [(anna, 1.0), (ben, 0.5)] {
            #expect(person.sound.doubled.count <= 1, "see `doubled`")
            #expect(person.sound.unexplained(at: volume) < 0.05)
        }
        room.close()
    }

    @Test func aConnectionThatDoesNotLastGivesWayToTheOlder() async throws {
        let room = Room()
        let anna = room.enter(1, tone: 440), ben = room.enter(2, tone: 660)
        for person in [anna, ben] { person.chat.setMicrophone(true) }
        try await until { ben.sound.hears(440, from: 1) && anna.sound.hears(660, from: 2) }
        let ids = room.ids
        let (offering, answering) = ids[1]! < ids[2]! ? (anna, ben) : (ben, anna)
        let answers = room.answers
        offering.sound.startWatching()
        offering.chat.receive(VoiceSignal(id: ids[answering.seat]!, to: ids[offering.seat]!, kind: .again(1)).text, from: answering.seat)
        try await until { room.answers > answers }
        try await pause(1)
        // The second one, already heard. The other side keeps the first open for 2 s.
        offering.chat.core.run { $0.handle(.transport(2, .failed)) }
        try await pause(0.4)
        #expect(offering.sound.hears(answering.tone, from: answering.seat))
        #expect(offering.link(answering.seat) == .connected)
        // There and back.
        #expect(offering.sound.longestSilence < 10 && offering.sound.doubled.count <= 2)
        room.close()
    }

    /// `FirstSound` goes by this: as long as nothing has arrived, WebRTC delivers exact zeros. On a slow network anything
    /// else would mean a change to a connection that has nothing to say yet.
    @Test func thereIsNoSoundBeforeTheFirstPacket() async throws {
        let check = VoiceCheckAudio(microphone: { _, _ in }, received: { _, _, _, _ in }, played: { _, _, _ in }, permission: { false })
        let audio = VoiceAudio(check: check)
        let descriptions = OSAllocatedUnfairLock(initialState: [String]()), blocks = OSAllocatedUnfairLock(initialState: 0)
        let peers = (0..<2).map { _ in
            VoicePeer(factory: audio.factory, stunServers: [], relay: nil, check: check, queue: .main) { event in
                if case .described(let sdp) = event { descriptions.withLock { $0.append(sdp) } }
            }
        }
        peers[0].start(offer: nil, microphone: nil)
        try await until { descriptions.withLock { $0.count } == 1 }
        // The answer goes nowhere, so nothing can arrive.
        peers[1].start(offer: descriptions.withLock { $0[0] }, microphone: nil)
        try await until { descriptions.withLock { $0.count } == 2 }
        peers[1].play(into: VoiceEar(received: { _, _, _, _ in blocks.withLock { $0 += 1 } }), volume: 1)
        peers[1].waitForSound()
        try await until { blocks.withLock { $0 } > 50 }
        #expect(!peers[1].hasSound)
        for peer in peers { peer.close() }
        audio.toggle.shutDown()
    }

    /// `AROHA_VOICE_HANDOVERS=20` for a longer run.
    @Test func noHandoverLeavesAGap() async throws {
        let rounds = ProcessInfo.processInfo.environment["AROHA_VOICE_HANDOVERS"].flatMap(Int.init) ?? 3
        let room = Room()
        let anna = room.enter(1, tone: 440), ben = room.enter(2, tone: 660)
        let people = [anna, ben]
        for person in people { person.chat.setMicrophone(true) }
        try await until { ben.sound.hears(440, from: 1) && anna.sound.hears(660, from: 2) }
        let ids = room.ids
        let (offering, answering) = ids[1]! < ids[2]! ? (anna, ben) : (ben, anna)
        /// Returns when both listen to the new connection, with the seconds since the answer to it.
        func handOver() async throws -> Double {
            let before = await (anna.chat.core.connection(at: 2), ben.chat.core.connection(at: 1)), answers = room.answers
            offering.chat.receive(VoiceSignal(id: ids[answering.seat]!, to: ids[offering.seat]!, kind: .again(1)).text, from: answering.seat)
            try await until { room.answers > answers }
            let start = ContinuousClock.now
            try await until {
                let now = await (anna.chat.core.connection(at: 2), ben.chat.core.connection(at: 1))
                return now.0 != before.0 && now.1 != before.1
            }
            return (ContinuousClock.now - start) / .seconds(1)
        }
        for round in 1...rounds {
            for person in people { person.sound.startWatching() }
            let seconds = try await handOver()
            // The older ones are closed 2 s after the newer ones connected.
            try await pause(2.2)
            let gaps = people.map { $0.sound.longestSilence * 10 }
            print("handover \(round): longest gap \(gaps[0]) ms and \(gaps[1]) ms")
            for person in people {
                for turn in person.sound.doubled { print("handover \(round): two at once for seat \(person.seat), \(turn)") }
            }
            #expect(gaps.allSatisfy { $0 <= 100 })
            #expect(people.allSatisfy { $0.sound.doubled.count <= 1 }, "see `doubled`")
            #expect(seconds < 1.4, "it does not wait longer than for the first sound")
        }

        // Now nothing arrives at all, as from an app that sends nothing while it is muted. The engines come back by
        // themselves after 3 s, or with the microphone.
        for person in people { person.chat.setMicrophone(false) }
        try await until { ben.sound.level(from: 1) < 0.001 && anna.sound.level(from: 2) < 0.001 }
        for person in people { person.chat.core.run { $0.audio?.toggle.shutDown() } }
        let seconds = try await handOver()
        #expect(seconds > 1.4 && seconds < 2)
        for person in people { person.chat.setMicrophone(true) }
        try await until { ben.sound.hears(440, from: 1) && anna.sound.hears(660, from: 2) }
        room.close()
    }

    /// As a browser does that has not spoken yet. WebRTC has nothing to play for him then, but nothing is broken.
    @Test func aFriendWhoDeclaresNoVoiceDoesNotDisturbTheMicrophone() async throws {
        let room = Room()
        room.undeclaredSeat = 2
        let anna = room.enter(1, tone: 440), ben = room.enter(2, tone: 660)
        anna.chat.setMicrophone(true)
        try await until { ben.sound.hears(440, from: 1) }
        let built = await anna.chat.core.enginesBuilt
        #expect(built > 0)
        // `AudioSwitch` gives a dead engine 3 s.
        try await pause(4)
        #expect(await anna.chat.core.enginesBuilt == built)
        #expect(anna.link(2) == .connected && ben.sound.hears(440, from: 1))
        ben.chat.setMicrophone(true)
        try await until { anna.sound.hears(660, from: 2) }
        room.close()
    }

    @Test func statisticsOfTheVoiceThatIsHeard() async throws {
        let room = Room()
        let anna = room.enter(1, tone: 440), ben = room.enter(2, tone: 660)
        anna.chat.setMicrophone(true)
        try await until { ben.sound.hears(440, from: 1) }
        let numbers = await ben.chat.statistics(of: 1)
        #expect(numbers["packetsReceived"] ?? 0 > 0)
        #expect(numbers["totalSamplesReceived"] ?? 0 > 0)
        #expect(numbers["concealedSamples"] != nil)
        let nobody = await ben.chat.statistics(of: 3)
        #expect(nobody.isEmpty)
        room.close()
    }

    /// WebRTC's own choice for one voice is about 26 kbit/s.
    @Test func voicesAreSentInFullQuality() async throws {
        let room = Room()
        let anna = room.enter(1, tone: nil), ben = room.enter(2, tone: nil)
        for person in [anna, ben] { person.chat.setMicrophone(true) }
        try await until { ben.sound.level(from: 1) > 0.0015 && anna.sound.level(from: 2) > 0.0015 }
        func received() async -> [Double] {
            await [ben.chat.statistics(of: 1)["bytesReceived"] ?? 0, anna.chat.statistics(of: 2)["bytesReceived"] ?? 0]
        }
        let before = await received(), start = ContinuousClock.now
        try await pause(3)
        let after = await received(), seconds = (ContinuousClock.now - start) / .seconds(1)
        let rates = zip(before, after).map { ($1 - $0) * 8 / seconds / 1000 }
        print("voices: \(rates.map { Int($0) }) kbit/s")
        #expect(rates.allSatisfy { $0 > 100 })
        room.close()
    }

    @Test func whatOtherProgramsMaySendDoesNoHarm() async throws {
        let room = Room()
        room.addsNonsense = true
        let anna = room.enter(1, tone: 440), ben = room.enter(2, tone: 660)
        try await until { anna.link(2) == .connected && ben.link(1) == .connected }
        room.close()
    }

    @Test func onlyAFewLiteralAddressesReachWebRTC() {
        let head = "v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=mid:0\r\n"
        let good = (1...3).map { "a=candidate:\($0) 1 udp 1 127.0.0.1 500\($0) typ host\r\n" }
        let name = "a=candidate:9 1 udp 1 friend.invalid 5000 typ host\r\n"
        var left = 2
        let voice = VoicePeer.voice(in: head + name + good.joined(), candidatesLeft: &left)
        #expect(voice == head + good[0] + good[1])
        #expect(left == 0)
        let two = VoicePeer.voice(in: head + "m=audio 9 UDP/TLS/RTP/SAVPF 111\r\n", candidatesLeft: &left)
        let film = VoicePeer.voice(in: "v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n", candidatesLeft: &left)
        #expect(two == nil && film == nil)
    }

    /// WebRTC stops the app for the first and makes no connection at all with the second.
    @Test(arguments: [[], ["turn:127.0.0.1:99999"]] as [[String]])
    func aRelayThatIsNoGoodDoesNoHarm(_ urls: [String]) async throws {
        let asked = OSAllocatedUnfairLock(initialState: false)
        let relay: @Sendable () async -> VoiceRelay? = {
            asked.withLock { $0 = true }
            return VoiceRelay(urls: urls, username: "a", credential: "b", expires: Date.now + 3600)
        }
        let room = Room()
        room.passesOnlyHellos = true
        let people = [room.enter(1, tone: 440, relay: relay), room.enter(2, tone: 660, relay: relay)]
        try await until { !room.offers.isEmpty }
        people[room.offers[0] - 1].chat.core.run { $0.handle(.transport(1, .failed)) }
        try await until { asked.withLock { $0 } }
        room.passesOnlyHellos = false
        try await until { people[0].link(2) == .connected && people[1].link(1) == .connected }
        room.close()
    }

    @Test func closingCancelsTheQuestionForARelay() async throws {
        let state = OSAllocatedUnfairLock(initialState: (asked: false, cancelled: false))
        let relay: @Sendable () async -> VoiceRelay? = {
            state.withLock { $0.asked = true }
            try? await Task.sleep(for: .seconds(60))
            let isCancelled = Task.isCancelled
            state.withLock { $0.cancelled = isCancelled }
            return nil
        }
        let room = Room()
        room.passesOnlyHellos = true
        let people = [room.enter(1, tone: 440, relay: relay), room.enter(2, tone: 660, relay: relay)]
        try await until { !room.offers.isEmpty }
        let offering = people[room.offers[0] - 1]
        offering.chat.core.run { $0.handle(.transport(1, .failed)) }
        try await until { state.withLock { $0.asked } }
        offering.chat.close()
        try await until { state.withLock { $0.cancelled } }
        room.close()
    }

    @Test func closingEndsEverything() async throws {
        let room = Room()
        let anna = room.enter(1, tone: 440), ben = room.enter(2, tone: 660)
        anna.chat.setMicrophone(true)
        try await until { ben.sound.decibels < 0 }
        ben.chat.close()
        ben.chat.close()
        #expect(ben.chat.people.isEmpty)
        try await until { ben.sound.decibels == 0 }
        let calls = ben.sound.calls
        ben.chat.setMicrophone(true)
        ben.chat.personJoined(3)
        try await pause(0.3)
        #expect(ben.sound.calls == calls, "nothing is called after duck(0)")
        #expect(ben.chat.microphone == .off && ben.chat.people.isEmpty)
        room.close()
    }

    @Test func nothingIsLeftBehind() async throws {
        weak var chat: VoiceChat?
        weak var core: VoiceCore?
        weak var sound: Sound?
        let sockets = openSockets
        do {
            let room = Room()
            let anna = room.enter(1, tone: 440), ben = room.enter(2, tone: 660)
            anna.chat.setMicrophone(true)
            try await until { ben.sound.hears(440, from: 1) }
            #expect(openSockets > sockets)
            (chat, core, sound) = (anna.chat, anna.chat.core, anna.sound)
            // Anna is closed, Ben is simply let go.
            anna.chat.close()
            room.forget()
        }
        try await until { chat == nil && core == nil && sound == nil && openSockets <= sockets }
    }
}

// MARK: The room

/// Passes signals between the people in it, in order, a moment later.
@MainActor private final class Room {
    private var people: [Person] = []
    var passesOnlyHellos = false
    var addsNonsense = false
    /// Whose descriptions lose the lines that declare the voice.
    var undeclaredSeat: Int?
    /// The seats they came from.
    private(set) var offers: [Int] = []
    /// What the signals told, by seat.
    private(set) var ids: [Int: String] = [:]
    private(set) var answers = 0

    /// Without a tone the microphone hisses.
    func enter(_ seat: Int, tone: Double?, cleans: Bool = false, output: OSAllocatedUnfairLock<AudioDevice>? = nil,
               relay: @escaping @Sendable () async -> VoiceRelay? = { nil }) -> Person {
        let person = Person(room: self, tone: tone, cleans: cleans, output: output, relay: relay)
        enter(person, at: seat)
        return person
    }

    func enter(_ person: Person, at seat: Int) {
        person.seat = seat
        person.chat.joined(others: people.map(\.seat))
        for other in people { other.chat.personJoined(seat) }
        people.append(person)
    }

    /// The person's own side notices as well. Silently: the others do not, until the seat is taken again.
    func leave(_ person: Person, silently: Bool = false) {
        people.removeAll { $0 === person }
        person.chat.roomLost()
        if silently { return person.chat.close() }
        for other in people { other.chat.personLeft(person.seat) }
    }

    fileprivate func pass(_ signal: String, from sender: Person?, to seat: Int) {
        guard let sender, people.contains(where: { $0 === sender }), let known = VoiceSignal(text: signal) else { return }
        ids[sender.seat] = known.id
        if case .answer = known.kind { answers += 1 }
        if case .offer = known.kind { offers.append(sender.seat) }
        guard !passesOnlyHellos || known.kind == .hello, let receiver = people.first(where: { $0.seat == seat }) else { return }
        var texts = [signal]
        if addsNonsense { texts = spoil(known) }
        if undeclaredSeat == sender.seat { texts = [withoutVoice(known)] }
        for text in texts { receiver.chat.receive(text, from: sender.seat) }
    }

    private func withoutVoice(_ signal: VoiceSignal) -> String {
        func strip(_ sdp: String) -> String {
            sdp.components(separatedBy: "\r\n").filter { !$0.hasPrefix("a=ssrc") }.joined(separator: "\r\n")
        }
        var signal = signal
        switch signal.kind {
        case .offer(let number, let sdp): signal.kind = .offer(number, sdp: strip(sdp))
        case .answer(let number, let sdp): signal.kind = .answer(number, sdp: strip(sdp))
        default: break
        }
        return signal.text
    }

    /// With a host name for an address, and the empty candidate that ends a browser's search.
    private func spoil(_ signal: VoiceSignal) -> [String] {
        let name = "a=candidate:9 1 udp 1 friend.invalid 5000 typ host\r\n"
        let end = [VoiceSignal.Candidate(mid: "0", line: 0, sdp: "")]
        let kinds: [VoiceSignal.Kind] = switch signal.kind {
        case .offer(let number, let sdp): [.offer(number, sdp: sdp + name), .ice(number, end)]
        case .answer(let number, let sdp): [.answer(number, sdp: sdp + name), .ice(number, end)]
        default: [signal.kind]
        }
        return kinds.map { VoiceSignal(id: signal.id, to: signal.to, kind: $0).text }
    }

    func close() {
        for person in people { person.chat.close() }
        people = []
    }

    func forget() { people = [] }
}

@MainActor private final class Person {
    var seat = 0
    let tone: Double
    let sound: Sound
    let chat: VoiceChat

    init(room: Room, tone: Double?, cleans: Bool, output: OSAllocatedUnfairLock<AudioDevice>?,
         relay: @escaping @Sendable () async -> VoiceRelay?) {
        let sound = Sound(tone: tone)
        self.sound = sound
        self.tone = tone ?? 0
        let check = VoiceCheckAudio(microphone: { samples, _ in sound.pull(samples) },
                                    received: { seat, samples, rate, _ in sound.receive(samples, rate, from: seat) },
                                    played: { samples, _, _ in sound.play(samples) },
                                    permission: { await sound.answer() }, cleans: cleans)
        let sender = Sender()
        let send: @Sendable (String, Int) -> Void = { [weak room] signal, seat in
            sound.call()
            DispatchQueue.main.async { MainActor.assumeIsolated { room?.pass(signal, from: sender.person, to: seat) } }
        }
        let duck: @Sendable (Double) -> Void = { sound.duck($0) }
        if let output {
            chat = VoiceChat(outside: .init(stunServers: [], check: check,
                                            devices: { AudioSnapshot(output: output.withLock { $0 }, inputs: [], defaultInput: nil) },
                                            send: send, relay: relay, duck: duck))
        } else {
            chat = VoiceChat(check: check, send: send, relay: relay, duck: duck)
        }
        sender.person = self
    }

    func link(_ seat: Int) -> VoiceLink? { chat.people[seat]?.link }

    @MainActor private final class Sender {
        weak var person: Person?
    }
}

/// One person's microphone, a tone that comes and goes like speech, and everything that reaches their ears.
private final class Sound: Sendable {
    private struct State {
        var phase = 0
        var pulled = 0
        var heard: [Int: (level: Double, pitch: Double)] = [:]
        var mix = 0.0
        /// Turns of the engine, each with what came from people and what was played.
        var cycles = 0
        var arrived: [Double] = []
        var watched: [(arrived: [Double], played: Double)] = []
        var decibels = 0.0
        var calls = 0
        var allowed: Bool? = true
        var asked = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let tone: Double?

    init(tone: Double?) { self.tone = tone }

    var pulled: Int { state.withLock { $0.pulled } }
    var mix: Double { state.withLock { $0.mix } }
    var cycles: Int { state.withLock { $0.cycles } }

    func startWatching() { state.withLock { $0.watched = [] } }
    /// The loudest that was played without having been listened to.
    func unexplained(at volume: Double) -> Double {
        state.withLock { $0.watched.map { $0.played - $0.arrived.reduce(0, +) * volume }.max() ?? 0 }
    }
    /// Turns in which two connections to one person reached the ear. There can be one at every change, when it comes
    /// just after WebRTC has fetched the older one and before it fetches the newer. Whenever this was seen, only the
    /// newer one was played. To wait for the next turn would leave a hole of 10 to 20 ms instead.
    var doubled: [(turn: Int, arrived: [Double], played: Double)] {
        state.withLock { $0.watched.enumerated().filter { $1.arrived.count > 1 }.map { ($0, $1.arrived, $1.played) } }
    }
    /// In turns, between two sounds.
    var longestSilence: Int {
        state.withLock {
            var longest = 0, now = 0
            for turn in $0.watched {
                if (turn.arrived.max() ?? 0) > 0.005 {
                    longest = max(longest, now)
                    now = 0
                } else {
                    now += 1
                }
            }
            return longest
        }
    }
    var decibels: Double { state.withLock { $0.decibels } }
    /// How often a closure of the public interface was called.
    var calls: Int { state.withLock { $0.calls } }
    var asked: Int { state.withLock { $0.asked } }
    /// Nil keeps the question open.
    var allowed: Bool? {
        get { state.withLock { $0.allowed } }
        set { state.withLock { $0.allowed = newValue } }
    }

    /// RMS of the last 0.1 s or so.
    func level(from seat: Int) -> Double { state.withLock { $0.heard[seat]?.level ?? 0 } }
    /// Loud enough, and in the right voice.
    func hears(_ tone: Double, from seat: Int) -> Bool {
        // The pitch comes from the zero crossings.
        state.withLock { $0.heard[seat].map { $0.level > 0.04 && abs($0.pitch - tone) < 40 } ?? false }
    }

    func call() { state.withLock { $0.calls += 1 } }

    func duck(_ decibels: Double) {
        state.withLock {
            $0.decibels = decibels
            $0.calls += 1
        }
    }

    func answer() async -> Bool {
        state.withLock { $0.asked += 1 }
        while true {
            if let allowed { return allowed }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    func pull(_ samples: UnsafeMutableBufferPointer<Float>) {
        state.withLockUnchecked {
            for i in samples.indices {
                let time = Double($0.phase) / 48000
                samples[i] = tone.map { Float(sin(2 * .pi * $0 * time) * (0.3 + 0.2 * sin(2 * .pi * 3 * time))) } ?? .random(in: -0.005...0.005)
                $0.phase += 1
            }
            $0.pulled += samples.count
        }
    }

    func receive(_ samples: UnsafeBufferPointer<Float>, _ rate: Double, from seat: Int) {
        var crossings = 0
        for i in samples.indices.dropFirst() where (samples[i] < 0) != (samples[i - 1] < 0) { crossings += 1 }
        let pitch = Double(crossings) / 2 * rate / Double(samples.count)
        let level = Self.rms(samples)
        state.withLock {
            $0.arrived.append(level)
            let last = $0.heard[seat] ?? (0, pitch)
            // Silence has no pitch.
            $0.heard[seat] = (last.level * 0.8 + level * 0.2, level > 0.01 ? last.pitch * 0.9 + pitch * 0.1 : last.pitch)
        }
    }

    func play(_ samples: UnsafeBufferPointer<Float>) {
        let level = Self.rms(samples)
        state.withLock {
            $0.mix = max(level, $0.mix * 0.995)
            $0.cycles += 1
            $0.watched.append(($0.arrived, level))
            $0.arrived.removeAll(keepingCapacity: true)
        }
    }

    private static func rms(_ samples: UnsafeBufferPointer<Float>) -> Double {
        (samples.reduce(0) { $0 + Double($1 * $1) } / Double(max(samples.count, 1))).squareRoot()
    }
}

/// Of this process.
private var openSockets: Int {
    (0..<Int32(1024)).count {
        var info = stat()
        return fstat($0, &info) == 0 && info.st_mode & S_IFMT == S_IFSOCK
    }
}

private func pause(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }

@MainActor private func until(_ seconds: Double = 8, _ condition: () async -> Bool,
                              sourceLocation: SourceLocation = #_sourceLocation) async throws {
    let deadline = ContinuousClock.now + .seconds(seconds)
    while await !condition() {
        if ContinuousClock.now > deadline {
            Issue.record("did not happen within \(seconds) s", sourceLocation: sourceLocation)
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}
