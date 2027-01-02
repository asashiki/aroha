import Testing
@testable import ArohaVoice

/// The microphone switch against a module that fails at random, as WebRTC's does while devices come and go.
@Suite struct VoiceSwitchTests {
    private static let seeds: ClosedRange<UInt64> = 1...400

    @Test func anyOrderOfEventsAndFailures() {
        for seed in Self.seeds {
            if let wrong = Story(seed: seed).run() {
                Issue.record("seed \(seed): \(wrong)")
                return
            }
        }
    }

    /// The two mistakes of the first version are found by the test above.
    @Test func oldMistakesAreNoticed() {
        for mistake in OldEngine.Mistake.allCases {
            let isNoticed = Self.seeds.contains { Story(seed: $0, mistake: mistake).run() != nil }
            #expect(isNoticed, "\(mistake)")
        }
    }

    @Test func eachSwitchBuildsOneEngine() {
        let module = FakeModule()
        var now = 0.0
        let toggle = AudioSwitch(engine: module) { now }
        module.friendComes()
        let open = AudioSwitch.Setting(processing: true, gain: true, inputUID: "desk", outputUID: "speakers")
        let steps: [(wanted: AudioSwitch.Setting?, engines: Int)] = [(open, 1), (open, 0), (nil, 1), (nil, 0), (open, 1)]
        for step in steps {
            let before = module.built
            now += 0.1
            #expect(toggle.update(step.wanted, isNeeded: true))
            #expect(module.built - before == step.engines)
            #expect(module.engine?.hasInput == (step.wanted != nil))
        }
    }

    /// A browser that has not spoken yet declares no voice, so WebRTC has nothing to play for it.
    @Test func aHealthyEngineIsLeftAloneWhileNobodySounds() {
        let module = FakeModule()
        var now = 0.0, lastFetch = 0.0
        let toggle = AudioSwitch(engine: module) { now }
        module.friendComes(declaresVoice: false)
        let open = AudioSwitch.Setting(processing: true, gain: true, inputUID: "desk", outputUID: "speakers")
        #expect(toggle.update(open, isNeeded: true))
        for _ in 0..<600 {
            now += 0.1
            if module.isFetching { lastFetch = now }
            #expect(toggle.watch(lastFetch: lastFetch))
        }
        #expect(module.built == 1)
        #expect(module.engine?.hasInput == true)
    }

    @Test func aMicrophoneThatWasOpenGetsFiveSeconds() {
        let module = FakeModule()
        var now = 0.0
        let toggle = AudioSwitch(engine: module) { now }
        module.friendComes()
        let before = AudioSwitch.Setting(processing: true, gain: true, inputUID: "desk", outputUID: "speakers")
        var after = before
        after.outputUID = "display"

        // Refused when just switched on: at once.
        module.failsWithInput = true
        #expect(!toggle.update(before, isNeeded: true))
        #expect(module.engine?.hasInput == false, "friends are still heard")

        module.failsWithInput = false
        #expect(toggle.update(before, isNeeded: true))
        module.failsWithInput = true
        #expect(toggle.update(after, isNeeded: true))
        #expect(toggle.setting == nil && module.engine?.hasInput == false)
        while now < 4.8 {
            now += 0.1
            #expect(toggle.watch(lastFetch: now))
        }
        now = 5.1
        #expect(!toggle.watch(lastFetch: now))
        #expect(module.engine?.hasInput == false)
    }

    /// As after a phone call. The microphone comes back by itself, and one that was closed meanwhile stays closed.
    @Test func afterAnInterruptionEverythingIsBuiltAnew() {
        let module = FakeModule()
        var now = 0.0
        let toggle = AudioSwitch(engine: module) { now }
        #expect(toggle.restart() && module.built == 0, "nobody is connected")
        module.friendComes()
        let open = AudioSwitch.Setting(processing: true, gain: true, inputUID: nil, outputUID: "Speaker")
        #expect(toggle.update(open, isNeeded: true))
        let before = module.built
        #expect(toggle.restart())
        #expect(module.built == before + 1 && module.engine?.hasInput == true && toggle.setting == open)

        // The call still holds the microphone for a moment.
        module.failsWithInput = true
        #expect(toggle.restart())
        #expect(toggle.setting == nil && module.engine?.hasInput == false)
        module.failsWithInput = false
        now = 1.1
        #expect(toggle.watch(lastFetch: now))
        #expect(toggle.setting == open && module.engine?.hasInput == true)

        #expect(toggle.update(nil, isNeeded: true))
        #expect(toggle.restart())
        #expect(module.engine?.hasInput == false)
    }
}

