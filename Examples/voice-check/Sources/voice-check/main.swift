import Foundation

var arguments = Array(CommandLine.arguments.dropFirst())

if arguments.first == "person", arguments.count == 3 {
    try await runPerson(voice: URL(fileURLWithPath: arguments[1]), folder: URL(fileURLWithPath: arguments[2]))
    exit(0)
}
setvbuf(stdout, nil, _IOLBF, 0)
if arguments == ["self-test"] {
    let passed = selfTest()
    print(passed ? "self-test passed" : "self-test FAILED")
    exit(passed ? 0 : 1)
}

let serial = arguments.contains("--serial")
arguments.removeAll { $0 == "--serial" }
let known = Scenarios.names + Scenarios.extra
if let unknown = arguments.first(where: { !known.contains($0) }) {
    print("unknown scenario \(unknown); there are: \(known.joined(separator: " ")), self-test")
    exit(2)
}
let chosen = arguments.isEmpty ? Scenarios.names : known.filter(arguments.contains)

Children.guardAgainstInterrupts()
// Inherited by every person process.
if ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"]?.hasPrefix("/tmp/") != true {
    setenv("CFFIXED_USER_HOME", "/tmp/aroha-voice/home", 1)
}
// The last run's recordings stay for a look; older ones are replaced.
let work = URL(fileURLWithPath: "/tmp/aroha-voice/check-run")
try? FileManager.default.removeItem(at: work)
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

let began = HostClock.now
let scenarios = Scenarios(voices: try Voices.make(in: work), work: work)

/// Runs one after the other, printing each verdict as it is reached.
@MainActor func run(_ names: [String]) async -> [String] {
    var failures: [String] = []
    for name in names where chosen.contains(name) {
        let start = HostClock.now
        let verdict = await scenarios.run(name)
        print("\n\(name): \(verdict.failures.isEmpty ? "PASS" : "FAIL") (\(Int(HostClock.now - start)) s)")
        for line in verdict.lines { print("  \(line)") }
        failures += verdict.failures
    }
    return failures
}

// Two lanes, each scenario with a room of its own, to stay under two minutes (`blocked` alone waits out 60 s).
var failures: [String]
if serial {
    failures = await run(known)
} else {
    async let first = run(["hear", "mic-off", "restart", "room-lost", "volume"])
    async let second = run(["no-mic", "blocked"])
    failures = await first + second
    // Alone, so that its load is the only one this program adds.
    failures += await run(Scenarios.extra)
}

print("\n\(chosen.count) scenario(s) in \(Int(HostClock.now - began)) s, recordings in \(work.path)")
for failure in failures { print("FAIL \(failure)") }
print(failures.isEmpty ? "all passed" : "\(failures.count) failure(s)")
exit(failures.isEmpty ? 0 : 1)
