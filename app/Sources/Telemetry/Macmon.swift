import Foundation

/// Reads `macmon pipe` (sudo-free IOReport sampler) for GPU clock, power and temperature.
/// Started only while video is actually playing; stopped on pause so an idle Aroha costs ~0 CPU.
public final class Macmon {
    public struct Sample: Sendable {
        public var gpuFreqMHz: Double, gpuActive: Double, gpuTemp: Double
        public var gpuW: Double, cpuW: Double, aneW: Double, allW: Double
        public var hasFans: Bool
    }

    private var proc: Process?
    private let lock = NSLock()
    private var _latest: Sample?
    private var _recentFreq: [Double] = []
    public private(set) var available: Bool

    public static var binary: String? {
        ["/opt/homebrew/bin/macmon", "/usr/local/bin/macmon"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public init() { available = Macmon.binary != nil }

    public var latest: Sample? { lock.lock(); defer { lock.unlock() }; return _latest }
    /// Mean GPU clock over the last few samples (for full-clock normalization of a 1 s window).
    public var meanFreq: Double? {
        lock.lock(); defer { lock.unlock() }
        return _recentFreq.isEmpty ? nil : _recentFreq.reduce(0, +) / Double(_recentFreq.count)
    }

    public var running: Bool { proc?.isRunning ?? false }

    public func start(intervalMs: Int = 1000) {
        guard proc == nil, let bin = Macmon.binary else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["pipe", "-i", String(intervalMs)]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        var buffer = Data()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            buffer.append(d)
            while let nl = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<nl]; buffer.removeSubrange(buffer.startIndex...nl)
                self?.parse(Data(line))
            }
        }
        do { try p.run(); proc = p } catch { available = false }
    }

    public func stop() {
        guard let p = proc else { return }
        (p.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        if p.isRunning { p.terminate() }
        proc = nil
        lock.lock(); _recentFreq.removeAll(); lock.unlock()
    }

    private func parse(_ d: Data) {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        func n(_ k: String) -> Double { (j[k] as? NSNumber)?.doubleValue ?? 0 }
        let t = j["temp"] as? [String: Any]
        let s = Sample(gpuFreqMHz: n("gpu_freq_mhz"), gpuActive: n("gpu_active_ratio"),
                       gpuTemp: (t?["gpu_temp_avg"] as? NSNumber)?.doubleValue ?? 0,
                       gpuW: n("gpu_power"), cpuW: n("cpu_power"), aneW: n("ane_power"), allW: n("all_power"),
                       hasFans: !((j["fans"] as? [Any])?.isEmpty ?? true))
        lock.lock()
        _latest = s
        _recentFreq.append(s.gpuFreqMHz); if _recentFreq.count > 3 { _recentFreq.removeFirst() }
        lock.unlock()
    }

    deinit { stop() }
}
