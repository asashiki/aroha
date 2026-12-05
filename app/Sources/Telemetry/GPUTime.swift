import Foundation
import IOKit
import CoreGraphics

/// Process-level GPU time: sum of `accumulatedGPUTime` (ns at the actual clock) over every
/// AGXDeviceUserClient created by `pid`. Other apps' load is never counted.
/// (Same source as docs/surveys/phase1-lab/scripts/gputime.py, read via IOKit instead of `ioreg`.)
public enum GPUTime {
    public static func accumulatedNs(pid: Int32 = getpid()) -> UInt64? {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(it) }
        let needle = "pid \(pid),"
        var total: UInt64 = 0
        var found = false
        var acc = IOIteratorNext(it)
        while acc != 0 {
            var kids: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(acc, kIOServicePlane, &kids) == KERN_SUCCESS {
                var c = IOIteratorNext(kids)
                while c != 0 {
                    if let creator = IORegistryEntryCreateCFProperty(c, "IOUserClientCreator" as CFString, kCFAllocatorDefault, 0)?
                        .takeRetainedValue() as? String, creator.hasPrefix(needle) {
                        found = true
                        if let usage = IORegistryEntryCreateCFProperty(c, "AppUsage" as CFString, kCFAllocatorDefault, 0)?
                            .takeRetainedValue() as? [[String: Any]] {
                            for u in usage { total &+= (u["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0 }
                        }
                    }
                    IOObjectRelease(c); c = IOIteratorNext(kids)
                }
                IOObjectRelease(kids)
            }
            IOObjectRelease(acc); acc = IOIteratorNext(it)
        }
        return found ? total : nil
    }
}

/// CPU time of this process (user + system), for "paused → ~0 % CPU" checks.
public enum ProcessCPU {
    public static func seconds() -> Double {
        var u = rusage(); getrusage(RUSAGE_SELF, &u)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        return s(u.ru_utime) + s(u.ru_stime)
    }
}

public enum MachineInfo {
    public static var model: String {
        var size = 0; sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(1, size)); sysctlbyname("hw.model", &buf, &size, nil, 0)
        return String(cString: buf)
    }
    /// Max GPU clock used for full-clock normalization (calibration machine: M5 8-core GPU = 1578 MHz).
    public static var gpuMaxMHz: Double {
        if let e = ProcessInfo.processInfo.environment["AROHA_GPU_FMAX"], let v = Double(e) { return v }
        return 1578
    }
}

/// macOS stops Metal presentation when the display sleeps or the session is locked; report it honestly.
public enum DisplayState {
    public static var asleep: Bool { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }
    public static var locked: Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (d["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }
}