// MARK: WebRTC

/// Behaves like audio_engine_device.mm and audio_engine_state.cc: a change is kept only when it succeeds, a failed one
/// leaves no engine, and the module builds by itself from the state it kept.
private final class FakeModule: AudioEngine {
    struct State {
        var isInputAvailable = true, isOutputAvailable = true
        var records = false, plays = false
        var processing = true
        var input: String?
        var defaultChanges = 0

        var hasInput: Bool { isInputAvailable && records }
        var hasOutput: Bool { isOutputAvailable && (plays || hasInput) }
    }

    struct Engine {
        var hasInput: Bool
        var processing: Bool
        var input: String?
        var output: String
    }

    private(set) var state = State()
    private(set) var engine: Engine?
    private(set) var built = 0
    var systemOutput = "speakers"
    var fails: () -> Bool = { false }
    var failsWithInput = false

    private func change(_ edit: (inout State) -> Void) -> Bool {
        var next = state
        edit(&next)
        let isNew = next.hasInput != state.hasInput || next.hasOutput != state.hasOutput || next.input != state.input
            || next.processing != state.processing || next.defaultChanges != state.defaultChanges
        if isNew { engine = nil }
        if isNew, next.hasInput || next.hasOutput {
            if fails() || (failsWithInput && next.hasInput) { return false }
            engine = Engine(hasInput: next.hasInput, processing: next.processing, input: next.input, output: systemOutput)
            built += 1
        }
        state = next
        return true
    }

    // What AudioSwitch calls.
    var isRunning: Bool { engine != nil }
    func setAvailable(input: Bool, output: Bool) -> Bool { change { ($0.isInputAvailable, $0.isOutputAvailable) = (input, output) } }
    func selectInput(_ uid: String?) { _ = change { $0.input = uid } }
    func startPlayout() { _ = change { $0.plays = true } }
    func startRecording(processing: Bool, gain: Bool) -> Bool { change { ($0.processing, $0.records) = (processing, true) } }

    /// Whether it asks for the mix every 10 ms. An engine that only records does not.
    var isFetching: Bool { engine != nil && state.isOutputAvailable && state.plays }

    // What WebRTC does by itself.
    func friendComes(declaresVoice: Bool = true) {
        if declaresVoice { _ = change { $0.plays = true } }
        _ = change { $0.records = true }
    }
    func lastVoiceGoes() { _ = change { $0.plays = false } }
    func lastFriendGoes() {
        lastVoiceGoes()
        _ = change { $0.records = false }
    }
    func resetInput() { selectInput(nil) }
    /// A change of the default input right after one of the output swallows it, and counts only without a chosen input.
    func defaultChanged(swallowed: Bool) {
        if !swallowed || state.input == nil { _ = change { $0.defaultChanges += 1 } }
    }
    func reconfigure() {
        let before = state
        _ = change { ($0.plays, $0.records) = (false, false) }
        _ = change { ($0.plays, $0.records) = (before.plays, before.records) }
    }
}

/// Passes the calls on as the first version of AudioSwitch made them.
private final class OldEngine: AudioEngine {
    enum Mistake: CaseIterable {
        /// From an open microphone straight to the output alone.
        case closesInOneStep
        /// Does not say again that friends are to be played.
        case forgetsPlayout
    }

    private let module: FakeModule
    private let mistake: Mistake
    private var held: [() -> Void] = []

    init(_ module: FakeModule, _ mistake: Mistake) {
        self.module = module
        self.mistake = mistake
    }

    func flush() {
        held.forEach { $0() }
        held = []
    }

    private func pass(_ call: @escaping () -> Void) {
        if held.isEmpty { call() } else { held.append(call) }
    }

    var isRunning: Bool { module.isRunning }
    func setAvailable(input: Bool, output: Bool) -> Bool {
        if mistake == .closesInOneStep, !input {
            if !output {
                held = [{ [module] in _ = module.setAvailable(input: false, output: false) }]
                return true
            }
            held = []
        }
        flush()
        return module.setAvailable(input: input, output: output)
    }
    func selectInput(_ uid: String?) { pass { [module] in module.selectInput(uid) } }
    func startPlayout() { if mistake != .forgetsPlayout { pass { [module] in module.startPlayout() } } }
    func startRecording(processing: Bool, gain: Bool) -> Bool {
        flush()
        return module.startRecording(processing: processing, gain: gain)
    }
}

