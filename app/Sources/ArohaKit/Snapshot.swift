import Foundation

/// One performance snapshot. The HUD and `aroha doctor` render the very same struct,
/// so the numbers they show are identical by construction.
public struct PerfSnapshot: Codable, Sendable {
    public var time = Date()
    public var pid: Int32 = getpid()
    public var playing = false
    public var visible = false            // vo-passes only updates while the video window is on screen
    public var stalled = false            // libmpv did not answer within 1.5 s (e.g. VO waiting for a display that is off)
    public var displayAsleep = false
    public var screenLocked = false
    public var media = Media()
    public var pipeline = Pipeline()
    public var fps = FPS()
    public var frames = Frames()
    public var passes: [Pass] = []
    public var passTotalMs: Double = 0
    public var gpu = GPU()
    public var cpu = CPU()
    public var headroom: HeadroomAdvice?

    public init() {}

    public struct Media: Codable, Sendable {
        public init() {}
        public var title = ""
        public var source = ""            // "file" | "emby:<itemId>" — never a URL with tokens
        public var position: Double = 0
        public var duration: Double = 0
        public var paused = false
        public var width = 0, height = 0
        public var fullscreen = false
    }

    public struct Pipeline: Codable, Sendable {
        public init() {}
        public var vo = "", gpuContext = "", gpuApi = "", hwdec = ""
        public var recipe = ""
        public var autoLabel: String?               // set when recipe = auto: "1080p 网络源 → M5 链"
        public var compare = false                  // A/B: shaders temporarily off (C key)
        public var shadersRequested: [String] = []
        public var shadersActive: [String] = []     // what mpv actually has in glsl-shaders
        public var anime4kPasses = 0                // Anime4K passes seen in vo-passes
        public var anime4kNote: String?             // e.g. "4K 片源，已自动关闭"
        public var rife = Rife()
        public var iccAuto = false
        public var videoSync = ""
    }

    public struct Rife: Codable, Sendable {
        public init() {}
        public var requested = false
        public var filterLoaded = false             // vapoursynth filter is in the vf chain
        public var effective = false                // really synthesizing frames right now
        public var synthRatio: Double?              // synthesized / output frames
        public var msMean: Double?
        public var msP95: Double?
        public var policy = ""
        public var bypassReason: String?
        public var reasons: [String: Int] = [:]
    }

    public struct FPS: Codable, Sendable {
        public init() {}
        public var container: Double?
        public var output: Double?                  // estimated-vf-fps
        public var display: Double?
    }

    public struct Frames: Codable, Sendable {
        public init() {}
        public var dropped = 0, delayed = 0, mistimed = 0   // since file start
        public var delayed10s = 0, dropped10s = 0           // rolling last 10 s
    }

    public struct Pass: Codable, Sendable {
        public var desc: String; public var avgMs: Double; public var peakMs: Double
        public init(desc: String, avgMs: Double, peakMs: Double) { self.desc = desc; self.avgMs = avgMs; self.peakMs = peakMs }
    }

    public struct GPU: Codable, Sendable {
        public init() {}
        public var processMsPerSec: Double?          // accumulatedGPUTime delta at actual clock
        public var processBusy: Double?              // fraction at actual clock
        public var processFullClock: Double?         // fraction normalized to max GPU clock
        public var freqMHz: Double?
        public var tempC: Double?
        public var gpuW: Double?, cpuW: Double?, aneW: Double?, allW: Double?
        public var macmon = false
    }

    public struct CPU: Codable, Sendable { public init() {}; public var processPct: Double? }
}

public struct IPCRequest: Codable, Sendable {
    public var cmd: String
    public var args: [String]
    public init(_ cmd: String, _ args: [String] = []) { self.cmd = cmd; self.args = args }
}

public struct IPCResponse: Codable, Sendable {
    public var ok: Bool
    public var error: String?
    public var message: String?
    public var snapshot: PerfSnapshot?
    public init(ok: Bool, error: String? = nil, message: String? = nil, snapshot: PerfSnapshot? = nil) {
        self.ok = ok; self.error = error; self.message = message; self.snapshot = snapshot
    }
}

public enum IPCCoding {
    public static var encoder: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]; return e }
    public static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
