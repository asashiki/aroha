/// The calls of WebRTC's audio module that decide whether sound runs and whether the microphone is open.
///
/// WebRTC keeps a change only when it succeeds. After a failure there is no engine, but the state from before still
/// stands, and WebRTC builds from it by itself as soon as a device changes.
protocol AudioEngine: AnyObject {
    /// An engine for both, for the output only, or none. Having none cannot fail.
    func setAvailable(input: Bool, output: Bool) -> Bool
    /// Nil for the system's default.
    func selectInput(_ uid: String?)
    /// Friends are to be played. WebRTC knows, but forgets it when it fails to follow a device change.
    func startPlayout()
    func startRecording(processing: Bool, gain: Bool) -> Bool
    /// Waits until WebRTC is done with whatever it is doing.
    var isRunning: Bool { get }
}

/// Keeps the engine as it should be: running while somebody is connected, and with the microphone only while that is on.
///
/// WebRTC starts recording as soon as a connection could send, track or no track. So the microphone is switched one
/// level below: the engine is told that there is no input, and then nothing can open it.
final class AudioSwitch {
    struct Setting: Equatable {
        /// Apple's voice processing.
        var processing: Bool
        /// Apple's gain control, a part of it.
        var gain: Bool
        /// Nil for the system's default.
        var inputUID: String?
        /// Only so that a new output brings a new engine: WebRTC misses it when the input changes right afterwards.
        var outputUID: String?
    }

    /// Seconds.
    private enum Wait {
        /// Without a fetch before the engine is built anew, by the number of tries.
        static let quiet = [1.0, 2, 4, 8, 10]
        /// For a microphone that was open and is lost in a device change.
        static let lost = 5.0
    }

    /// What the microphone is open with. Nil while it is closed.
    private(set) var setting: Setting?

    private let engine: any AudioEngine
    private let clock: () -> Double
    private var isNeeded = false
    private var wanted: Setting?
    private var lastTried: Setting?
    /// Since when a microphone that was open cannot be opened again.
    private var lostAt: Double?
    private var builtAt = 0.0
    private var tries = 0

    /// `clock` gives seconds and stands still during sleep.
    init(engine: any AudioEngine, clock: @escaping () -> Double) {
        self.engine = engine
        self.clock = clock
        _ = build(nil)
    }

    /// Opens the microphone as `wanted`, or closes it. `isNeeded` while somebody is connected.
    /// False when it cannot be opened: it is closed then, and not tried again before it was closed on purpose.
    func update(_ wanted: Setting?, isNeeded: Bool) -> Bool {
        if isNeeded != self.isNeeded {
            self.isNeeded = isNeeded
            builtAt = clock()
            tries = 0
        }
        self.wanted = wanted
        guard let wanted else {
            lostAt = nil
            if setting != nil {
                tries = 0
                _ = build(nil)
            }
            return true
        }
        if wanted == setting || (lostAt != nil && wanted == lastTried) { return true }
        tries = 0
        return open(wanted)
    }

    /// To be called often while somebody is connected. `lastFetch` is when WebRTC last fetched the mix of what friends
    /// say. Whether one of them sounds means nothing: a browser is no source of sound before it first speaks.
    /// False as for `update`.
    func watch(lastFetch: Double) -> Bool {
        guard isNeeded else { return true }
        let now = clock()
        if lostAt == nil, lastFetch > builtAt, now < lastFetch + Wait.quiet[0] {
            tries = 0
            return true
        }
        let since = lostAt == nil ? max(builtAt, lastFetch) : builtAt
        let due = since + Wait.quiet[min(tries, Wait.quiet.count - 1)]
        guard now >= min(due, (lostAt ?? .infinity) + Wait.lost) else { return true }
        tries += 1
        // The first engine of a process can take more than a second.
        if lostAt == nil, tries == 1, engine.isRunning {
            builtAt = clock()
            return true
        }
        guard let wanted else {
            _ = build(nil)
            return true
        }
        return open(wanted)
    }

    /// After every device change: WebRTC may have gone back to the default input without a word.
    func selectInputAgain() {
        if let setting { engine.selectInput(setting.inputUID) }
    }

    /// The system took the sound away and has given it back: what was built before is of no use. False as for `update`.
    func restart() -> Bool {
        guard isNeeded else { return true }
        tries = 0
        guard let wanted else {
            _ = build(nil)
            return true
        }
        return open(wanted)
    }

    func shutDown() {
        isNeeded = false
        wanted = nil
        lostAt = nil
        setting = nil
        _ = engine.setAvailable(input: false, output: false)
    }

    private func open(_ wanted: Setting) -> Bool {
        let wasOpen = setting != nil || lostAt != nil
        lastTried = wanted
        if build(wanted) {
            lostAt = nil
            return true
        }
        let now = clock(), since = lostAt ?? now
        if wasOpen, now < since + Wait.lost {
            lostAt = since
            return true
        }
        lostAt = nil
        self.wanted = nil
        return false
    }

    /// With the microphone, or without. When it cannot be opened, friends are still to be heard.
    ///
    /// Always by way of no engine at all. That step cannot fail, so afterwards WebRTC no longer remembers an open
    /// microphone, whatever fails next. And everything is decided before there is an engine again, so it is built only
    /// once: each time friends' voices stop for a moment.
    private func build(_ wanted: Setting?) -> Bool {
        defer { builtAt = clock() }
        setting = nil
        _ = engine.setAvailable(input: false, output: false)
        if isNeeded { engine.startPlayout() }
        if let wanted {
            engine.selectInput(wanted.inputUID)
            if engine.startRecording(processing: wanted.processing, gain: wanted.gain), engine.setAvailable(input: true, output: true) {
                setting = wanted
                return true
            }
            _ = engine.setAvailable(input: false, output: false)
        }
        engine.selectInput(nil)
        return engine.setAvailable(input: false, output: true) && wanted == nil
    }
}