// MARK: A story

private final class Story {
    private var random: Random
    private let module: FakeModule
    private let old: OldEngine?
    private var toggle: AudioSwitch!
    private var now = 0.0
    private var lastFetch = 0.0
    /// Whether each of them declares a voice.
    private var friends: [Bool] = []
    private var isOn = false
    private var isClosed = false
    private var route = (processing: true, input: String?.none)
    private var wrong: String?

    init(seed: UInt64, mistake: OldEngine.Mistake? = nil) {
        random = Random(state: seed)
        let module = FakeModule(), old = mistake.map { OldEngine(module, $0) }
        self.module = module
        self.old = old
        let engine: any AudioEngine = if let old { old } else { module }
        toggle = AudioSwitch(engine: engine) { [unowned self] in self.now }
    }

    /// Nil when everything was as it should be.
    func run() -> String? {
        module.fails = { [unowned self] in self.random.chance(0.4) }
        for _ in 0..<60 where wrong == nil {
            step()
            pass(random.chance(0.3) ? 3 : 0.3)
        }
        // Devices work again. The longest wait between two tries is 10 s.
        module.fails = { false }
        pass(12)
        guard wrong == nil, !isClosed, !friends.isEmpty else { return wrong }
        guard let engine = module.engine else { return "friends are not heard" }
        if engine.output != module.systemOutput { return "friends are heard on the wrong device" }
        guard isOn else { return nil }
        if !engine.hasInput { return "the microphone is on but not open" }
        return engine.input == route.input && engine.processing == route.processing ? nil : "opened wrongly: \(engine), not \(route)"
    }

    private func step() {
        switch random.below(isClosed ? 4 : 30) {
        case 0, 1: changeDevices()
        case 2, 3: module.reconfigure()
        case 4: close()
        case 5..<12: isOn = true
        case 12..<17: isOn = false      // or permission refused
        case 17..<23 where friends.count < 3:
            friends.append(random.chance(0.7))
            module.friendComes(declaresVoice: friends.last!)
        case 23..<27 where !friends.isEmpty:
            let declaredVoice = friends.remove(at: random.below(friends.count))
            if friends.isEmpty { module.lastFriendGoes() } else if declaredVoice, !friends.contains(true) { module.lastVoiceGoes() }
        default: changeDevices()
        }
        update()
    }

    private func changeDevices() {
        module.systemOutput = ["speakers", "headphones", "display"][random.below(3)]
        if random.chance(0.4) { module.resetInput() }
        look("after WebRTC's reset")
        if random.chance(0.3) { module.reconfigure() }
        look("after WebRTC's own rebuild")
        // The watcher tells 0.2 s later, WebRTC follows the new default 0.5 s later.
        route = (module.systemOutput != "headphones", random.chance(0.5) ? "desk" : nil)
        update()
        if !isClosed { toggle.selectInputAgain() }
        pass(0.3)
        module.defaultChanged(swallowed: random.chance(0.3))
        look("after the default changed")
    }

    private func close() {
        isClosed = true
        isOn = false
        if !friends.isEmpty { module.lastFriendGoes() }
        friends = []
        toggle.shutDown()
        old?.flush()
    }

    /// As VoiceCore does after every event.
    private func update() {
        if !isClosed {
            let wanted = AudioSwitch.Setting(processing: route.processing, gain: false, inputUID: route.input, outputUID: module.systemOutput)
            if !toggle.update(isOn && !friends.isEmpty ? wanted : nil, isNeeded: !friends.isEmpty) { isOn = false }
        }
        look("after an update")
    }

    private func pass(_ seconds: Double) {
        for _ in 0..<Int((seconds / 0.1).rounded()) where wrong == nil {
            now += 0.1
            if module.isFetching { lastFetch = now }
            if !isClosed, !friends.isEmpty, !toggle.watch(lastFetch: lastFetch) { isOn = false }
            look("while waiting")
        }
    }

    private func look(_ moment: String) {
        guard wrong == nil, !(isOn && !friends.isEmpty) else { return }
        if module.engine?.hasInput == true { wrong = "the microphone is open \(moment)" }
        if module.state.isInputAvailable { wrong = "WebRTC may open the microphone \(moment)" }
    }
}

/// SplitMix64: the same story for the same seed.
private struct Random {
    var state: UInt64

    mutating func below(_ limit: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((z ^ (z >> 31)) % UInt64(limit))
    }

    mutating func chance(_ share: Double) -> Bool { below(1000) < Int(share * 1000) }
}
