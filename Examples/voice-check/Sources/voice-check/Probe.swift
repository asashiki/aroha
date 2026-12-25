// What the system says about the person processes: CPU time, and whether a real audio device is open. Only reads.
import CoreAudio
import Darwin

enum Probe {
    /// CPU time the process has used so far.
    static func cpuSeconds(_ pid: pid_t) -> Double {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? HostClock.seconds(info.ri_user_time + info.ri_system_time) : 0
    }

    private static func property(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func word(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var address = property(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : 0
    }

    /// Whether any program at all has the default input or output running.
    static func defaultDevicesRunning() -> (input: Bool, output: Bool) {
        func running(_ selector: AudioObjectPropertySelector) -> Bool {
            let device = word(AudioObjectID(kAudioObjectSystemObject), selector)
            return device != 0 && word(device, kAudioDevicePropertyDeviceIsRunningSomewhere) != 0
        }
        return (running(kAudioHardwarePropertyDefaultInputDevice), running(kAudioHardwarePropertyDefaultOutputDevice))
    }

    /// Those of `processes` that have audio input or output running on any device; nil when the system cannot say.
    static func withOpenAudio(_ processes: Set<pid_t>) -> Set<pid_t>? {
        guard #available(macOS 14.4, *) else { return nil }
        var list = property(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr else { return nil }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &objects) == noErr else { return nil }
        var open: Set<pid_t> = []
        for object in objects.prefix(Int(size) / MemoryLayout<AudioObjectID>.size) {
            let pid = pid_t(bitPattern: word(object, kAudioProcessPropertyPID))
            if processes.contains(pid),
               word(object, kAudioProcessPropertyIsRunningInput) != 0 || word(object, kAudioProcessPropertyIsRunningOutput) != 0 {
                open.insert(pid)
            }
        }
        return open
    }
}
